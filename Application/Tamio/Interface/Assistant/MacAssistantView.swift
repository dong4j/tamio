//
//  MacAssistantView.swift
//  Tamio (macOS)
//
//  Native macOS AI Fleet Assistant built on `TamioAssistant` & `TamioAssistantUI`:
//  - FlowDown time-bucketed multi-session sidebar with debounced full-text
//    search, pin, rename, duplicate, compress, export Markdown, and live
//    running / pending-approval badges
//  - Document-first transcript powered by `Lakr233/MarkdownView`, folded
//    `ActivitySummaryRow` + live `TraceSheetView`, Rewrite presets, View Raw,
//    Redo-in-Composer, and smart sticky-bottom scrolling
//  - Unified FlowDown composer with file/image attachments (picker + drag-drop),
//    tool capability group toggles, Ask/Agent switch, floating cache hint,
//    and in-place spring-morphed `ToolApprovalCardView`
//  - Full AI Providers & Ops Skills managers
//

import AppKit
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioDesign
import TamioModule
import UniformTypeIdentifiers

struct MacAssistantView: View {
    @EnvironmentObject private var store: TamioStore
    @State private var assistant = ServerAssistant.shared
    @State private var providerStore = AIProviderStore.shared
    @State private var skillStore = ServerOpsSkillStore.shared
    @State private var bridge = AssistantAgentBridge.shared

    @State private var inputText = ""
    @State private var pendingAttachments: [AssistantAttachment] = []
    @State private var showHistorySidebar = true
    @AppStorage("sb.moe.tamio.assistantHistoryWidth") private var historySidebarWidth: Double = 248
    @State private var showProvidersSheet = false
    @State private var showSkillsSheet = false
    @State private var showProviderModelPopover = false
    @State private var showHostScopePopover = false
    @State private var showContextPopover = false
    @State private var historySearch = ""
    @State private var matchedSearchIDs: Set<UUID>?
    @State private var toastMessage: String?
    @Namespace private var scopePillNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Dialog states
    @State private var renamingConversation: AssistantConversation?
    @State private var renameTitle = ""
    @State private var renameEmoji = ""

    private var appleReady: Bool { providerStore.isAppleIntelligenceReady }
    private var pccReady: Bool { providerStore.isPrivateCloudComputeReady }
    private var activeConversation: AssistantConversation { assistant.activeConversation }
    private var activeSession: ConversationSession { assistant.activeSession }
    private var effectiveSelection: AIActiveSelection { assistant.effectiveSelection(for: activeConversation.id) }

    private var hasContent: Bool {
        activeSession.messages.contains(where: \.hasVisibleContent)
            || activeSession.approvalGate.hasPendingRequest
            || activeSession.isStreaming
            || activeSession.isLoadingMessages
    }

    private var contextRefreshKey: String {
        let conv = activeConversation
        return "\(conv.id.uuidString)|\(activeSession.messages.count)|\(assistant.contextTokenBudget)|\(conv.compactedUpToMessageID?.uuidString ?? "")|\(conv.effectiveToolsEnabled)|\(conv.effectiveMode.rawValue)|\(assistant.enabledToolGroups.count)|\(conv.pinnedSkillIDs.count)|\(assistant.crossSessionMemoryEnabled)|\(store.machineGroup.machines.count)"
    }

    private var visibleConversations: [AssistantConversation] {
        let q = historySearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let matchedSearchIDs else { return assistant.conversations }
        return assistant.conversations.filter { matchedSearchIDs.contains($0.id) }
    }

    private var historySections: [AssistantHistorySection] {
        AssistantHistoryGrouping.sections(from: visibleConversations)
    }

    private var allGroups: [String] {
        Array(Set(store.machineGroup.machines.map(\.group).filter { !$0.isEmpty })).sorted()
    }

    private var pinnedSkills: [ServerOpsSkill] {
        let ids = assistant.pinnedSkillIDs
        return skillStore.enabledSkills.filter { ids.contains($0.id) }
    }

