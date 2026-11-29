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

import Observation
import SwiftUI
import TamioAssistant

/// Isolated sticky-bottom scroll state so sentinel visibility updates never re-enter
/// `LazyVStack` layout or invalidate the transcript body during streaming.
@MainActor
@Observable
private final class TranscriptScrollController {
    var isPinnedToBottom = true

    @ObservationIgnored private var pendingScrollTask: Task<Void, Never>?
    @ObservationIgnored private var sentinelTask: Task<Void, Never>?
    @ObservationIgnored private var lastStreamScrollAt: ContinuousClock.Instant = .now - .seconds(1)

    func setPinned(_ pinned: Bool) {
        guard isPinnedToBottom != pinned else {
            sentinelTask?.cancel()
            sentinelTask = nil
            return
        }
        sentinelTask?.cancel()
        // Defer outside LazySubviewPlacements.placeSubviews so we never trigger a
        // re-entrant GraphHost transaction loop while ScrollView is laying out.
        sentinelTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self, self.isPinnedToBottom != pinned else { return }
            self.isPinnedToBottom = pinned
            self.sentinelTask = nil
        }
    }

    func forcePin() {
        sentinelTask?.cancel()
        sentinelTask = nil
        if !isPinnedToBottom {
            isPinnedToBottom = true
        }
    }

    func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool, throttled: Bool) {
        if throttled {
            let elapsed = lastStreamScrollAt.duration(to: .now)
            if elapsed < .milliseconds(90) {
                if pendingScrollTask == nil {
                    pendingScrollTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(90))
                        guard !Task.isCancelled, let self, self.isPinnedToBottom else {
                            self?.pendingScrollTask = nil
                            return
                        }
                        self.lastStreamScrollAt = .now
                        proxy.scrollTo("transcript-bottom-sentinel", anchor: .bottom)
                        self.pendingScrollTask = nil
                    }
                }
                return
            }
            lastStreamScrollAt = .now
        }
        pendingScrollTask?.cancel()
        pendingScrollTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled else { return }
            if animated {
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo("transcript-bottom-sentinel", anchor: .bottom)
                }
            } else {
                proxy.scrollTo("transcript-bottom-sentinel", anchor: .bottom)
            }
            self?.pendingScrollTask = nil
        }
    }

    func cancel() {
        pendingScrollTask?.cancel()
        pendingScrollTask = nil
        sentinelTask?.cancel()
        sentinelTask = nil
    }
}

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
    @State private var scrollController = TranscriptScrollController()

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

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: compact ? 10 : 14) {
                    TranscriptPrunedBanner(assistant: assistant, session: session)

                    SettledTranscriptForEach(
                        assistant: assistant,
                        session: session,
                        compact: compact,
                        defaultExpandSSHOperations: defaultExpandSSHOperations,
                        codeActions: codeActions,
                        onRefillComposer: onRefillComposer,
                        onOpenTrace: { activeTraceSummaryID = $0 },
                        onViewRaw: { rawMessageText = $0 }
                    )

                    LiveTranscriptTailView(
                        assistant: assistant,
                        session: session,
                        compact: compact,
                        defaultExpandSSHOperations: defaultExpandSSHOperations,
                        codeActions: codeActions,
                        onOpenTrace: { activeTraceSummaryID = $0 },
                        onViewRaw: { rawMessageText = $0 }
                    )

                    // Invisible bottom sentinel used for sticky-scroll tracking & scroll-to-bottom.
                    Color.clear
                        .frame(height: 1)
                        .id("transcript-bottom-sentinel")
                        .onAppear { scrollController.setPinned(true) }
                        .onDisappear { scrollController.setPinned(false) }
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
            .background {
                LiveStreamScrollObserver(
                    session: session,
                    scrollController: scrollController,
                    proxy: proxy,
                    reduceMotion: reduceMotion
                )
            }
            .overlay(alignment: .bottom) {
                JumpToLatestOverlay(
                    session: session,
                    scrollController: scrollController,
                    onJump: {
                        scrollController.forcePin()
                        scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                    }
                )
            }
            .onDisappear {
                scrollController.cancel()
            }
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
}

