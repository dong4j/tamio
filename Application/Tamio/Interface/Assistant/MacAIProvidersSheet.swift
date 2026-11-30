//
//  MacAIProvidersSheet.swift
//  Tamio (macOS)
//
//  Two-column Master-Detail sheet for configuring Apple Intelligence, remote
//  AI providers (with vector brand logos, model discovery, and live connection
//  testing), and Assistant context/memory preferences.
//

import SwiftUI
import TamioAssistant
import TamioDesign

struct MacAIProvidersSheet: View {
    enum Selection: Hashable {
        case appleIntelligence
        case provider(String)
        case addNew
        case preferences
    }

    @Bindable var store: AIProviderStore
    @Bindable var assistant: ServerAssistant
    let close: () -> Void

    @State private var selection: Selection = .appleIntelligence
    @State private var kind: AIProviderKind = .anthropic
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

    private var editingProviderID: String? {
        if case let .provider(id) = selection { return id }
        return nil
    }

    private var draftConfig: AIProviderConfig {
        let existing = editingProviderID.flatMap { store.provider(id: $0) }
        return AIProviderConfig(
            id: editingProviderID ?? UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.displayName : name,
            kind: kind,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.defaultBaseURL : baseURL,
            appendV1Suffix: appendV1Suffix,
            model: model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.defaultModel : model,
            availableModels: discoveredModels.isEmpty ? kind.recommendedModels : discoveredModels,
            customUserAgent: existing?.customUserAgent,
            customIcon: existing?.customIcon
        )
    }