    private var scopedCountLabel: String {
        let count = assistant.resolvedScopedMachines(for: activeConversation.id).count
        switch assistant.targetScope {
        case .all: return String(localized: "All (\(count))")
        case .group(let group): return "\(group) (\(count))"
        case .hosts: return String(localized: "\(count) Hosts")
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if showHistorySidebar {
                conversationSidebar
                    .frame(width: min(340, max(204, CGFloat(historySidebarWidth))))
                    .transition(.move(edge: .leading).combined(with: .opacity))

                AssistantSidebarDivider(width: $historySidebarWidth, minWidth: 204, maxWidth: 340, defaultWidth: 248)
            }

            mainChatColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: showHistorySidebar)
        .overlay(alignment: .top) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: historySearch) {
            let query = historySearch.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                matchedSearchIDs = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            matchedSearchIDs = await assistant.searchConversationIDs(query: query)
        }
        .task(id: contextRefreshKey) {
            assistant.scheduleContextUsageRefresh(for: activeConversation.id)
        }
        .onAppear {
            bridge.install()
            bridge.inlineApprovalActive = true
            inputText = assistant.draftText
            Task { await providerStore.refreshAppleIntelligenceAvailability() }
        }
        .onDisappear {
            bridge.inlineApprovalActive = false
            assistant.draftText = inputText
            assistant.flushDraft()
        }
        .onChange(of: assistant.activeConversationID) { _, _ in
            inputText = assistant.draftText
            pendingAttachments = []
        }
        .onChange(of: inputText) { _, next in
            if assistant.draftText != next { assistant.draftText = next }
        }
        .sheet(isPresented: $showProvidersSheet) {
            MacAIProviderSettingsSheet(store: providerStore, assistant: assistant) {
                showProvidersSheet = false
            }
        }
        .sheet(isPresented: $showSkillsSheet) {
            MacOpsSkillsSheet(store: skillStore, assistant: assistant) {
                showSkillsSheet = false
            }
        }
        .sheet(item: $renamingConversation) { conv in
            SheetScaffold("Rename Conversation") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        TextField("Emoji", text: $renameEmoji)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 56)
                        TextField("Conversation Title", text: $renameTitle)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                .padding()
                .frame(width: 380)
            } footer: {
                Spacer()
                Button("Cancel") { renamingConversation = nil }
                    .buttonStyle(.rx)
                Button("Save") {
                    assistant.renameConversation(conv.id, title: renameTitle, icon: renameEmoji.isEmpty ? nil : renameEmoji)
                    renamingConversation = nil
                }
                .buttonStyle(.rxPrimary)
                .disabled(renameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Conversation History Sidebar (Time-Bucketed)

    private var conversationSidebar: some View {
        let sidebarBackground: Color = Color.rxSurface.opacity(0.28)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Conversations")
                    .font(.rxBodyStrong)
                    .foregroundStyle(.rxInk)
                Spacer()
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                        _ = assistant.createNewConversation()
                    }
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.rxInkSecondary)
                        .frame(width: 26, height: 24)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("New Conversation")
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.rxInkTertiary)
                TextField("Search titles & messages", text: $historySearch)
                    .textFieldStyle(.plain)
                    .font(.caption)
                if !historySearch.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) { historySearch = "" }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.rxInkTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.rxSurfaceSunken.opacity(0.8), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 0.5)
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 10)

            Hairline()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(historySections) { section in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(section.title)
                                .font(.rxSectionLabel)
                                .foregroundStyle(.rxInkTertiary)
                                .padding(.horizontal, 10)
                                .padding(.top, 2)

                            ForEach(section.conversations) { conv in
                                MacConversationSidebarRow(
                                    conversation: conv,
                                    isSelected: conv.id == assistant.activeConversationID,
                                    isRunning: assistant.executingConversationIDs.contains(conv.id),
                                    needsApproval: bridge.hasPendingApproval(for: conv.id),
                                    onSelect: {
                                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                            assistant.selectConversation(conv.id)
                                        }
                                    },
                                    onTogglePin: {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                                            assistant.togglePin(conv.id)
                                        }
                                    },
                                    onDelete: {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                                            assistant.deleteConversation(conv.id)
                                        }
                                    }
                                )
                                .contextMenu {
                                    conversationContextMenuItems(for: conv)
                                }
                            }
                        }
                    }
                }
                .padding(8)
            }
        }
        .background(sidebarBackground)
    }

    @ViewBuilder
    private func conversationContextMenuItems(for conv: AssistantConversation) -> some View {
        Button {
            renameTitle = conv.title
            renameEmoji = conv.icon
            renamingConversation = conv
        } label: {
            Label("Rename…", systemImage: "pencil")
        }

        Button {
            assistant.togglePin(conv.id)
        } label: {
            Label(conv.isPinned ? String(localized: "Unpin") : String(localized: "Pin"), systemImage: conv.isPinned ? "pin.slash" : "pin")
        }

        Button {
            _ = assistant.duplicateConversation(conv.id)
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }

        Button {
            assistant.compressConversation(conv.id)
        } label: {
            Label("Compress into New Chat", systemImage: "arrow.down.right.and.arrow.up.left")
        }

        Button {
            exportConversationMarkdown(conv)
        } label: {
            Label("Export Markdown…", systemImage: "square.and.arrow.up")
        }

        Divider()

        Button(role: .destructive) {
            assistant.deleteConversation(conv.id)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func exportConversationMarkdown(_ conv: AssistantConversation) {
        let md = assistant.exportMarkdown(for: conv.id)
        let panel = NSSavePanel()
        let safeTitle = conv.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = "\(safeTitle.isEmpty ? "Conversation" : safeTitle).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task.detached(priority: .utility) {
                try? md.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        if let window = NSApp.keyWindow ?? Mac.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    // MARK: - Main Chat Column

    private var mainChatColumn: some View {
        let headerBackground: Color = Color.rxSurface.opacity(0.24)
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                topHeaderBar
                if assistant.isReadyToChat {
                    scopeAndSkillsBar
                }
            }
            .background(headerBackground)

            Hairline()

            if !assistant.isReadyToChat {
                setupRequiredView
                    .transition(.opacity)
            } else if activeSession.isLoadingMessages {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !hasContent {
                emptyChatView
                    .transition(.opacity.combined(with: .scale(scale: 0.99)))
            } else {
                AssistantTranscriptView(
                    assistant: assistant,
                    session: activeSession,
                    compact: false,
                    maxReadingWidth: 820,
                    horizontalPadding: 22,
                    bottomPadding: 20,
                    defaultExpandSSHOperations: assistant.inlineActivityStepsEnabled,
                    codeActions: AssistantMarkdownCodeActions(
                        onSaveSnippet: { code, lang in
                            saveSnippet(code: code, language: lang)
                        }
                    ),
                    onRefillComposer: { text, attachments in
                        inputText = text
                        assistant.draftText = text
                        pendingAttachments = attachments
                    }
                )
                .id(activeConversation.id)
                .transition(.opacity)
            }

            if assistant.isReadyToChat {
                UnifiedComposerView(
                    assistant: assistant,
                    session: activeSession,
                    text: $inputText,
                    attachments: $pendingAttachments,
                    compact: false,
                    scopeLabel: store.machineGroup.machines.isEmpty ? nil : scopedCountLabel,
                    isScopeFiltered: assistant.targetScope.isFiltered,
                    onTapScope: store.machineGroup.machines.isEmpty ? nil : { showHostScopePopover.toggle() },
                    onTapSkills: { showSkillsSheet = true },
                    onAttachFile: { openFileAttachmentPicker() },
                    onSend: { text, attachments in
                        assistant.draftText = ""
                        assistant.flushDraft()
                        activeSession.send(text, attachments: attachments)
                    }
                )
                .frame(maxWidth: 820)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 14)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hasContent)
    }

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                    showHistorySidebar.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.rx)
            .help("Toggle Conversation History")

            providerAndModelMenu

            contextUsagePill

            Spacer()

            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                    assistant.inlineActivityStepsEnabled.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "terminal")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(String(localized: "Inline Steps"))
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(assistant.inlineActivityStepsEnabled ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    assistant.inlineActivityStepsEnabled ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help(String(localized: "Show thinking and SSH tool operations inline"))

            Button {
                showSkillsSheet = true
            } label: {
                Label("Ops Skills (\(skillStore.enabledSkills.count))", systemImage: "wand.and.stars")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.rx)

            Button {
                showProvidersSheet = true
            } label: {
                Label("AI Providers", systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.rx)

            Menu {
                conversationContextMenuItems(for: activeConversation)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Conversation Actions")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, assistant.isReadyToChat ? 6 : 10)
    }

    private var contextUsagePill: some View {
        let usage = assistant.cachedContextUsage(for: activeConversation.id)
        let ratio = usage.budget > 0 ? Double(usage.usedTokens) / Double(usage.budget) : 0
        let tint: Color = ratio >= 0.90 ? .orange : (ratio >= 0.75 ? .yellow : .secondary)
        let bg: Color = ratio >= 0.75 ? tint.opacity(0.14) : Color.primary.opacity(0.05)

        return Button {
            showContextPopover.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: usage.isCompacted ? "arrow.down.right.and.arrow.up.left" : "memorychip")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("\(Self.formatCompactTokens(usage.usedTokens)) / \(Self.formatCompactTokens(usage.budget))")
                    .font(.caption.weight(.medium).monospacedDigit())
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(bg, in: Capsule())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Context window usage and memory settings"))
        .popover(isPresented: $showContextPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Context Window")
                        .font(.rxBodyStrong)
                    Spacer()
                    if usage.isCompacted {
                        Text("Compacted")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: min(1.0, max(0.0, ratio)))
                        .tint(ratio >= 0.90 ? .orange : (ratio >= 0.75 ? .yellow : Color.accentColor))
                    Text("Estimated \(Self.formatCompactTokens(usage.usedTokens)) tokens of \(Self.formatCompactTokens(usage.budget)) budget")
                        .font(.caption)
                        .foregroundStyle(.rxInkSecondary)
                }

                Divider()

                HStack {
                    Text("Token Budget")
                        .font(.subheadline)
                    Spacer()
                    Picker("", selection: $assistant.contextTokenBudget) {
                        Text("64K").tag(64_000)
                        Text("128K").tag(128_000)
                        Text("200K").tag(200_000)
                        Text("400K").tag(400_000)
                        Text("1M").tag(1_000_000)
                    }
                    .labelsHidden()
                    .frame(width: 96)
                }

                Toggle("Auto-Compact Long Context", isOn: $assistant.autoCompactContextEnabled)
                    .font(.subheadline)

                Toggle("Cross-Session Memory", isOn: $assistant.crossSessionMemoryEnabled)
                    .font(.subheadline)

                Divider()

                HStack(spacing: 8) {
                    Button {
                        showContextPopover = false
                        activeSession.compactContextNow()
                    } label: {
                        Label("Compact In-Place", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    .buttonStyle(.rx)
                    .disabled(activeSession.isStreaming || activeSession.isCompactingContext || activeSession.messages.count < 10)

                    Spacer()

                    Button {
                        showContextPopover = false
                        assistant.compressConversation(activeConversation.id)
                    } label: {
                        Text("New Compressed Chat")
                    }
                    .buttonStyle(.rx)
                    .disabled(activeSession.isStreaming || activeSession.messages.isEmpty)
                }
            }
            .padding(14)
            .frame(width: 320)
        }
    }

    private static func formatCompactTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            let m = Double(count) / 1_000_000
            return m == floor(m) ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        if count >= 1_000 {
            return "\(Int((Double(count) / 1_000).rounded()))K"
        }
        return "\(count)"
    }

    private var providerAndModelMenu: some View {
        Button {
            showProviderModelPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(assistant.activeProviderLabel)
                    .font(.rxBodyStrong)
                    .foregroundStyle(.rxInk)
                let model = assistant.activeModelLabel()
                if !model.isEmpty {
                    Text(model)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.rxInkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.rxInkTertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showProviderModelPopover, arrowEdge: .bottom) {
            MacProviderModelPopover(
                providerStore: providerStore,
                assistant: assistant,
                appleReady: appleReady,
                pccReady: pccReady,
                effectiveSelection: effectiveSelection,
                onManageProviders: {
                    showProviderModelPopover = false
                    showProvidersSheet = true
                },
                onDismiss: {
                    showProviderModelPopover = false
                }
            )
        }
    }

    // MARK: - Target Scope & Pinned Skills Bar

    private var scopeAndSkillsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                scopePill(
                    title: String(localized: "All Servers (\(store.machineGroup.machines.count))"),
                    icon: "server.rack",
                    selected: assistant.targetScope == .all
                ) {
                    assistant.targetScope = .all
                }

                ForEach(allGroups, id: \.self) { group in
                    let count = store.machineGroup.machines.filter { $0.group == group }.count
                    scopePill(
                        title: "\(group) (\(count))",
                        icon: "folder",
                        selected: assistant.targetScope == .group(group)
                    ) {
                        assistant.targetScope = .group(group)
                    }
                }

                let selectedHostCount: Int = {
                    if case .hosts(let ids) = assistant.targetScope { return ids.count }
                    return 0
                }()
                Button {
                    showHostScopePopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checklist")
                            .font(.system(size: 10, weight: .semibold))
                        Text(selectedHostCount > 0 ? String(localized: "\(selectedHostCount) Selected") : String(localized: "Select Hosts"))
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        selectedHostCount > 0 ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                        in: Capsule()
                    )
                    .foregroundStyle(selectedHostCount > 0 ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showHostScopePopover, arrowEdge: .bottom) {
                    MacHostScopePopover(
                        machines: store.machineGroup.machines,
                        scope: Binding(
                            get: { assistant.targetScope },
                            set: { assistant.targetScope = $0 }
                        )
                    )
                }

                if !pinnedSkills.isEmpty {
                    Divider().frame(height: 14).padding(.horizontal, 2)
                    ForEach(pinnedSkills) { skill in
                        HStack(spacing: 4) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.orange)
                            Text(skill.name)
                                .font(.caption.weight(.medium))
                            Button {
                                assistant.togglePinnedSkill(skill.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
        }
    }

    private func scopePill(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                action()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background {
                if selected {
                    Capsule()
                        .fill(Color.accentColor.opacity(0.18))
                        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.6))
                        .matchedGeometryEffect(id: "assistant-scope-pill", in: scopePillNamespace)
                } else {
                    Capsule().fill(Color.primary.opacity(0.05))
                }
            }
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    private var setupRequiredView: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 72, height: 72)
                Image(systemName: "sparkles")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            .rxPop()
            Text("Configure an AI Provider")
                .font(.title3.bold())
            Text("Connect OpenAI, Anthropic Claude, Gemini, DeepSeek, Ollama, or enable Apple Intelligence to manage your SSH servers with live metrics and approval-gated MCP tools.")
                .font(.subheadline)
                .foregroundStyle(.rxInkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Button("Manage AI Providers…") { showProvidersSheet = true }
                .buttonStyle(.rxPrimary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyChatView: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 32)
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color.accentColor.opacity(0.24), Color.accentColor.opacity(0.02)],
                                    center: .center,
                                    startRadius: 6,
                                    endRadius: 40
                                )
                            )
                            .frame(width: 76, height: 76)
                        Image(systemName: "sparkles")
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .rxPop()

                    Text("Tamio AI Fleet Assistant")
                        .font(.title2.bold())
                        .rxRise(0)

                    Text("Inspect live metrics, diagnose services, and run approval-gated commands across your servers.")
                        .font(.subheadline)
                        .foregroundStyle(.rxInkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                        .rxRise(1)

                    if !store.machineGroup.machines.isEmpty {
                        HStack(spacing: 6) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text(scopedCountLabel)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.rxInkSecondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                        .rxRise(2)
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    MacQuickPromptCard(
                        title: "Fleet Health Check",
                        subtitle: "CPU, memory, disk & load across servers",
                        icon: "heart.text.square",
                        tint: .green
                    ) {
                        activeSession.send("Run a fleet health check across my servers: summarize CPU, memory, disk usage, load average, and flag any anomalies.")
                    }
                    .rxRise(2)

                    MacQuickPromptCard(
                        title: "Batch Disk & Log Audit",
                        subtitle: "Large dirs, journalctl & Docker space",
                        icon: "internaldrive",
                        tint: .orange
                    ) {
                        activeSession.send("Check disk usage across my servers and find the largest directories, systemd journal size, and reclaimable Docker space.")
                    }
                    .rxRise(3)

                    MacQuickPromptCard(
                        title: "Docker Fleet Audit",
                        subtitle: "Exited, restarting & unhealthy containers",
                        icon: "shippingbox",
                        tint: .blue
                    ) {
                        activeSession.send("Check Docker containers across my servers and highlight any exited, restarting, or unhealthy containers.")
                    }
                    .rxRise(4)

                    MacQuickPromptCard(
                        title: "Security & SSH Baseline",
                        subtitle: "Open ports, SSH policy & failed logins",
                        icon: "lock.shield",
                        tint: .purple
                    ) {
                        activeSession.send("Audit open listening ports, SSH authentication policy, and recent failed login attempts across my servers.")
                    }
                    .rxRise(5)
                }
                .frame(maxWidth: 700)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Attachments & Snippets

    private func openFileAttachmentPicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText, .sourceCode, .json, .yaml, .log, .image]
        let handleSelection: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in
                let loaded = await Task.detached(priority: .userInitiated) {
                    urls.compactMap { AssistantAttachmentLoader.load(from: $0) }
                }.value
                pendingAttachments.append(contentsOf: loaded)
            }
        }
        if let window = NSApp.keyWindow ?? Mac.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: handleSelection)
        } else {
            panel.begin(completionHandler: handleSelection)
        }
    }

    private func saveSnippet(code: String, language: String?) {
        let firstLine = code.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "AI Snippet"
        let cleanName = String(firstLine.trimmingCharacters(in: .whitespaces).prefix(48))
        var snippet = RDSnippet()
        snippet.name = cleanName.isEmpty ? "AI Snippet" : cleanName
        snippet.group = "AI Assistant"
        snippet.code = code
        if let language, !language.isEmpty {
            snippet.comment = "Saved from Tamio AI (\(language))"
        }
        store.snippetGroup.insert(snippet)
        flashToast(String(localized: "Saved to Snippets"))
    }

    private func flashToast(_ message: String) {
        withAnimation(.snappy) { toastMessage = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.snappy) {
                if toastMessage == message { toastMessage = nil }
            }
        }
    }
}