// MARK: - Isolated Transcript Subviews

/// Observes live streaming progress in an invisible zero-layout leaf so auto-scroll
/// triggers never invalidate the outer `ScrollView` or settled historical rows.
private struct LiveStreamScrollObserver: View {
    let session: ConversationSession
    let scrollController: TranscriptScrollController
    let proxy: ScrollViewProxy
    let reduceMotion: Bool

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: session.conversationID) { _, _ in
                scrollController.forcePin()
                scrollController.scrollToBottom(proxy, animated: false, throttled: false)
            }
            .onChange(of: session.messages.count) { _, _ in
                if scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                }
            }
            .onChange(of: session.isStreaming) { _, streaming in
                if streaming && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                }
            }
            .onChange(of: session.streamText.count) { _, _ in
                if session.isStreaming && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: false, throttled: true)
                }
            }
            .onChange(of: session.streamReasoning.count) { _, _ in
                if session.isStreaming && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: false, throttled: true)
                }
            }
            .onChange(of: session.activeToolStatus) { _, _ in
                if session.isStreaming && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: true)
                }
            }
            .onChange(of: session.pendingAgentModeReason) { _, reason in
                if reason != nil && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                }
            }
    }
}

/// Renders settled historical entries only. Never observes `streamText`, `streamReasoning`,
/// `streamThinkingDuration`, or `activeToolStatus`, keeping historical rows cold at 0 Hz during streaming.
private struct SettledTranscriptForEach: View {
    let assistant: ServerAssistant
    let session: ConversationSession
    let compact: Bool
    let defaultExpandSSHOperations: Bool
    let codeActions: AssistantMarkdownCodeActions
    let onRefillComposer: ((String, [AssistantAttachment]) -> Void)?
    let onOpenTrace: (String) -> Void
    let onViewRaw: (String) -> Void

    private var canRewrite: Bool {
        if case .custom = assistant.effectiveSelection(for: session.conversationID) {
            return true
        }
        return false
    }

    var body: some View {
        let settled = session.settledSnapshot(showsInlineSteps: assistant.inlineActivityStepsEnabled)
        let lastNoticeID = settled.lastNoticeID
        let canMutate = !session.isStreaming
        let rewritingID = session.rewritingMessageID
        let canContinue = canMutate && session.canContinueAfterToolLimit
        let allowRewrite = canRewrite

        ForEach(settled.entries) { entry in
            TranscriptEntryRow(
                entry: entry,
                assistant: assistant,
                session: session,
                compact: compact,
                defaultExpandSSHOperations: defaultExpandSSHOperations,
                codeActions: codeActions,
                canMutate: canMutate,
                canRewrite: allowRewrite,
                rewritingMessageID: rewritingID,
                canContinueAfterToolLimit: canContinue,
                lastNoticeID: lastNoticeID,
                onRefillComposer: onRefillComposer,
                onOpenTrace: onOpenTrace,
                onViewRaw: onViewRaw
            )
            .id(entry.id)
        }
    }
}

/// Renders only the active streaming tail (trailing activity + streaming prose + agent upgrade prompt).
private struct LiveTranscriptTailView: View {
    let assistant: ServerAssistant
    let session: ConversationSession
    let compact: Bool
    let defaultExpandSSHOperations: Bool
    let codeActions: AssistantMarkdownCodeActions
    let onOpenTrace: (String) -> Void
    let onViewRaw: (String) -> Void

