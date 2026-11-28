//
//  ActivitySummaryRow.swift
//  TamioAssistantUI
//
//  FlowDown `ActivitySummaryView` + SSH Terminal Operation Visibility:
//  - Compact clickable status header ("Thought for 6s and called 2 tools") with
//    smooth in-place disclosure and one-click Trace sheet trigger.
//  - Displays FlowDown's live single-line reasoning tail or tool reason banner
//    while running in collapsed mode.
//  - Renders structured SSH shell operation cards (`$ command`, target hosts,
//    live running pulse, duration, collapsible output preview, and optional
//    Insert / Run in SSH actions) when expanded or when `defaultExpandSSHOperations`
//    is enabled (such as in SSH AI Copilot).
//

import SwiftUI
import TamioAssistant
import TamioDesign

public struct ActivitySummaryRow: View {
    public let summary: AssistantActivitySummary
    public let compact: Bool
    public let defaultExpandSSHOperations: Bool
    public let onInsertCommand: (@MainActor @Sendable (String) -> Void)?
    public let onRunCommand: (@MainActor @Sendable (String) -> Void)?
    public let onOpenTrace: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpandedLocally = false
    @State private var isHeaderHovered = false

    public init(
        summary: AssistantActivitySummary,
        compact: Bool = false,
        defaultExpandSSHOperations: Bool = false,
        onInsertCommand: (@MainActor @Sendable (String) -> Void)? = nil,
        onRunCommand: (@MainActor @Sendable (String) -> Void)? = nil,
        onOpenTrace: @escaping () -> Void
    ) {
        self.summary = summary
        self.compact = compact
        self.defaultExpandSSHOperations = defaultExpandSSHOperations
        self.onInsertCommand = onInsertCommand
        self.onRunCommand = onRunCommand
        self.onOpenTrace = onOpenTrace
    }

    private var showsAllInline: Bool {
        summary.showsSteps || isExpandedLocally
    }

    private var inlineStepsToDisplay: [AssistantActivitySummary.InlineStep] {
        showsAllInline ? summary.allInlineSteps : []
    }