// MARK: - Sidebar Row, Divider & Quick Prompt Card

private struct MacConversationSidebarRow: View {
    let conversation: AssistantConversation
    let isSelected: Bool
    let isRunning: Bool
    let needsApproval: Bool
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false
    @State private var runningPulse = false

    var body: some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(isSelected ? Color.accentColor : Color.clear)
                .frame(width: 3, height: isSelected ? 18 : 6)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isSelected)

            Button(action: onSelect) {
                HStack(spacing: 7) {
                    if conversation.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                    }
                    if !conversation.icon.isEmpty {
                        Text(conversation.icon)
                            .font(.system(size: 12))
                    }
                    Text(conversation.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if isRunning {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                            .scaleEffect(runningPulse ? 1.3 : 0.75)
                            .opacity(runningPulse ? 1 : 0.4)
                            .onAppear {
                                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                                    runningPulse = true
                                }
                            }
                            .onDisappear { runningPulse = false }
                    }
                    if needsApproval {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered && !isRunning {
                HStack(spacing: 2) {
                    Button(action: onTogglePin) {
                        Image(systemName: conversation.isPinned ? "pin.slash" : "pin")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(conversation.isPinned ? String(localized: "Unpin") : String(localized: "Pin"))

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Delete"))
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            isSelected
                ? Color.accentColor.opacity(0.14)
                : (isHovered ? Color.primary.opacity(0.05) : Color.clear),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
    }
}

private struct AssistantSidebarDivider: View {
    @Binding var width: Double
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let defaultWidth: CGFloat

    @State private var isHovered = false
    @State private var isDragging = false
    @State private var cursorPushed = false
    @State private var startWidth: CGFloat?

    private func syncCursor() {
        let shouldShow = isHovered || isDragging
        if shouldShow && !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !shouldShow && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isDragging ? Color.accentColor.opacity(0.6) : (isHovered ? Color.primary.opacity(0.22) : Color.rxHairline))
                .frame(width: isDragging || isHovered ? 2 : 1)
                .animation(.easeOut(duration: 0.14), value: isHovered || isDragging)
        }
        .frame(width: 7)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            syncCursor()
        }
        .onDisappear {
            isHovered = false
            isDragging = false
            syncCursor()
        }
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                width = Double(defaultWidth)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if startWidth == nil {
                        startWidth = CGFloat(width)
                        isDragging = true
                        syncCursor()
                    }
                    let proposed = (startWidth ?? CGFloat(width)) + value.translation.width
                    width = Double(min(maxWidth, max(minWidth, proposed)))
                }
                .onEnded { _ in
                    startWidth = nil
                    isDragging = false
                    syncCursor()
                }
        )
    }
}

