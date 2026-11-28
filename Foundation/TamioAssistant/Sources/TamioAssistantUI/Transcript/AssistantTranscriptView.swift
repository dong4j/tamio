//
//  AssistantTranscriptView.swift
//  TamioAssistantUI
//
//  Unified FlowDown-style transcript list shared by macOS Main Assistant,
//  iOS Main Assistant, macOS Terminal Copilot, and iOS Terminal Copilot:
//  - Renders folded `ActivitySummaryRow`, document-first `AIMessageRow`,
//    soft-tinted `UserMessageRow`, compact `ErrorRowView`, and `NoticeRowView`.
//  - Tracks whether the user is pinned near the bottom so streaming auto-scrolls
//    smoothly without fighting manual scroll-up, surfacing a floating
//    "Jump to Latest" button whenever the user reads earlier messages.
//  - Hosts the live-updating `TraceSheetView` and `RawMessageSheetView`.
//

import SwiftUI
import TamioAssistant

public struct AssistantTranscriptView: View {
    public let assistant: ServerAssistant
    public let session: ConversationSession
    public let compact: Bool
    public let maxReadingWidth: CGFloat?
    public let horizontalPadding: CGFloat
    public let bottomPadding: CGFloat
    public let defaultExpandSSHOperations: Bool
    public let codeActions: AssistantMarkdownCodeActions
    public let onRefillComposer: ((String, [AssistantAttachment]) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activeTraceSummaryID: String?
    @State private var rawMessageText: String?
    @State private var isPinnedToBottom = true
    @State private var pendingScrollTask: Task<Void, Never>?
    @State private var lastStreamScrollAt: ContinuousClock.Instant = .now - .seconds(1)
    @State private var jumpPulse = false

    public init(
        assistant: ServerAssistant,
        session: ConversationSession,
        compact: Bool = false,
        maxReadingWidth: CGFloat? = 780,
        horizontalPadding: CGFloat = 18,
        bottomPadding: CGFloat = 24,
        defaultExpandSSHOperations: Bool = false,
        codeActions: AssistantMarkdownCodeActions = .none,
        onRefillComposer: ((String, [AssistantAttachment]) -> Void)? = nil
    ) {
        self.assistant = assistant
        self.session = session
        self.compact = compact
        self.maxReadingWidth = maxReadingWidth
        self.horizontalPadding = horizontalPadding
        self.bottomPadding = bottomPadding
        self.defaultExpandSSHOperations = defaultExpandSSHOperations
        self.codeActions = codeActions
        self.onRefillComposer = onRefillComposer
    }

    private var canRewrite: Bool {
        if case .custom = assistant.effectiveSelection(for: session.conversationID) {
            return true
        }
        return false
    }

    public var body: some View {
        let entries = session.transcriptEntries(showsInlineSteps: assistant.inlineActivityStepsEnabled)
        let lastNoticeID: UUID? = session.messages.last(where: { $0.role == .notice })?.id

        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: compact ? 10 : 14) {
                        if session.didPruneContext {
                            prunedContextBanner
                        }

                        ForEach(entries) { entry in
                            entryRow(entry, lastNoticeID: lastNoticeID)
                                .id(entry.id)
                        }

                        if let reason = session.pendingAgentModeReason {
                            agentModeUpgradeCard(reason: reason)
                                .id("agent-mode-prompt")
                        }

                        // Invisible bottom sentinel used for sticky-scroll tracking & scroll-to-bottom.
                        Color.clear
                            .frame(height: 1)
                            .id("transcript-bottom-sentinel")
                            .onAppear { isPinnedToBottom = true }
                            .onDisappear { isPinnedToBottom = false }
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, compact ? 10 : 14)
                    .padding(.bottom, bottomPadding)
                    .frame(maxWidth: maxReadingWidth ?? .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
                .onChange(of: session.conversationID) { _, _ in
                    isPinnedToBottom = true
                    scrollToBottom(proxy, animated: false, throttled: false)
                }
                .onChange(of: session.messages.count) { _, _ in
                    if isPinnedToBottom {
                        scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                    }
                }
                .onChange(of: session.isStreaming) { _, streaming in
                    if streaming && isPinnedToBottom {
                        scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                    }
                }
                .onChange(of: session.streamText.count) { _, _ in
                    if session.isStreaming && isPinnedToBottom {
                        scrollToBottom(proxy, animated: false, throttled: true)
                    }
                }
                .onChange(of: session.streamReasoning.count) { _, _ in
                    if session.isStreaming && isPinnedToBottom {
                        scrollToBottom(proxy, animated: false, throttled: true)
                    }
                }
                .onChange(of: session.activeToolStatus) { _, _ in
                    if session.isStreaming && isPinnedToBottom {
                        scrollToBottom(proxy, animated: !reduceMotion, throttled: true)
                    }
                }
                .onChange(of: session.pendingAgentModeReason) { _, reason in
                    if reason != nil && isPinnedToBottom {
                        scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                    }
                }
                .onDisappear {
                    pendingScrollTask?.cancel()
                    pendingScrollTask = nil
                }

                if !isPinnedToBottom && !entries.isEmpty {
                    Button {
                        isPinnedToBottom = true
                        scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                    } label: {
                        HStack(spacing: 6) {
                            if session.isStreaming {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 6, height: 6)
                                    .scaleEffect(jumpPulse && !reduceMotion ? 1.25 : 0.85)
                                    .opacity(jumpPulse && !reduceMotion ? 1 : 0.45)
                                    .onAppear {
                                        guard !reduceMotion else { return }
                                        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                                            jumpPulse = true
                                        }
                                    }
                                    .onDisappear { jumpPulse = false }
                            }
                            Image(systemName: "arrow.down")
                                .font(.caption2.weight(.bold))
                            if session.isStreaming {
                                Text(String(localized: "Streaming"))
                                    .font(.caption2.weight(.semibold))
                            }
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
                        )
                        .shadow(color: Color.black.opacity(0.12), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.86)).combined(with: .move(edge: .bottom)),
                        removal: .opacity.combined(with: .scale(scale: 0.9))
                    ))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: isPinnedToBottom)
        }
        .sheet(isPresented: Binding(
            get: { activeTraceSummaryID != nil },
            set: { if !$0 { activeTraceSummaryID = nil } }
        )) {
            if let summaryID = activeTraceSummaryID {
                TraceSheetView(
                    session: session,
                    summaryID: summaryID,
                    showsInlineSteps: assistant.inlineActivityStepsEnabled
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { rawMessageText != nil },
            set: { if !$0 { rawMessageText = nil } }
        )) {
            if let raw = rawMessageText {
                RawMessageSheetView(text: raw)
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: AssistantTranscriptEntry, lastNoticeID: UUID?) -> some View {
        switch entry {
        case .dateSeparator(_, let title):
            HStack {
                Spacer()
                Text(title)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
                Spacer()
            }

        case .userMessage(let msg):
            UserMessageRow(
                message: msg,
                compact: compact,
                canMutate: !session.isStreaming,
                onRedoEdit: {
                    if let popped = session.popForComposerEdit(messageID: msg.id) {
                        onRefillComposer?(popped.text, popped.attachments)
                    }
                },
                onRetry: { session.retry(from: msg.id) },
                onForkHere: {
                    _ = assistant.duplicateConversation(session.conversationID, upToMessageID: msg.id)
                },
                onDelete: { session.deleteMessage(msg.id) },
                onDeleteWithAfter: { session.deleteMessageAndAfter(msg.id) }
            )

        case .activity(let summary):
            ActivitySummaryRow(
                summary: summary,
                compact: compact,
                defaultExpandSSHOperations: defaultExpandSSHOperations,
                onInsertCommand: codeActions.onInsertShellCommand,
                onRunCommand: codeActions.onRunShellCommand
            ) {
                activeTraceSummaryID = summary.id
            }

        case .assistantMessage(let msg, let streaming):
            AIMessageRow(
                message: msg,
                isStreaming: streaming,
                isRewriting: session.rewritingMessageID == msg.id,
                compact: compact,
                canMutate: !session.isStreaming,
                canRewrite: canRewrite,
                codeActions: codeActions,
                onViewRaw: { rawMessageText = msg.trimmedText },
                onRegenerate: { session.retry(from: msg.id) },
                onRewrite: { action in session.rewriteMessage(msg.id, action: action) },
                onForkHere: {
                    _ = assistant.duplicateConversation(session.conversationID, upToMessageID: msg.id)
                },
                onDelete: { session.deleteMessage(msg.id) },
                onDeleteWithAfter: { session.deleteMessageAndAfter(msg.id) }
            )

        case .notice(let msg):
            NoticeRowView(
                text: msg.trimmedText,
                showContinue: !session.isStreaming && session.canContinueAfterToolLimit && msg.id == lastNoticeID,
                onContinue: { session.continueExecution() }
            )

        case .error(let msg):
            ErrorRowView(
                text: msg.trimmedText,
                canRetry: !session.isStreaming,
                onRetry: { session.retryAfterError() }
            )

        case .activityReporting(let status):
            HStack(spacing: 7) {
                ProgressView().controlSize(.mini)
                ShimmerThinkingText(
                    text: status,
                    isActive: true,
                    font: compact ? .caption.weight(.medium) : .subheadline.weight(.medium)
                )
            }
            .padding(.vertical, 2)
        }
    }

    private var prunedContextBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "scissors")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(String(localized: "Earlier turns were condensed to fit the context window."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(String(localized: "Compact In-Place")) {
                session.compactContextNow()
            }
            .font(.caption2.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .disabled(session.isStreaming || session.isCompactingContext)
            Button(String(localized: "Compress")) {
                assistant.compressConversation(session.conversationID)
            }
            .font(.caption2.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func agentModeUpgradeCard(reason: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(String(localized: "Switch to Agent mode?"), systemImage: "bolt.shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text(reason)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(String(localized: "Switch & Retry")) {
                    session.switchToAgentModeAndRetry()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(String(localized: "Stay in Ask")) {
                    session.dismissAgentModePrompt()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 0.5)
        )
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool, throttled: Bool) {
        if throttled {
            let elapsed = lastStreamScrollAt.duration(to: .now)
            if elapsed < .milliseconds(90) {
                if pendingScrollTask == nil {
                    pendingScrollTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(90))
                        guard !Task.isCancelled, isPinnedToBottom else {
                            pendingScrollTask = nil
                            return
                        }
                        lastStreamScrollAt = .now
                        proxy.scrollTo("transcript-bottom-sentinel", anchor: .bottom)
                        pendingScrollTask = nil
                    }
                }
                return
            }
            lastStreamScrollAt = .now
        }
        pendingScrollTask?.cancel()
        pendingScrollTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            if animated {
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo("transcript-bottom-sentinel", anchor: .bottom)
                }
            } else {
                proxy.scrollTo("transcript-bottom-sentinel", anchor: .bottom)
            }
            pendingScrollTask = nil
        }
    }
}