    private var prominentSSHOperations: [AssistantActivitySummary.SSHOperation] {
        guard defaultExpandSSHOperations, !showsAllInline else { return [] }
        return summary.sshOperations
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            headerBar

            // Prominent inline SSH operation cards in SSH Copilot mode even while collapsed.
            if !prominentSSHOperations.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(prominentSSHOperations) { op in
                        SSHOperationCardView(
                            operation: op,
                            compact: compact,
                            onInsertCommand: onInsertCommand,
                            onRunCommand: onRunCommand,
                            onOpenTrace: onOpenTrace
                        )
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // FlowDown live banner / thinking tail when collapsed and not already showing SSH cards.
            if !showsAllInline {
                if let banner = summary.banner, !banner.isEmpty, prominentSSHOperations.isEmpty {
                    liveBannerView(icon: "terminal", text: banner)
                } else if let tail = summary.liveReasoningTail, !tail.isEmpty {
                    liveBannerView(icon: "brain.head.profile", text: tail)
                }
            }

            // FlowDown Inline Activity Steps mode (global toggle or per-row disclosure).
            if showsAllInline, !inlineStepsToDisplay.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(inlineStepsToDisplay) { step in
                        inlineStepView(step)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.accentColor.opacity(summary.isRunning ? 0.45 : 0.22),
                                    Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 2)
                }
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: showsAllInline)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: prominentSSHOperations.count)
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Button {
                if summary.steps.isEmpty {
                    onOpenTrace()
                } else if summary.showsSteps {
                    onOpenTrace()
                } else {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.84)) {
                        isExpandedLocally.toggle()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if summary.isRunning {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: summary.failedToolCount > 0 ? "exclamationmark.triangle.fill" : "sparkles")
                            .font(.system(size: compact ? 11 : 12, weight: .medium))
                            .foregroundStyle(summary.failedToolCount > 0 ? Color.orange : Color.secondary.opacity(0.78))
                    }

                    ShimmerThinkingText(
                        text: summary.title,
                        isActive: summary.isRunning,
                        font: compact ? .caption.weight(.medium) : .subheadline.weight(.medium)
                    )
                    .contentTransition(.numericText())

                    Image(systemName: "chevron.right")
                        .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showsAllInline ? 90 : 0))
                        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82), value: showsAllInline)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !summary.steps.isEmpty {
                Button(action: onOpenTrace) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                        .foregroundStyle(isHeaderHovered ? .primary : .tertiary)
                        .frame(width: 22, height: 20)
                        .background(
                            isHeaderHovered ? Color.primary.opacity(0.06) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help(String(localized: "Inspect Full Activity Trace"))
                .opacity(isHeaderHovered || showsAllInline ? 1 : 0.45)
            }
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHeaderHovered = hovering }
        }
        #endif
    }

    private func liveBannerView(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text(text)
                .font(compact ? .caption2 : .caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.5)
        )
        .transition(.opacity.combined(with: .scale(scale: 0.99, anchor: .top)))
        .animation(.easeInOut(duration: 0.2), value: text)
        .onTapGesture {
            if summary.steps.isEmpty {
                onOpenTrace()
            } else {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.84)) {
                    isExpandedLocally.toggle()
                }
            }
        }
    }

    @ViewBuilder
    private func inlineStepView(_ step: AssistantActivitySummary.InlineStep) -> some View {
        switch step.kind {
        case .thought:
            Text(step.text)
                .font(compact ? .caption2 : .caption)
                .foregroundStyle(.secondary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .call(let status, let durationMs, let hosts):
            if let op = step.operation, op.isShellCommand {
                SSHOperationCardView(
                    operation: op,
                    compact: compact,
                    onInsertCommand: onInsertCommand,
                    onRunCommand: onRunCommand,
                    onOpenTrace: onOpenTrace
                )
            } else {
                Button(action: onOpenTrace) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        statusGlyph(status)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.text)
                                .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                                .foregroundStyle(.primary.opacity(0.84))
                                .fixedSize(horizontal: false, vertical: true)

                            if !hosts.isEmpty || durationMs > 0 {
                                HStack(spacing: 6) {
                                    ForEach(hosts.prefix(4), id: \.self) { host in
                                        Text(host)
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                    if hosts.count > 4 {
                                        Text("+\(hosts.count - 4)")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.tertiary)
                                    }
                                    if durationMs > 0 {
                                        Text(formatDuration(durationMs))
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func statusGlyph(_ status: AssistantToolExecutionStatus) -> some View {
        switch status {
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
        case .denied:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func formatDuration(_ ms: Int) -> String {
        ms >= 1000 ? String(format: "%.1fs", Double(ms) / 1000.0) : "\(ms)ms"
    }
}

// MARK: - Inline SSH Operation Card

public struct SSHOperationCardView: View {
    public let operation: AssistantActivitySummary.SSHOperation
    public let compact: Bool
    public let onInsertCommand: (@MainActor @Sendable (String) -> Void)?
    public let onRunCommand: (@MainActor @Sendable (String) -> Void)?
    public let onOpenTrace: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showOutput = false
    @State private var isHovered = false
    @State private var copied = false
    @State private var pulse = false

    public init(
        operation: AssistantActivitySummary.SSHOperation,
        compact: Bool = false,
        onInsertCommand: (@MainActor @Sendable (String) -> Void)? = nil,
        onRunCommand: (@MainActor @Sendable (String) -> Void)? = nil,
        onOpenTrace: @escaping () -> Void
    ) {
        self.operation = operation
        self.compact = compact
        self.onInsertCommand = onInsertCommand
        self.onRunCommand = onRunCommand
        self.onOpenTrace = onOpenTrace
    }

    private var statusColor: Color {
        switch operation.status {
        case .running: .accentColor
        case .succeeded: .green
        case .failed: .red
        case .denied: .orange
        case .cancelled: .secondary
        }
    }

    private var hasOutput: Bool {
        !operation.outputLines.isEmpty
    }

    private var displayOutput: String {
        let lines = operation.outputLines
        guard !lines.isEmpty else { return "" }
        if showOutput {
            let capped = lines.prefix(60).joined(separator: "\n")
            if lines.count > 60 {
                return capped + "\n… (\(lines.count - 60) more lines — open Trace for full output)"
            }
            return capped
        }
        return ""
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Top bar: live status, label/reason, host badges, duration & quick actions
            HStack(alignment: .center, spacing: 6) {
                statusBadge

                Text(operation.reason?.isEmpty == false ? operation.reason! : operation.title)
                    .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                if operation.durationMs > 0 {
                    Text(formatDuration(operation.durationMs))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                #if os(macOS)
                if isHovered, let cmd = operation.command, !cmd.isEmpty {
                    HStack(spacing: 3) {
                        miniActionButton(copied ? "checkmark" : "doc.on.doc", help: String(localized: "Copy Command")) {
                            AssistantPasteboard.copy(cmd)
                            withAnimation(.snappy(duration: 0.18)) { copied = true }
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.4))
                                withAnimation(.snappy(duration: 0.18)) { copied = false }
                            }
                        }
                        if let onInsertCommand {
                            miniActionButton("text.insert", help: String(localized: "Insert into Terminal")) {
                                onInsertCommand(cmd)
                            }
                        }
                        if let onRunCommand {
                            miniActionButton("play.fill", help: String(localized: "Run in SSH")) {
                                onRunCommand(cmd)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
                #endif
            }

            // Target hosts + sudo badge
            if !operation.hosts.isEmpty || operation.sudo {
                HStack(spacing: 5) {
                    if operation.sudo {
                        Text("sudo")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                    ForEach(operation.hosts.prefix(4), id: \.self) { host in
                        HStack(spacing: 3) {
                            Circle()
                                .fill(statusColor.opacity(0.85))
                                .frame(width: 5, height: 5)
                            Text(host)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                    }
                    if operation.hosts.count > 4 {
                        Text("+\(operation.hosts.count - 4)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            // Terminal-styled shell command line
            if let cmd = operation.command, !cmd.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text("$")
                        .font(.system(size: compact ? 11 : 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(statusColor)
                    Text(cmd)
                        .font(.system(size: compact ? 11 : 11.5, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.92))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }

            // Output toggle & collapsible output view
            if hasOutput {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                                showOutput.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .rotationEffect(.degrees(showOutput ? 90 : 0))
                                Text(showOutput
                                    ? String(localized: "Hide Output")
                                    : String(localized: "Output (\(operation.outputLines.count) lines)"))
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button(action: onOpenTrace) {
                            Text(String(localized: "Full Trace"))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.accentColor.opacity(0.9))
                        }
                        .buttonStyle(.plain)
                    }

                    if showOutput {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(displayOutput)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(operation.isError ? Color.red.opacity(0.92) : Color.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 210)
                        .padding(8)
                        .background(
                            Color.black.opacity(colorScheme == .dark ? 0.28 : 0.045),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
        .padding(9)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    operation.status == .running
                        ? statusColor.opacity(0.42)
                        : (isHovered ? Color.primary.opacity(0.16) : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)),
                    lineWidth: operation.status == .running ? 1.0 : 0.6
                )
        )
        #if os(macOS)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
        #endif
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch operation.status {
        case .running:
            ZStack {
                if !reduceMotion {
                    Circle()
                        .fill(Color.accentColor.opacity(0.28))
                        .frame(width: 14, height: 14)
                        .scaleEffect(pulse ? 1.35 : 0.85)
                        .opacity(pulse ? 0.15 : 0.8)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                                pulse = true
                            }
                        }
                        .onDisappear { pulse = false }
                }
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
            }
            .frame(width: 14, height: 14)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
        case .denied:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func miniActionButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 20)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func formatDuration(_ ms: Int) -> String {
        ms >= 1000 ? String(format: "%.1fs", Double(ms) / 1000.0) : "\(ms)ms"
    }
}