    var body: some View {
        let tailEntries = session.liveTailEntries(showsInlineSteps: assistant.inlineActivityStepsEnabled)

        ForEach(tailEntries) { entry in
            TranscriptEntryRow(
                entry: entry,
                assistant: assistant,
                session: session,
                compact: compact,
                defaultExpandSSHOperations: defaultExpandSSHOperations,
                codeActions: codeActions,
                canMutate: false,
                canRewrite: false,
                rewritingMessageID: nil,
                canContinueAfterToolLimit: false,
                lastNoticeID: nil,
                onRefillComposer: nil,
                onOpenTrace: onOpenTrace,
                onViewRaw: onViewRaw
            )
            .id(entry.id)
        }

        if let reason = session.pendingAgentModeReason {
            AgentModeUpgradeCard(session: session, reason: reason)
                .id("agent-mode-prompt")
        }
    }
}

private struct TranscriptEntryRow: View {
    let entry: AssistantTranscriptEntry
    let assistant: ServerAssistant
    let session: ConversationSession
    let compact: Bool
    let defaultExpandSSHOperations: Bool
    let codeActions: AssistantMarkdownCodeActions
    let canMutate: Bool
    let canRewrite: Bool
    let rewritingMessageID: UUID?
    let canContinueAfterToolLimit: Bool
    let lastNoticeID: UUID?
    let onRefillComposer: ((String, [AssistantAttachment]) -> Void)?
    let onOpenTrace: (String) -> Void
    let onViewRaw: (String) -> Void

    var body: some View {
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
                canMutate: canMutate,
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
            .equatable()

        case .activity(let summary):
            ActivitySummaryRow(
                summary: summary,
                compact: compact,
                defaultExpandSSHOperations: defaultExpandSSHOperations,
                onInsertCommand: codeActions.onInsertShellCommand,
                onRunCommand: codeActions.onRunShellCommand
            ) {
                onOpenTrace(summary.id)
            }
            .equatable()

        case .assistantMessage(let msg, let streaming):
            AIMessageRow(
                message: msg,
                isStreaming: streaming,
                isRewriting: rewritingMessageID == msg.id,
                compact: compact,
                canMutate: canMutate,
                canRewrite: canRewrite,
                codeActions: codeActions,
                onViewRaw: { onViewRaw(msg.trimmedText) },
                onRegenerate: { session.retry(from: msg.id) },
                onRewrite: { action in session.rewriteMessage(msg.id, action: action) },
                onForkHere: {
                    _ = assistant.duplicateConversation(session.conversationID, upToMessageID: msg.id)
                },
                onDelete: { session.deleteMessage(msg.id) },
                onDeleteWithAfter: { session.deleteMessageAndAfter(msg.id) }
            )
            .equatable()

        case .notice(let msg):
            NoticeRowView(
                text: msg.trimmedText,
                showContinue: canContinueAfterToolLimit && msg.id == lastNoticeID,
                onContinue: { session.continueExecution() }
            )
            .equatable()

        case .error(let msg):
            ErrorRowView(
                text: msg.trimmedText,
                canRetry: canMutate,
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
}

private struct JumpToLatestOverlay: View {
    let session: ConversationSession
    let scrollController: TranscriptScrollController
    let onJump: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var jumpPulse = false

    private var shouldShow: Bool {
        !scrollController.isPinnedToBottom && (session.hasVisibleMessages || session.isStreaming)
    }

    var body: some View {
        Group {
            if shouldShow {
                Button(action: onJump) {
                    HStack(spacing: 6) {
                        if session.isStreaming {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                                .scaleEffect(jumpPulse && !reduceMotion && scenePhase == .active ? 1.25 : 0.85)
                                .opacity(jumpPulse && !reduceMotion && scenePhase == .active ? 1 : 0.45)
                                .onAppear {
                                    guard !reduceMotion, scenePhase == .active else { return }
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
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: shouldShow)
    }
}

private struct TranscriptPrunedBanner: View {
    let assistant: ServerAssistant
    let session: ConversationSession

    var body: some View {
        if session.didPruneContext {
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
    }
}

private struct AgentModeUpgradeCard: View {
    let session: ConversationSession
    let reason: String

    var body: some View {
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
}