    var body: some View {
        SheetScaffold("AI Providers & Preferences") {
            HStack(spacing: 0) {
                leftRail
                    .frame(width: 244)

                Hairline(vertical: true)

                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: 780, height: 570)
            .onAppear {
                selectInitialItem()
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
            Button("Done", action: close)
                .buttonStyle(.rxPrimary)
        }
    }

    // MARK: - Left Master Rail

    private var leftRail: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        CapsLabel("On-Device")
                            .padding(.horizontal, 10)

                        railRow(
                            title: String(localized: "Apple Intelligence"),
                            subtitle: appleStatus == .available
                                ? String(localized: "Ready")
                                : String(localized: "Unavailable"),
                            source: .appleIntelligence,
                            isSelected: selection == .appleIntelligence,
                            isActive: store.activeSelection == .appleIntelligence
                                || store.activeSelection == .applePrivateCloudCompute
                        ) {
                            selection = .appleIntelligence
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            CapsLabel("Remote Providers")
                            Spacer()
                            Text("\(store.providers.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.rxInkTertiary)
                        }
                        .padding(.horizontal, 10)

                        if store.providers.isEmpty {
                            Text("No remote providers configured yet.")
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkTertiary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(store.providers) { provider in
                                let isActive = store.activeSelection == .custom(providerId: provider.id)
                                railRow(
                                    title: provider.name,
                                    subtitle: provider.model,
                                    source: .from(provider: provider),
                                    isSelected: selection == .provider(provider.id),
                                    isActive: isActive
                                ) {
                                    selection = .provider(provider.id)
                                    loadForEditing(provider)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
            }

            Hairline()

            VStack(spacing: 4) {
                Button {
                    selection = .addNew
                    resetForm(for: .anthropic)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.rxAccent)
                        Text("Add Provider")
                            .font(.rxBodyStrong)
                            .foregroundStyle(.rxInk)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        selection == .addNew ? Color.rxAccentFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    selection = .preferences
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(selection == .preferences ? .rxAccent : .rxInkSecondary)
                        Text("Assistant Preferences")
                            .font(.rxBody)
                            .foregroundStyle(selection == .preferences ? .rxAccent : .rxInk)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        selection == .preferences ? Color.rxAccentFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(8)
        }
        .background(Color.rxSurfaceSunken.opacity(0.45))
    }

    private func railRow(
        title: String,
        subtitle: String,
        source: MacAIProviderIconSource,
        isSelected: Bool,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                MacAIProviderBadgeView(source: source, size: .compact)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .rxInk : .rxInk.opacity(0.88))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isActive {
                    Circle()
                        .fill(Color.rxSuccess)
                        .frame(width: 7, height: 7)
                        .help(String(localized: "Active Provider"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                isSelected ? Color.rxAccentFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? Color.rxAccent.opacity(0.24) : Color.clear, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Right Detail Pane

    @ViewBuilder
    private var detailPane: some View {
        switch selection {
        case .appleIntelligence:
            appleIntelligenceDetail
        case let .provider(id):
            if let provider = store.provider(id: id) {
                remoteProviderEditor(existing: provider)
            } else {
                addNewProviderDetail
            }
        case .addNew:
            addNewProviderDetail
        case .preferences:
            preferencesDetail
        }
    }

    private var appleIntelligenceDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    MacAIProviderBadgeView(source: .appleIntelligence, size: .large)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Apple Intelligence")
                            .font(.rxSheetTitle)
                            .foregroundStyle(.rxInk)
                        Text("Private, zero-configuration local inference powered by Apple Foundation Models.")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                    }
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("Apple Intelligence (On-Device)")
                                    .font(.rxBodyStrong)
                                if store.activeSelection == .appleIntelligence {
                                    activeBadge
                                }
                            }
                            Text(appleStatus.localizedDescription)
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkSecondary)
                        }
                        Spacer()
                        Button(store.activeSelection == .appleIntelligence ? String(localized: "Active") : String(localized: "Use On-Device")) {
                            store.selectActive(.appleIntelligence)
                        }
                        .buttonStyle(store.activeSelection == .appleIntelligence ? .rx : .rxPrimary)
                        .disabled(appleStatus != .available || store.activeSelection == .appleIntelligence)
                    }

                    Divider()

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("Apple Intelligence (PCC)")
                                    .font(.rxBodyStrong)
                                if store.activeSelection == .applePrivateCloudCompute {
                                    activeBadge
                                }
                            }
                            Text(pccStatus.localizedDescription)
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkSecondary)
                        }
                        Spacer()
                        Toggle("", isOn: $store.privateCloudComputeEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                        Button(store.activeSelection == .applePrivateCloudCompute ? String(localized: "Active") : String(localized: "Use PCC")) {
                            store.selectActive(.applePrivateCloudCompute)
                        }
                        .buttonStyle(.rx)
                        .disabled(pccStatus != .available || !store.privateCloudComputeEnabled || store.activeSelection == .applePrivateCloudCompute)
                    }
                }
                .rxCard()
            }
            .padding(20)
        }
    }

    private var addNewProviderDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add Remote Provider")
                        .font(.rxSheetTitle)
                        .foregroundStyle(.rxInk)
                    Text("Choose a provider preset or configure any OpenAI-compatible or Anthropic Messages endpoint.")
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                }

                // 2-column brand preset grid
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8),
                    ],
                    spacing: 8
                ) {
                    ForEach(AIProviderKind.allCases) { item in
                        let selected = kind == item
                        Button {
                            selectNewKind(item)
                        } label: {
                            HStack(spacing: 9) {
                                MacAIProviderBadgeView(kind: item, size: .compact)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.displayName)
                                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? .rxAccent : .rxInk)
                                    Text(item.shortDescription)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.rxInkSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 2)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.rxAccent)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                selected ? Color.rxAccentFill : Color.rxSurfaceSunken.opacity(0.65),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? Color.rxAccent.opacity(0.38) : Color.rxHairline, lineWidth: selected ? 1 : 0.5)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                providerFormCard(existing: nil)
            }
            .padding(20)
        }
    }

    private func remoteProviderEditor(existing: AIProviderConfig) -> some View {
        let isActive = store.activeSelection == .custom(providerId: existing.id)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    MacAIProviderBadgeView(provider: existing, size: .large)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(existing.name)
                                .font(.rxSheetTitle)
                                .foregroundStyle(.rxInk)
                            if isActive {
                                activeBadge
                            }
                            Text(existing.kind.protocolBadgeText)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.rxInkSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        Text(existing.resolvedBaseURL)
                            .font(.caption.monospaced())
                            .foregroundStyle(.rxInkSecondary)
                    }

                    Spacer()

                    if !isActive {
                        Button("Set Active") {
                            store.selectActive(.custom(providerId: existing.id))
                        }
                        .buttonStyle(.rx)
                    }

                    Button(role: .destructive) {
                        store.deleteProvider(id: existing.id)
                        selectInitialItem()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.rx(.bordered, iconOnly: true))
                    .help(String(localized: "Delete Provider"))
                }

                providerFormCard(existing: existing)
            }
            .padding(20)
        }
    }

    private func providerFormCard(existing: AIProviderConfig?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                CapsLabel("Display Name")
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 5) {
                CapsLabel("Endpoint")
                TextField("Base URL", text: $baseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.rxCode)
                Toggle("Automatically append /v1 suffix", isOn: $appendV1Suffix)
                    .font(.rxHelp)
                    .foregroundStyle(.rxInkSecondary)
            }

            VStack(alignment: .leading, spacing: 5) {
                CapsLabel("Model")
                HStack(spacing: 8) {
                    TextField("Model", text: $model)
                        .textFieldStyle(.roundedBorder)
                        .font(.rxCode)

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
            }

            VStack(alignment: .leading, spacing: 5) {
                CapsLabel(kind.requiresAPIKey ? "API Key" : "API Key (Optional)")
                SecureField(
                    kind.requiresAPIKey ? String(localized: "API Key") : String(localized: "API Key (Optional)"),
                    text: $apiKey
                )
                .textFieldStyle(.roundedBorder)
            }

            if let result = testResult {
                HStack(spacing: 7) {
                    Image(systemName: result.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(result.succeeded ? Color.rxSuccess : Color.rxDanger)
                    Text(result.succeeded ? "\(result.message) (\(result.latencyMs) ms)" : result.message)
                        .font(.rxHelp)
                        .foregroundStyle(result.succeeded ? Color.rxSuccess : Color.rxDanger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    (result.succeeded ? Color.rxSuccess : Color.rxDanger).opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }

            if let fetchError {
                Text(fetchError)
                    .font(.rxHelp)
                    .foregroundStyle(.rxDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    runConnectionTest()
                } label: {
                    if isTesting {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("Test Connection", systemImage: "bolt.horizontal")
                    }
                }
                .buttonStyle(.rx)
                .disabled(isTesting)

                Spacer()

                Button(existing == nil ? String(localized: "Add Provider") : String(localized: "Save Changes")) {
                    saveProvider(existing: existing)
                }
                .buttonStyle(.rxPrimary)
            }
        }
        .rxCard()
    }

    private var preferencesDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Assistant Preferences")
                        .font(.rxSheetTitle)
                        .foregroundStyle(.rxInk)
                    Text("Control how Tamio displays agent reasoning, compacts long conversations, and shares memory across sessions.")
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                }

                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: $assistant.inlineActivityStepsEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show Activity Steps Inline")
                                .font(.rxBodyStrong)
                            Text("List reasoning steps and SSH tool calls directly inside each reply instead of folding them.")
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkSecondary)
                        }
                    }

                    Divider()

                    Toggle(isOn: $assistant.autoCompactContextEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Compact Long Context")
                                .font(.rxBodyStrong)
                            Text("Summarize older turns in place automatically as a conversation approaches the token budget.")
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkSecondary)
                        }
                    }

                    Divider()

                    Toggle(isOn: $assistant.crossSessionMemoryEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cross-Session Memory")
                                .font(.rxBodyStrong)
                            Text("Include concise summaries from recent server conversations as background context.")
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkSecondary)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Context Token Budget")
                            .font(.rxBodyStrong)
                        HStack(spacing: 6) {
                            ForEach(ServerAssistant.contextTokenBudgetPresets, id: \.self) { preset in
                                let selected = assistant.contextTokenBudget == preset
                                Button {
                                    assistant.contextTokenBudget = preset
                                } label: {
                                    Text(MacContextUsagePopover.formatCompactTokens(preset))
                                        .font(.system(size: 12, weight: selected ? .semibold : .medium).monospacedDigit())
                                        .foregroundStyle(selected ? .rxOnAccent : .rxInkSecondary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(
                                            selected ? Color.rxAccentSolid : Color.rxSurfaceSunken,
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .rxCard()
            }
            .padding(20)
        }
    }

    private var activeBadge: some View {
        Text("Active")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.rxAccent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.rxAccentFill, in: Capsule())
    }

    // MARK: - Form Actions

    private func selectInitialItem() {
        switch store.activeSelection {
        case let .custom(id):
            if let provider = store.provider(id: id) {
                selection = .provider(provider.id)
                loadForEditing(provider)
                return
            }
        case .appleIntelligence, .applePrivateCloudCompute:
            if store.isAppleIntelligenceReady || store.isPrivateCloudComputeReady {
                selection = .appleIntelligence
                return
            }
        }
        if let first = store.providers.first {
            selection = .provider(first.id)
            loadForEditing(first)
        } else {
            selection = .addNew
            resetForm(for: .anthropic)
        }
    }

    private func selectNewKind(_ next: AIProviderKind) {
        kind = next
        name = next.displayName
        baseURL = next.defaultBaseURL
        appendV1Suffix = next.defaultAppendV1Suffix
        model = next.defaultModel
        discoveredModels = next.recommendedModels
        testResult = nil
        fetchError = nil
        rebuildModelChoices()
    }

    private func resetForm(for defaultKind: AIProviderKind = .anthropic) {
        apiKey = ""
        selectNewKind(defaultKind)
    }

    private func rebuildModelChoices() {
        sortedModelChoices = Array(Set(discoveredModels + kind.recommendedModels)).sorted()
    }

    private func loadForEditing(_ provider: AIProviderConfig) {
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
            guard editingProviderID == targetID, apiKey.isEmpty else { return }
            apiKey = fetched ?? ""
        }
    }

    private func saveProvider(existing: AIProviderConfig?) {
        let cfg = draftConfig
        if existing != nil {
            try? store.updateProvider(cfg, apiKey: apiKey)
            selection = .provider(cfg.id)
        } else {
            try? store.addProvider(cfg, apiKey: apiKey, makeActive: true)
            selection = .provider(cfg.id)
            if let created = store.provider(id: cfg.id) {
                loadForEditing(created)
            }
        }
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