private struct MacQuickPromptCard: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let icon: String
    let tint: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                    Text(subtitle)
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.rxInkTertiary)
                    .opacity(isHovered ? 1 : 0)
                    .offset(x: isHovered ? 0 : -4, y: isHovered ? 0 : 4)
            }
            .padding(13)
            .rxCard()
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                    .strokeBorder(isHovered ? tint.opacity(0.38) : Color.clear, lineWidth: 1)
            )
            .offset(y: isHovered ? -1.5 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Host Scope Multi-Select Popover

private struct MacHostScopePopover: View {
    let machines: [RDMachine]
    @Binding var scope: AssistantTargetScope
    @State private var search = ""

    private var selectedIDs: Set<RDMachine.ID> {
        if case .hosts(let ids) = scope { return ids }
        return []
    }

    private var filtered: [RDMachine] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return machines }
        return machines.filter {
            $0.name.lowercased().contains(q)
                || $0.remoteAddress.lowercased().contains(q)
                || $0.group.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Target Servers").font(.rxBodyStrong)
                Spacer()
                if !selectedIDs.isEmpty {
                    Button("Clear") { scope = .all }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }

            TextField("Filter servers", text: $search)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(filtered) { machine in
                        let checked = selectedIDs.contains(machine.id)
                        Button {
                            var next = selectedIDs
                            if checked { next.remove(machine.id) } else { next.insert(machine.id) }
                            scope = next.isEmpty ? .all : .hosts(next)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(checked ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(machine.name).font(.subheadline)
                                    Text(machine.remoteAddress).font(.caption2.monospaced()).foregroundStyle(.rxInkSecondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(12)
        .frame(width: 280)
    }
}

// MARK: - Searchable Provider & Model Popover

private struct MacProviderModelPopover: View {
    @Bindable var providerStore: AIProviderStore
    @Bindable var assistant: ServerAssistant
    let appleReady: Bool
    let pccReady: Bool
    let effectiveSelection: AIActiveSelection
    let onManageProviders: () -> Void
    let onDismiss: () -> Void

    @State private var expandedProviderID: String?
    @State private var modelSearch = ""

    private var activeCustomProviderID: String? {
        if case .custom(let id) = effectiveSelection { return id }
        return nil
    }

    private var selectedProviderForModels: AIProviderConfig? {
        let targetID = expandedProviderID ?? activeCustomProviderID
        return targetID.flatMap { providerStore.provider(id: $0) }
    }

    private var filteredModels: [String] {
        guard let provider = selectedProviderForModels else { return [] }
        let all = provider.mergedModels
        let q = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                if appleReady {
                    providerRow(
                        title: String(localized: "Apple Intelligence (On-Device)"),
                        subtitle: nil,
                        icon: "sparkles",
                        selected: effectiveSelection == .appleIntelligence
                    ) {
                        assistant.setActiveConversationProvider(.appleIntelligence)
                        onDismiss()
                    }
                }
                if pccReady {
                    providerRow(
                        title: String(localized: "Apple Intelligence (PCC)"),
                        subtitle: nil,
                        icon: "cloud",
                        selected: effectiveSelection == .applePrivateCloudCompute
                    ) {
                        assistant.setActiveConversationProvider(.applePrivateCloudCompute)
                        onDismiss()
                    }
                }

                if !providerStore.enabledProviders.isEmpty {
                    if appleReady || pccReady { Divider().padding(.vertical, 2) }
                    ForEach(providerStore.enabledProviders) { provider in
                        let isActive = effectiveSelection == .custom(providerId: provider.id)
                        let isInspecting = selectedProviderForModels?.id == provider.id
                        HStack(spacing: 6) {
                            providerRow(
                                title: provider.name,
                                subtitle: provider.model,
                                icon: provider.kind.systemImage,
                                selected: isActive
                            ) {
                                assistant.setActiveConversationProvider(.custom(providerId: provider.id), modelOverride: provider.model)
                                expandedProviderID = provider.id
                                if provider.mergedModels.count <= 1 {
                                    onDismiss()
                                }
                            }
                            if provider.mergedModels.count > 1 {
                                Button {
                                    expandedProviderID = provider.id
                                    modelSearch = ""
                                } label: {
                                    Text("\(provider.mergedModels.count)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(isInspecting ? Color.accentColor : .secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            isInspecting ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(String(localized: "Browse models"))
                            }
                        }
                    }
                }
            }

            if let provider = selectedProviderForModels, provider.mergedModels.count > 1 {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(provider.name) Models")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.rxInkSecondary)
                        Spacer()
                        Text("\(filteredModels.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.rxInkTertiary)
                    }
                    TextField("Search models…", text: $modelSearch)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)

                    let activeModel = effectiveSelection == .custom(providerId: provider.id)
                        ? assistant.activeModelLabel()
                        : provider.model
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(filteredModels, id: \.self) { m in
                                let isCurrent = effectiveSelection == .custom(providerId: provider.id) && activeModel == m
                                Button {
                                    assistant.setActiveConversationModel(m, for: provider.id)
                                    onDismiss()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: isCurrent ? "checkmark" : "cpu")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                                            .frame(width: 14)
                                        Text(m)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 4)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(
                                        isCurrent ? Color.accentColor.opacity(0.12) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
            }

            Divider()

            Button {
                onManageProviders()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption)
                    Text("Manage AI Providers…")
                        .font(.subheadline)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 320)
    }

    private func providerRow(
        title: String,
        subtitle: String?,
        icon: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: selected ? "checkmark" : icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.accentColor : .primary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.rxInkSecondary)
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                selected ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct MacModelPresetsPopover: View {
    let models: [String]
    let recommended: Set<String>
    @Binding var selectedModel: String
    let onSelect: () -> Void

    @State private var search = ""

    private var filtered: [String] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return models }
        return models.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Select Model")
                    .font(.rxBodyStrong)
                Spacer()
                Text("\(filtered.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.rxInkTertiary)
            }

            TextField("Filter models…", text: $search)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filtered, id: \.self) { m in
                        let isCurrent = selectedModel == m
                        Button {
                            selectedModel = m
                            onSelect()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isCurrent ? "checkmark" : "cpu")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                                    .frame(width: 14)
                                Text(m)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                if recommended.contains(m) {
                                    Text("Recommended")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(
                                isCurrent ? Color.accentColor.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 280)
        }
        .padding(12)
        .frame(width: 320)
    }
}

// MARK: - AI Providers & Preferences Sheet

private struct MacAIProviderSettingsSheet: View {
    @Bindable var store: AIProviderStore
    @Bindable var assistant: ServerAssistant
    let close: () -> Void

    @State private var editingID: String?
    @State private var kind: AIProviderKind = .openAI
    @State private var name = ""
    @State private var baseURL = ""
    @State private var appendV1Suffix = true
    @State private var model = ""
    @State private var apiKey = ""
    @State private var discoveredModels: [String] = []
    @State private var sortedModelChoices: [String] = []
    @State private var showModelPresetsPopover = false
    @State private var isTesting = false
    @State private var isFetchingModels = false
    @State private var testResult: AIProviderTestResult?
    @State private var fetchError: String?

    private var appleStatus: AppleIntelligenceStatus { store.appleIntelligenceStatus }
    private var pccStatus: ApplePrivateCloudComputeStatus { store.privateCloudComputeStatus }

    private var draftConfig: AIProviderConfig {
        AIProviderConfig(
            id: editingID ?? UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.displayName : name,
            kind: kind,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.defaultBaseURL : baseURL,
            appendV1Suffix: appendV1Suffix,
            model: model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.defaultModel : model,
            availableModels: discoveredModels.isEmpty ? kind.recommendedModels : discoveredModels
        )
    }

    var body: some View {
        SheetScaffold("AI Providers") {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Apple Intelligence").font(.rxBodyStrong)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Apple Intelligence (On-Device)").font(.subheadline.weight(.medium))
                                Text(appleStatus.localizedDescription).font(.caption).foregroundStyle(.rxInkSecondary)
                            }
                            Spacer()
                            Button(store.activeSelection == .appleIntelligence ? String(localized: "Active") : String(localized: "Use")) {
                                store.selectActive(.appleIntelligence)
                            }
                            .buttonStyle(.rx)
                            .disabled(appleStatus != .available)
                        }
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Apple Intelligence (PCC)").font(.subheadline.weight(.medium))
                                Text(pccStatus.localizedDescription).font(.caption).foregroundStyle(.rxInkSecondary)
                            }
                            Spacer()
                            Toggle("", isOn: $store.privateCloudComputeEnabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                            Button(store.activeSelection == .applePrivateCloudCompute ? String(localized: "Active") : String(localized: "Use")) {
                                store.selectActive(.applePrivateCloudCompute)
                            }
                            .buttonStyle(.rx)
                            .disabled(pccStatus != .available || !store.privateCloudComputeEnabled)
                        }
                    }
                    .padding(12)
                    .rxCard()

                    if !store.providers.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Configured Providers").font(.rxBodyStrong)
                            ForEach(store.providers) { provider in
                                let isActive = store.activeSelection == .custom(providerId: provider.id)
                                HStack(spacing: 10) {
                                    Image(systemName: provider.kind.systemImage)
                                        .foregroundStyle(provider.kind.tintColor)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(provider.name).font(.subheadline.weight(.medium))
                                            if isActive {
                                                Text("Active")
                                                    .font(.caption2.weight(.semibold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1)
                                                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                                                    .foregroundStyle(Color.accentColor)
                                            }
                                        }
                                        Text("\(provider.model) · \(provider.resolvedBaseURL)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.rxInkSecondary)
                                    }
                                    Spacer()
                                    Button("Edit") { loadForEditing(provider) }
                                        .buttonStyle(.rx)
                                    Button("Use") { store.selectActive(.custom(providerId: provider.id)) }
                                        .buttonStyle(.rx)
                                        .disabled(isActive)
                                    Button("Delete", role: .destructive) {
                                        if editingID == provider.id { resetForm() }
                                        store.deleteProvider(id: provider.id)
                                    }
                                    .buttonStyle(.rx)
                                }
                                if provider.id != store.providers.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .padding(12)
                        .rxCard()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(editingID == nil ? String(localized: "Add Remote Provider") : String(localized: "Edit Remote Provider"))
                                .font(.rxBodyStrong)
                            Spacer()
                            if editingID != nil {
                                Button("Cancel Edit") { resetForm() }
                                    .buttonStyle(.link)
                                    .font(.caption)
                            }
                        }

                        Picker("Provider", selection: $kind) {
                            ForEach(AIProviderKind.allCases) { item in
                                Text(item.displayName).tag(item)
                            }
                        }
                        .onChange(of: kind) { _, next in
                            if editingID == nil {
                                name = next.displayName
                                baseURL = next.defaultBaseURL
                                appendV1Suffix = next.defaultAppendV1Suffix
                                model = next.defaultModel
                                discoveredModels = next.recommendedModels
                                testResult = nil
                                fetchError = nil
                            }
                        }

                        TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                        TextField("Base URL", text: $baseURL).textFieldStyle(.roundedBorder)
                        Toggle("Automatically append /v1 suffix", isOn: $appendV1Suffix)
                            .font(.caption)

                        HStack(spacing: 8) {
                            TextField("Model", text: $model).textFieldStyle(.roundedBorder)
                            if !sortedModelChoices.isEmpty {
                                Button {
                                    showModelPresetsPopover.toggle()
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("Presets")
                                        Text("(\(sortedModelChoices.count))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.rxInkSecondary)
                                    }
                                }
                                .buttonStyle(.rx)
                                .fixedSize()
                                .popover(isPresented: $showModelPresetsPopover, arrowEdge: .bottom) {
                                    MacModelPresetsPopover(
                                        models: sortedModelChoices,
                                        recommended: Set(kind.recommendedModels),
                                        selectedModel: $model
                                    ) {
                                        showModelPresetsPopover = false
                                    }
                                }
                            }
                            Button {
                                fetchModels()
                            } label: {
                                if isFetchingModels {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("Fetch Models")
                                }
                            }
                            .buttonStyle(.rx)
                            .disabled(isFetchingModels)
                        }

                        SecureField(kind.requiresAPIKey ? String(localized: "API Key") : String(localized: "API Key (Optional)"), text: $apiKey)
                            .textFieldStyle(.roundedBorder)

                        if let result = testResult {
                            HStack(spacing: 6) {
                                Image(systemName: result.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(result.succeeded ? .green : .red)
                                Text(result.succeeded ? "\(result.message) (\(result.latencyMs) ms)" : result.message)
                                    .font(.caption)
                                    .foregroundStyle(result.succeeded ? .green : .red)
                            }
                        }
                        if let fetchError {
                            Text(fetchError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        HStack(spacing: 8) {
                            Button {
                                runConnectionTest()
                            } label: {
                                if isTesting {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("Test Connection")
                                }
                            }
                            .buttonStyle(.rx)
                            .disabled(isTesting)

                            Spacer()

                            Button(editingID == nil ? String(localized: "Add Provider") : String(localized: "Save Changes")) {
                                saveProvider()
                            }
                            .buttonStyle(.rxPrimary)
                        }
                    }
                    .padding(12)
                    .rxCard()

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Assistant Preferences").font(.rxBodyStrong)
                        Toggle("Show Activity Steps Inline (list thoughts & tool calls in chat)", isOn: $assistant.inlineActivityStepsEnabled)
                            .font(.subheadline)
                        Toggle("Auto-Compact Long Context (rolling summary when near budget)", isOn: $assistant.autoCompactContextEnabled)
                            .font(.subheadline)
                        Toggle("Cross-Session Memory (inject recent chat summaries)", isOn: $assistant.crossSessionMemoryEnabled)
                            .font(.subheadline)
                        HStack {
                            Text("Context Token Budget").font(.subheadline)
                            Spacer()
                            Picker("", selection: $assistant.contextTokenBudget) {
                                Text("64K").tag(64_000)
                                Text("128K").tag(128_000)
                                Text("200K").tag(200_000)
                                Text("400K").tag(400_000)
                                Text("1M").tag(1_000_000)
                            }
                            .labelsHidden()
                            .frame(width: 110)
                        }
                    }
                    .padding(12)
                    .rxCard()
                }
                .padding()
            }
            .frame(width: 580, height: 600)
            .onAppear {
                if baseURL.isEmpty {
                    name = kind.displayName
                    baseURL = kind.defaultBaseURL
                    appendV1Suffix = kind.defaultAppendV1Suffix
                    model = kind.defaultModel
                    discoveredModels = kind.recommendedModels
                }
                rebuildModelChoices()
            }
            .task {
                await store.refreshAppleIntelligenceAvailability()
            }
            .onChange(of: discoveredModels) { _, _ in
                rebuildModelChoices()
            }
            .onChange(of: kind) { _, _ in
                rebuildModelChoices()
            }
        } footer: {
            Spacer()
            Button("Done", action: close).buttonStyle(.rxPrimary)
        }
    }

    private func rebuildModelChoices() {
        sortedModelChoices = Array(Set(discoveredModels + kind.recommendedModels)).sorted()
    }

    private func loadForEditing(_ provider: AIProviderConfig) {
        editingID = provider.id
        kind = provider.kind
        name = provider.name
        baseURL = provider.baseURL
        appendV1Suffix = provider.appendV1Suffix
        model = provider.model
        discoveredModels = provider.availableModels
        rebuildModelChoices()
        apiKey = ""
        testResult = nil
        fetchError = nil
        let targetID = provider.id
        Task { @MainActor in
            let fetched = await store.apiKeyAsync(for: targetID)
            guard editingID == targetID, apiKey.isEmpty else { return }
            apiKey = fetched ?? ""
        }
    }

    private func resetForm() {
        editingID = nil
        kind = .openAI
        name = kind.displayName
        baseURL = kind.defaultBaseURL
        appendV1Suffix = kind.defaultAppendV1Suffix
        model = kind.defaultModel
        apiKey = ""
        discoveredModels = kind.recommendedModels
        testResult = nil
        fetchError = nil
    }

    private func saveProvider() {
        let cfg = draftConfig
        if editingID != nil {
            try? store.updateProvider(cfg, apiKey: apiKey)
        } else {
            try? store.addProvider(cfg, apiKey: apiKey, makeActive: true)
        }
        resetForm()
    }

    private func runConnectionTest() {
        isTesting = true
        testResult = nil
        fetchError = nil
        let cfg = draftConfig
        let key = apiKey
        Task {
            let result = await store.testConnection(for: cfg, apiKeyOverride: key.isEmpty ? nil : key)
            testResult = result
            if !result.discoveredModels.isEmpty {
                discoveredModels = result.discoveredModels
            }
            isTesting = false
        }
    }

    private func fetchModels() {
        isFetchingModels = true
        fetchError = nil
        let cfg = draftConfig
        let key = apiKey
        Task {
            do {
                let models = try await store.fetchModels(for: cfg, apiKeyOverride: key.isEmpty ? nil : key)
                if !models.isEmpty {
                    discoveredModels = models
                    if model.isEmpty { model = models[0] }
                }
            } catch {
                fetchError = error.localizedDescription
            }
            isFetchingModels = false
        }
    }
}

