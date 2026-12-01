//
//  TamioAssistantUI.swift
//  TamioAssistantUI
//
//  Bridges `AssistantUI` into Tamio with `TamioDesign` theming plus
//  compatibility conveniences for Tamio's host-scoped composer, SSH
//  transcript, terminal snapshot capture, and code-block snippet actions.
//

@_exported import AssistantUI
import SwiftUI
@_exported import TamioAssistant
import TamioDesign

public enum TamioAssistantTheme {
    public static var theme: AssistantTheme {
        AssistantTheme(
            accentColor: .rxAccent,
            surfaceColor: .rxSurface,
            composerCornerRadius: 18,
            composerSurfaceStyle: .frosted
        )
    }
}

public extension View {
    func tamioAssistantTheme() -> some View {
        assistantTheme(TamioAssistantTheme.theme)
    }
}

// MARK: - Code Block Action Convenience

public extension AssistantMarkdownCodeActions {
    init(
        contextID _: AnyHashable?,
        onInsertShellCommand: (@MainActor (String) -> Void)? = nil,
        onRunShellCommand: (@MainActor (String) -> Void)? = nil,
        onSaveSnippet: (@MainActor (_ code: String, _ language: String?) -> Void)? = nil
    ) {
        let saveHandler: (@MainActor (AssistantCodeBlock) -> Void)? = if let onSaveSnippet {
            { @MainActor block in onSaveSnippet(block.content, block.language) }
        } else {
            nil
        }
        self.init(
            onInsertCommand: onInsertShellCommand,
            onRunCommand: onRunShellCommand,
            onSaveSnippet: saveHandler,
            customActions: nil
        )
    }

    init(
        onInsertShellCommand: (@MainActor (String) -> Void)?,
        onRunShellCommand: (@MainActor (String) -> Void)? = nil,
        onSaveSnippet: (@MainActor (_ code: String, _ language: String?) -> Void)? = nil
    ) {
        let saveHandler: (@MainActor (AssistantCodeBlock) -> Void)? = if let onSaveSnippet {
            { @MainActor block in onSaveSnippet(block.content, block.language) }
        } else {
            nil
        }
        self.init(
            onInsertCommand: onInsertShellCommand,
            onRunCommand: onRunShellCommand,
            onSaveSnippet: saveHandler,
            customActions: nil
        )
    }

    init(
        onSaveSnippet: @escaping @MainActor (_ code: String, _ language: String?) -> Void
    ) {
        self.init(
            onInsertCommand: nil,
            onRunCommand: nil,
            onSaveSnippet: { @MainActor block in onSaveSnippet(block.content, block.language) },
            customActions: nil
        )
    }
}

// MARK: - Transcript Compatibility Convenience

public extension AssistantTranscriptView {
    init(
        assistant: ServerAssistant,
        session: ConversationSession,
        compact: Bool = false,
        maxReadingWidth: CGFloat? = 820,
        horizontalPadding: CGFloat = 20,
        bottomPadding: CGFloat = 16,
        defaultExpandSSHOperations _: Bool = false,
        codeActions: AssistantMarkdownCodeActions? = nil,
        onRefillComposer: ((String, [AssistantAttachment]) -> Void)? = nil
    ) {
        self.init(
            assistant: assistant,
            session: session,
            codeActions: codeActions ?? AssistantMarkdownCodeActions(onInsertCommand: nil, onRunCommand: nil, onSaveSnippet: nil, customActions: nil),
            zoomNamespace: nil,
            maxReadingWidth: maxReadingWidth,
            horizontalPadding: compact ? min(horizontalPadding, 16) : horizontalPadding,
            bottomInset: bottomPadding,
            onEditToComposer: onRefillComposer
        )
    }
}

// MARK: - Composer Compatibility Helpers & Initializer

public struct TamioScopeChip: View {
    let label: String
    let isFiltered: Bool
    let action: () -> Void

    public init(label: String, isFiltered: Bool, action: @escaping () -> Void) {
        self.label = label
        self.isFiltered = isFiltered
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "server.rack")
                    .font(.caption2.weight(.semibold))
                Text(label)
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(isFiltered ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isFiltered ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.055))
            )
        }
        .buttonStyle(.plain)
    }
}

public struct TamioExtraAttachActions: View {
    let onAttachTerminalSnapshot: (() -> Void)?

    public init(onAttachTerminalSnapshot: (() -> Void)?) {
        self.onAttachTerminalSnapshot = onAttachTerminalSnapshot
    }

    public var body: some View {
        if let onAttachTerminalSnapshot {
            Button(action: onAttachTerminalSnapshot) {
                Label(String(localized: "Capture Terminal Screen"), systemImage: "text.viewfinder")
            }
        }
    }
}

public extension AssistantHistorySection {
    var conversations: [AssistantConversation] { items }
}

public extension UnifiedComposerView where LeadingSettings == TamioScopeChip?, ExtraAttachActions == TamioExtraAttachActions {
    init(
        assistant: ServerAssistant,
        session: ConversationSession,
        text: Binding<String>,
        attachments: Binding<[AssistantAttachment]>,
        placeholder: String? = nil,
        compact _: Bool = false,
        scopeLabel: String? = nil,
        isScopeFiltered: Bool = false,
        onTapScope: (() -> Void)? = nil,
        onTapSkills: (() -> Void)? = nil,
        onAttachFile: (() -> Void)? = nil,
        onAttachTerminalSnapshot: (() -> Void)? = nil,
        externalFocus: FocusState<Bool>.Binding? = nil,
        onDismissKeyboard: (() -> Void)? = nil,
        onSend: ((String, [AssistantAttachment]) -> Void)? = nil
    ) {
        let sendHandler: ((String, [AssistantAttachment]) -> Void)? = if let onSend {
            { msgText, msgAttachments in
                _ = onDismissKeyboard
                onSend(msgText, msgAttachments)
            }
        } else {
            nil
        }
        self.init(
            assistant: assistant,
            session: session,
            placeholder: placeholder,
            text: text,
            attachments: attachments,
            focusBinding: externalFocus,
            zoomNamespace: nil,
            onOpenSkills: onTapSkills,
            onTapContext: nil,
            onCustomAttach: onAttachFile,
            onSend: sendHandler,
            leadingSettings: {
                if let scopeLabel, let onTapScope {
                    TamioScopeChip(label: scopeLabel, isFiltered: isScopeFiltered, action: onTapScope)
                }
            },
            extraAttachActions: {
                TamioExtraAttachActions(onAttachTerminalSnapshot: onAttachTerminalSnapshot)
            }
        )
    }
}
