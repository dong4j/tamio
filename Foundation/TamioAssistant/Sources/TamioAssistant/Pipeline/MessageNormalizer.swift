//
//  MessageNormalizer.swift
//  TamioAssistant
//
//  FlowDown `ChatClientKit` message normalization + single-source-of-truth
//  request reconstruction and atomic token-budget pruning:
//  1. Groups parallel tool calls emitted in the same assistant turn into one
//     `.assistant(text:, reasoning:, toolCalls:)` turn followed by matching
//     `.toolResult` turns (fixing Anthropic & OpenAI strict role alternation).
//  2. Repairs any orphaned tool call missing a result with a safe placeholder.
//  3. Prunes oldest turns atomically when above tokenBudget without ever
//     separating a tool result from its preceding assistant tool call.
//  4. Exports clean Markdown transcripts including thinking & tool reasons.
//

import Foundation

public nonisolated enum ConversationContextBuilder {
    public struct PreparedContext: Sendable {
        public let systemPrompt: String
        public let turns: [LLMConversationTurn]
        public let didPrune: Bool
        public let didCompact: Bool
        public let estimatedTokens: Int
        public let tokenBudget: Int
    }

    /// Keeps both the head (headers/context) and tail (error lines/exit status)
    /// when clipping long command outputs or logs.
    public static func clipPreservingHeadAndTail(_ text: String, maxChars: Int, headRatio: Double = 0.4) -> String {
        guard maxChars > 40, text.count > maxChars else {
            return text.count > maxChars ? String(text.prefix(maxChars)) : text
        }
        let omittedEstimate = 44
        let budget = max(20, maxChars - omittedEstimate)
        let clampedRatio = min(0.8, max(0.2, headRatio))
        let headCount = max(10, Int(Double(budget) * clampedRatio))
        let tailCount = max(10, budget - headCount)
        let omitted = max(0, text.count - headCount - tailCount)
        let head = String(text.prefix(headCount))
        let tail = String(text.suffix(tailCount))
        return "\(head)\n… [omitted \(omitted) chars from middle] …\n\(tail)"
    }

    public static func build(
        messages: [AssistantChatMessage],
        baseSystemPrompt: String,
        tools: [LLMToolSchema],
        tokenBudget: Int,
        compactedSummary: String? = nil,
        compactedUpToMessageID: UUID? = nil
    ) -> PreparedContext {
        let effectiveBudget = max(4_000, tokenBudget)

        var activeMessages = messages
        var effectiveSystemPrompt = baseSystemPrompt
        var didCompact = false

        if let summary = compactedSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty,
           let boundaryID = compactedUpToMessageID,
           let boundaryIndex = messages.firstIndex(where: { $0.id == boundaryID })
        {
            let afterIndex = messages.index(after: boundaryIndex)
            if afterIndex < messages.endIndex {
                activeMessages = Array(messages[afterIndex...])
                effectiveSystemPrompt += "\n\n[Compacted earlier conversation summary]\n\(summary)"
                didCompact = true
            }
        }

        let recentWindow = 24
        let recentCutoff = max(0, activeMessages.count - recentWindow)
        let toolsTokens = tools.reduce(0) { acc, tool in
            acc + estimateTokens(tool.name) + estimateTokens(tool.description) + (tool.inputSchemaJSON.count / 4)
        }

        func systemTokens(for prompt: String) -> Int {
            estimateTokens(prompt)
        }

        func totalTokens(system: String, turns: [LLMConversationTurn]) -> Int {
            systemTokens(for: system) + toolsTokens + turns.reduce(0) { $0 + estimateTurnTokens($1) }
        }

        // Progressive 3-tier tool-output sizing: keep full recent outputs when budget allows,
        // and compact older/large tool outputs before evicting any conversation turns.
        let tier0RecentCap = min(64_000, max(28_000, effectiveBudget / 4))
        let tiers: [(recentCap: Int, olderCap: Int)] = [
            (tier0RecentCap, 10_000),
            (24_000, 3_000),
            (12_000, 1_500),
            (6_000, 800),
        ]

        var normalizedTurns: [LLMConversationTurn] = []
        var currentTotal = 0

        for tier in tiers {
            let raw = buildGroupedTurns(
                from: activeMessages,
                recentCutoff: recentCutoff,
                recentToolCap: tier.recentCap,
                olderToolCap: tier.olderCap
            )
            let normalized = normalizeTurns(raw)
            let total = totalTokens(system: effectiveSystemPrompt, turns: normalized)
            normalizedTurns = normalized
            currentTotal = total
            if total <= effectiveBudget {
                return PreparedContext(
                    systemPrompt: effectiveSystemPrompt,
                    turns: normalized,
                    didPrune: false,
                    didCompact: didCompact,
                    estimatedTokens: total,
                    tokenBudget: effectiveBudget
                )
            }
        }

        guard normalizedTurns.count > 1 else {
            return PreparedContext(
                systemPrompt: effectiveSystemPrompt,
                turns: normalizedTurns,
                didPrune: false,
                didCompact: didCompact,
                estimatedTokens: currentTotal,
                tokenBudget: effectiveBudget
            )
        }

        // Tier 3: Evict earliest turns front-to-back, never evicting the latest turn.
        let upperBound = normalizedTurns.count - 1
        var evictEnd = 0
        var current = currentTotal

        while evictEnd < upperBound, current > effectiveBudget {
            current -= estimateTurnTokens(normalizedTurns[evictEnd])
            evictEnd += 1
        }

        // Atomic pairing: never leave an orphaned .toolResult after an evicted .assistant(toolCalls:).
        while evictEnd < upperBound {
            if case .toolResult = normalizedTurns[evictEnd] {
                current -= estimateTurnTokens(normalizedTurns[evictEnd])
                evictEnd += 1
            } else {
                break
            }
        }

        guard evictEnd > 0 else {
            return PreparedContext(
                systemPrompt: effectiveSystemPrompt,
                turns: normalizedTurns,
                didPrune: false,
                didCompact: didCompact,
                estimatedTokens: currentTotal,
                tokenBudget: effectiveBudget
            )
        }

        // Build a structured extractive digest of evicted turns (capped at 20% of budget).
        let evicted = Array(normalizedTurns[..<evictEnd])
        let remaining = Array(normalizedTurns[evictEnd...])
        let summaryBudget = max(400, effectiveBudget / 5)
        var summaryLines: [String] = []
        var summaryTokens = 0

        for turn in evicted {
            let line: String
            switch turn {
            case .user(let text, _):
                line = "user: \(condensedPreview(text, limit: 240))"
            case .assistant(let text, _, let calls):
                if !text.isEmpty {
                    line = "assistant: \(condensedPreview(text, limit: 260))"
                } else if !calls.isEmpty {
                    line = "tool_calls: \(calls.map(\.name).joined(separator: ", "))"
                } else {
                    continue
                }
            case .toolResult(_, let name, let content):
                line = "tool(\(name)): \(condensedPreview(content, limit: 200))"
            }
            let cost = estimateTokens(line)
            guard summaryTokens + cost <= summaryBudget else { break }
            summaryLines.append(line)
            summaryTokens += cost
        }

        var updatedSystemPrompt = effectiveSystemPrompt
        if !summaryLines.isEmpty {
            let digest = """
            [Earlier conversation turns condensed due to context limit]
            \(summaryLines.joined(separator: "\n"))
            """
            if current + estimateTokens(digest) <= effectiveBudget {
                updatedSystemPrompt += "\n\n" + digest
                current += estimateTokens(digest)
            }
        }

        return PreparedContext(
            systemPrompt: updatedSystemPrompt,
            turns: remaining,
            didPrune: true,
            didCompact: didCompact,
            estimatedTokens: current,
            tokenBudget: effectiveBudget
        )
    }

    /// Converts stored messages into wire turns while grouping parallel tool calls
    /// that share a `turnGroupID` (and any immediately preceding assistant prelude
    /// with the same `turnGroupID`) into a single `.assistant` turn + `.toolResult` sequence.
    static func buildGroupedTurns(
        from messages: [AssistantChatMessage],
        recentCutoff: Int,
        recentToolCap: Int = 28_000,
        olderToolCap: Int = 10_000
    ) -> [LLMConversationTurn] {
        var turns: [LLMConversationTurn] = []
        var index = 0

        while index < messages.count {
            let msg = messages[index]
            switch msg.role {
            case .user:
                var textParts: [String] = []
                var images: [LLMImageAttachment] = []
                for attachment in msg.attachments {
                    switch attachment.kind {
                    case .terminalSnapshot, .textFile:
                        let block = attachment.formattedPromptBlock()
                        if !block.isEmpty { textParts.append(block) }
                    case .image:
                        if let data = attachment.imageData {
                            images.append(LLMImageAttachment(data: data, mimeType: attachment.mimeType ?? "image/png"))
                        }
                    }
                }
                let trimmed = msg.trimmedText
                if !trimmed.isEmpty {
                    textParts.insert(trimmed, at: 0)
                }
                let combinedText = textParts.joined(separator: "\n\n")
                if !combinedText.isEmpty || !images.isEmpty {
                    turns.append(.user(text: combinedText, images: images))
                }
                index += 1

            case .assistant:
                let prose = msg.isPlaceholderText ? "" : msg.trimmedText
                let reasoning = msg.trimmedReasoning

                // Check if following toolCall messages belong to this assistant's `turnGroupID`.
                if let groupID = msg.turnGroupID {
                    var groupedCalls: [LLMToolCall] = []
                    var groupedResults: [(id: String, name: String, content: String)] = []
                    var cursor = index + 1
                    while cursor < messages.count,
                          messages[cursor].role == .toolCall,
                          let exec = messages[cursor].toolExecution,
                          exec.turnGroupID == groupID
                    {
                        let argsJSON = exec.displayArgumentsJSON.isEmpty ? "{}" : exec.displayArgumentsJSON
                        groupedCalls.append(LLMToolCall(id: exec.callID, name: exec.toolName, argumentsJSON: argsJSON))
                        let cap = cursor >= recentCutoff ? recentToolCap : olderToolCap
                        groupedResults.append((exec.callID, exec.toolName, formattedToolOutput(exec, maxChars: cap)))
                        cursor += 1
                    }
                    if !groupedCalls.isEmpty {
                        turns.append(.assistant(text: prose, reasoning: reasoning, toolCalls: groupedCalls))
                        for res in groupedResults {
                            turns.append(.toolResult(toolCallId: res.id, name: res.name, content: res.content))
                        }
                        index = cursor
                        continue
                    }
                }

                if !prose.isEmpty {
                    turns.append(.assistant(text: prose, reasoning: reasoning, toolCalls: []))
                } else if !reasoning.isEmpty {
                    // Interrupted reasoning without prose still keeps non-empty assistant turn.
                    turns.append(.assistant(text: ".", reasoning: reasoning, toolCalls: []))
                }
                index += 1

            case .toolCall:
                guard let exec = msg.toolExecution else {
                    index += 1
                    continue
                }
                // Group consecutive toolCall messages sharing the same non-nil `turnGroupID`.
                if let groupID = exec.turnGroupID {
                    var groupedCalls: [LLMToolCall] = []
                    var groupedResults: [(id: String, name: String, content: String)] = []
                    var cursor = index
                    while cursor < messages.count,
                          messages[cursor].role == .toolCall,
                          let nextExec = messages[cursor].toolExecution,
                          nextExec.turnGroupID == groupID
                    {
                        let argsJSON = nextExec.displayArgumentsJSON.isEmpty ? "{}" : nextExec.displayArgumentsJSON
                        groupedCalls.append(LLMToolCall(id: nextExec.callID, name: nextExec.toolName, argumentsJSON: argsJSON))
                        let cap = cursor >= recentCutoff ? recentToolCap : olderToolCap
                        groupedResults.append((nextExec.callID, nextExec.toolName, formattedToolOutput(nextExec, maxChars: cap)))
                        cursor += 1
                    }
                    turns.append(.assistant(text: "", reasoning: "", toolCalls: groupedCalls))
                    for res in groupedResults {
                        turns.append(.toolResult(toolCallId: res.id, name: res.name, content: res.content))
                    }
                    index = cursor
                    continue
                }

                // Legacy single-call format (pre-refactor saved conversations).
                let call = LLMToolCall(
                    id: exec.callID,
                    name: exec.toolName,
                    argumentsJSON: exec.displayArgumentsJSON.isEmpty ? "{}" : exec.displayArgumentsJSON
                )
                turns.append(.assistant(text: "", reasoning: "", toolCalls: [call]))
                let cap = index >= recentCutoff ? recentToolCap : olderToolCap
                turns.append(.toolResult(
                    toolCallId: exec.callID,
                    name: exec.toolName,
                    content: formattedToolOutput(exec, maxChars: cap)
                ))
                index += 1

            case .notice, .error:
                index += 1
            }
        }

        return turns
    }

    /// FlowDown ChatClientKit-style normalizer:
    /// - Ensures every `.assistant(toolCalls:)` is immediately followed by matching `.toolResult` entries
    ///   (fills missing results with `"."` so strict providers never reject after interruption).
    /// - Merges consecutive `.user` turns so Anthropic/Mistral strict alternation always passes.
    public static func normalizeTurns(_ turns: [LLMConversationTurn]) -> [LLMConversationTurn] {
        var result: [LLMConversationTurn] = []
        var i = 0

        while i < turns.count {
            let turn = turns[i]
            switch turn {
            case .user(let text, let images):
                if case .user(let prevText, let prevImages) = result.last {
                    let mergedText = [prevText, text].filter { !$0.isEmpty }.joined(separator: "\n\n")
                    result[result.count - 1] = .user(text: mergedText, images: prevImages + images)
                } else {
                    result.append(turn)
                }
                i += 1

            case .assistant(_, _, let calls) where !calls.isEmpty:
                result.append(turn)
                i += 1
                // Collect immediately following toolResults keyed by callID.
                var supplied: [String: LLMConversationTurn] = [:]
                while i < turns.count, case .toolResult(let cid, _, _) = turns[i] {
                    supplied[cid] = turns[i]
                    i += 1
                }
                for call in calls {
                    if let existing = supplied[call.id] {
                        result.append(existing)
                    } else {
                        result.append(.toolResult(toolCallId: call.id, name: call.name, content: "."))
                    }
                }

            case .assistant:
                result.append(turn)
                i += 1

            case .toolResult:
                // Stray orphaned toolResult with no preceding assistant tool call — drop safely.
                i += 1
            }
        }

        return result
    }

    private static func formattedToolOutput(_ exec: AssistantToolExecution, maxChars: Int) -> String {
        let cap = max(200, maxChars)
        let raw = exec.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            switch exec.status {
            case .denied:
                return "The user denied this call. Do not retry it unless asked."
            case .cancelled:
                return "Cancelled by user."
            case .failed:
                return "Tool failed with no output."
            case .running, .succeeded:
                return "Tool completed with no output."
            }
        }
        if raw.count > cap {
            return clipPreservingHeadAndTail(raw, maxChars: cap)
        }
        return raw
    }

    /// Compact conversation history digest for on-device Apple Intelligence (4096-token window).
    public static func buildOnDeviceHistoryDigest(from messages: [AssistantChatMessage], maxChars: Int = 2_400) -> String {
        let relevant = messages.filter {
            switch $0.role {
            case .user, .assistant:
                return !$0.trimmedText.isEmpty && !$0.isPlaceholderText
            case .toolCall:
                return $0.toolExecution != nil
            case .notice, .error:
                return false
            }
        }.suffix(12)
        guard !relevant.isEmpty else { return "" }
        var lines: [String] = []
        var used = 0
        for msg in relevant.reversed() {
            let entry: String
            switch msg.role {
            case .user:
                let text = msg.trimmedText.replacingOccurrences(of: "\n", with: " ")
                let clipped = text.count > 360 ? String(text.prefix(360)) + "…" : text
                entry = "User: \(clipped)"
            case .assistant:
                let text = msg.trimmedText.replacingOccurrences(of: "\n", with: " ")
                let clipped = text.count > 360 ? String(text.prefix(360)) + "…" : text
                entry = "Assistant: \(clipped)"
            case .toolCall:
                guard let exec = msg.toolExecution else { continue }
                let hosts = exec.targetHosts.isEmpty ? "" : "[\(exec.targetHosts.joined(separator: ","))]"
                let out = exec.output.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                let shortOut = out.count > 160 ? String(out.prefix(160)) + "…" : out
                entry = "Tool(\(exec.toolName)\(hosts), \(exec.status.rawValue)): \(shortOut)"
            case .notice, .error:
                continue
            }
            if used + entry.count > maxChars { break }
            lines.insert(entry, at: 0)
            used += entry.count
        }
        guard !lines.isEmpty else { return "" }
        return "Previous conversation context:\n" + lines.joined(separator: "\n")
    }

    /// CJK-aware lightweight token estimator (~1 token/CJK char, ~1 token/3.8 ASCII chars).
    public static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjkCount = 0
        var otherCount = 0
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x2E80 {
                cjkCount += 1
            } else {
                otherCount += 1
            }
        }
        return cjkCount + max(1, (otherCount + 3) / 4)
    }

    private static func estimateTurnTokens(_ turn: LLMConversationTurn) -> Int {
        switch turn {
        case .user(let text, let images):
            return 6 + estimateTokens(text) + images.count * 768
        case .assistant(let text, _, let calls):
            let callsCost = calls.reduce(0) { $0 + 12 + estimateTokens($1.name) + estimateTokens($1.argumentsJSON) }
            return 6 + estimateTokens(text) + callsCost
        case .toolResult(_, let name, let content):
            return 10 + estimateTokens(name) + estimateTokens(content)
        }
    }

    private static func condensedPreview(_ text: String, limit: Int) -> String {
        let compact = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .joined(separator: " | ")
        return compact.count > limit ? String(compact.prefix(limit)) + "…" : compact
    }

    /// Exports a conversation cleanly as a shareable Markdown transcript.
    public static func exportMarkdown(conversation: AssistantConversation, messages: [AssistantChatMessage]) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        var out: [String] = [
            "# \(conversation.icon) \(conversation.title)",
            "",
            "- Created: \(formatter.string(from: conversation.createdAt))",
            "- Updated: \(formatter.string(from: conversation.updatedAt))",
            "",
            "---",
            "",
        ]

        for msg in messages {
            switch msg.role {
            case .user:
                var section = "## User\n\n\(msg.text)"
                if !msg.attachments.isEmpty {
                    let names = msg.attachments.map(\.name).joined(separator: ", ")
                    section += "\n\n*Attachments: \(names)*"
                }
                out.append(section + "\n")
            case .assistant:
                if !msg.trimmedReasoning.isEmpty {
                    out.append("<details><summary>Thinking</summary>\n\n\(msg.trimmedReasoning)\n\n</details>\n")
                }
                if !msg.trimmedText.isEmpty, !msg.isPlaceholderText {
                    out.append("## Assistant\n\n\(msg.trimmedText)\n")
                }
            case .toolCall:
                if let exec = msg.toolExecution {
                    let hosts = exec.targetHosts.isEmpty ? "" : " (\(exec.targetHosts.joined(separator: ", ")))"
                    let reason = exec.reason.map { " — \($0)" } ?? ""
                    out.append("> **Tool**: `\(exec.toolName)`\(hosts)\(reason) · \(exec.status.rawValue) (\(exec.durationMs) ms)\n")
                    let snippet = exec.output.count > 1200 ? String(exec.output.prefix(1200)) + "\n…" : exec.output
                    if !snippet.isEmpty {
                        out.append("```\n\(snippet)\n```\n")
                    }
                }
            case .notice:
                out.append("*\(msg.text)*\n")
            case .error:
                out.append("> **Error**: \(msg.text)\n")
            }
        }
        return out.joined(separator: "\n")
    }
}