// MARK: - Ops Skills Sheet

private struct MacOpsSkillsSheet: View {
    @Bindable var store: ServerOpsSkillStore
    let assistant: ServerAssistant
    let close: () -> Void

    @State private var search = ""
    @State private var selectedCategory: ServerOpsSkillCategory?
    @State private var importURL = ""
    @State private var isImportingURL = false
    @State private var importStatus: String?

    private var filteredSkills: [ServerOpsSkill] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.skills.filter { skill in
            if let cat = selectedCategory, skill.category != cat { return false }
            if q.isEmpty { return true }
            return skill.name.lowercased().contains(q)
                || skill.description.lowercased().contains(q)
        }
    }

    var body: some View {
        SheetScaffold("Ops Skills") {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Import SKILL.md from GitHub or raw URL…", text: $importURL)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            importFromURL()
                        } label: {
                            if isImportingURL {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text("Import URL")
                            }
                        }
                        .buttonStyle(.rx)
                        .disabled(importURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImportingURL)

                        Button("Import File…") {
                            importFromFile()
                        }
                        .buttonStyle(.rx)
                    }

                    if let importStatus {
                        Text(importStatus)
                            .font(.caption)
                            .foregroundStyle(.rxInkSecondary)
                    }

                    HStack(spacing: 8) {
                        TextField("Search skills", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                        Picker("Category", selection: $selectedCategory) {
                            Text("All Categories").tag(ServerOpsSkillCategory?.none)
                            ForEach(ServerOpsSkillCategory.allCases) { cat in
                                Text(cat.displayName).tag(ServerOpsSkillCategory?.some(cat))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(filteredSkills) { skill in
                            let isPinned = assistant.pinnedSkillIDs.contains(skill.id)
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { skill.isEnabled },
                                    set: { _ in store.toggleEnabled(id: skill.id) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Image(systemName: skill.category.systemImage)
                                            .font(.caption)
                                            .foregroundStyle(Color.accentColor)
                                        Text(skill.name).font(.subheadline.weight(.medium))
                                        if !skill.isBuiltIn {
                                            Text("Custom")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.purple.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.purple)
                                        }
                                    }
                                    Text(skill.description)
                                        .font(.caption)
                                        .foregroundStyle(.rxInkSecondary)
                                }

                                Spacer()

                                Button {
                                    assistant.togglePinnedSkill(skill.id)
                                } label: {
                                    Image(systemName: isPinned ? "pin.fill" : "pin")
                                        .foregroundStyle(isPinned ? .orange : .secondary)
                                }
                                .buttonStyle(.rx)
                                .help(isPinned ? String(localized: "Unpin from chat") : String(localized: "Pin to current chat"))

                                Button("Run") {
                                    assistant.activeSession.send(skill.effectiveRunPrompt)
                                    close()
                                }
                                .buttonStyle(.rx)

                                if !skill.isBuiltIn {
                                    Button(role: .destructive) {
                                        store.deleteSkill(id: skill.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.rx)
                                }
                            }
                            .padding(10)
                            .rxCard()
                        }
                    }
                    .padding(16)
                }
            }
            .frame(width: 640, height: 540)
        } footer: {
            Spacer()
            Button("Done", action: close).buttonStyle(.rxPrimary)
        }
    }

    private func importFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = false
        let handleSelection: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let text = try await Task.detached(priority: .userInitiated) {
                        try String(contentsOf: url, encoding: .utf8)
                    }.value
                    let skill = store.importFromMarkdown(text, sourceURL: url.lastPathComponent)
                    importStatus = String(localized: "Imported skill \"\(skill.name)\".")
                } catch {
                    importStatus = error.localizedDescription
                }
            }
        }
        if let window = NSApp.keyWindow ?? Mac.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: handleSelection)
        } else {
            panel.begin(completionHandler: handleSelection)
        }
    }

    private func importFromURL() {
        let raw = importURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isImportingURL = true
        importStatus = nil
        Task {
            do {
                let skill = try await store.importFromURL(raw)
                importURL = ""
                importStatus = String(localized: "Imported skill \"\(skill.name)\".")
            } catch {
                importStatus = error.localizedDescription
            }
            isImportingURL = false
        }
    }
}
