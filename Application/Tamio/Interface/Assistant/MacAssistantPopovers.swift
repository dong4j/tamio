//
//  MacAssistantPopovers.swift
//  Tamio (macOS)
//
//  Brand-rich popovers for Provider/Model switching, Context Window & Memory
//  controls, Target Server Scope selection, and Model Preset filtering.
//

import MachineStatusView
import SwiftUI
import TamioAssistant
import TamioDesign
import TamioModule

// MARK: - Searchable Provider & Model Popover

struct MacProviderModelPopover: View {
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
        if case let .custom(id) = effectiveSelection { return id }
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
                CapsLabel("Providers")
                    .padding(.horizontal, 6)

                if appleReady {
                    providerRow(
                        title: String(localized: "Apple Intelligence (On-Device)"),
                        subtitle: String(localized: "Private on-device model"),
                        source: .appleIntelligence,
                        selected: effectiveSelection == .appleIntelligence
                    ) {
                        assistant.setActiveConversationProvider(.appleIntelligence)
                        onDismiss()
                    }
                }
                if pccReady {
                    providerRow(
                        title: String(localized: "Apple Intelligence (PCC)"),
                        subtitle: String(localized: "Private Cloud Compute"),
                        source: .appleIntelligence,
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
                                source: .from(provider: provider),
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
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(isInspecting ? Color.rxAccent : .rxInkSecondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(
                                            isInspecting ? Color.rxAccentFill : Color.primary.opacity(0.06),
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
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        CapsLabel("\(provider.name) Models")
                        Spacer()
                        Text("\(filteredModels.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.rxInkTertiary)
                    }
                    .padding(.horizontal, 4)

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.rxInkTertiary)
                        TextField("Search models…", text: $modelSearch)
                            .textFieldStyle(.plain)
                            .font(.caption)
                        if !modelSearch.isEmpty {
                            Button { modelSearch = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.rxInkTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.rxSurfaceSunken, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.rxHairline, lineWidth: 0.5)
                    )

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
                                    HStack(spacing: 7) {
                                        Image(systemName: isCurrent ? "checkmark" : "cpu")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(isCurrent ? Color.rxAccent : .rxInkTertiary)
                                            .frame(width: 14)
                                        Text(m)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(isCurrent ? Color.rxAccent : .rxInk)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 4)
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 5)
                                    .background(
                                        isCurrent ? Color.rxAccentFill : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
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

            Button(action: onManageProviders) {
                HStack(spacing: 7) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.rxInkSecondary)
                    Text("Manage AI Providers…")
                        .font(.rxBody)
                        .foregroundStyle(.rxInk)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.rxInkTertiary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 344)
    }

    private func providerRow(
        title: String,
        subtitle: String?,
        source: MacAIProviderIconSource,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                MacAIProviderBadgeView(source: source, size: .compact)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.rxAccent : .rxInk)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.rxInkSecondary)
                    }
                }

                Spacer(minLength: 4)

                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.rxAccent)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                selected ? Color.rxAccentFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Context Window & Memory Popover

struct MacContextUsagePopover: View {
    @Bindable var assistant: ServerAssistant
    let activeConversationID: UUID
    let session: ConversationSession
    let usage: ServerAssistant.ContextUsageSnapshot
    let onDismiss: () -> Void

    private var ratio: Double {
        usage.budget > 0 ? min(1.0, max(0.0, Double(usage.usedTokens) / Double(usage.budget))) : 0
    }

    private var tint: Color {
        if ratio >= 0.90 { return .rxDanger }
        if ratio >= 0.75 { return .rxWarning }
        return .rxAccent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.10), lineWidth: 3.5)
                    Circle()
                        .trim(from: 0, to: max(0.02, ratio))
                        .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((ratio * 100).rounded()))%")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.rxInk)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Context Window")
                            .font(.rxBodyStrong)
                        if usage.isCompacted {
                            Text("Compacted")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.rxAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.rxAccentFill, in: Capsule())
                        }
                    }
                    Text("Estimated \(Self.formatCompactTokens(usage.usedTokens)) tokens of \(Self.formatCompactTokens(usage.budget)) budget")
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                CapsLabel("Token Budget")
                HStack(spacing: 4) {
                    ForEach(ServerAssistant.contextTokenBudgetPresets, id: \.self) { preset in
                        let selected = assistant.contextTokenBudget == preset
                        Button {
                            assistant.contextTokenBudget = preset
                        } label: {
                            Text(Self.formatCompactTokens(preset))
                                .font(.system(size: 11, weight: selected ? .semibold : .medium).monospacedDigit())
                                .foregroundStyle(selected ? .rxOnAccent : .rxInkSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    selected ? Color.rxAccentSolid : Color.rxSurfaceSunken,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Auto-Compact Long Context", isOn: $assistant.autoCompactContextEnabled)
                    .font(.rxBody)
                Toggle("Cross-Session Memory", isOn: $assistant.crossSessionMemoryEnabled)
                    .font(.rxBody)
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    onDismiss()
                    session.compactContextNow()
                } label: {
                    Label("Compact In-Place", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.rx(size: .small))
                .disabled(session.isStreaming || session.isCompactingContext || session.messages.count < 10)

                Spacer()

                Button {
                    onDismiss()
                    assistant.compressConversation(activeConversationID)
                } label: {
                    Text("New Compressed Chat")
                }
                .buttonStyle(.rx(size: .small))
                .disabled(session.isStreaming || session.messages.isEmpty)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    static func formatCompactTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            let m = Double(count) / 1_000_000
            return m == floor(m) ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        if count >= 1_000 {
            return "\(Int((Double(count) / 1_000).rounded()))K"
        }
        return "\(count)"
    }
}

// MARK: - Host Scope Multi-Select Popover (All / Groups / Individual Servers)

struct MacHostScopePopover: View {
    let machines: [RDMachine]
    @Binding var scope: AssistantTargetScope
    @ObservedObject private var live = LiveStatusCenter.shared
    @State private var search = ""

    private var selectedIDs: Set<RDMachine.ID> {
        if case let .hosts(ids) = scope { return ids }
        return []
    }

    private var groups: [String] {
        Array(Set(machines.map(\.group).filter { !$0.isEmpty })).sorted()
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Target Servers")
                    .font(.rxBodyStrong)
                Spacer()
                if scope.isFiltered {
                    Button("Reset to All") { scope = .all }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }

            // Quick scope chips: All + Groups
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    scopeQuickChip(
                        title: String(localized: "All (\(machines.count))"),
                        icon: "server.rack",
                        selected: scope == .all
                    ) {
                        scope = .all
                    }

                    ForEach(groups, id: \.self) { group in
                        let count = machines.filter { $0.group == group }.count
                        scopeQuickChip(
                            title: "\(group) (\(count))",
                            icon: "folder",
                            selected: scope == .group(group)
                        ) {
                            scope = .group(group)
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.rxInkTertiary)
                TextField("Filter servers…", text: $search)
                    .textFieldStyle(.plain)
                    .font(.caption)
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.rxInkTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.rxSurfaceSunken, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 0.5)
            )

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(filtered) { machine in
                        let checked = selectedIDs.contains(machine.id)
                        let online = live.session(for: machine.id)?.phase == .connected
                        Button {
                            var next = selectedIDs
                            if checked { next.remove(machine.id) } else { next.insert(machine.id) }
                            scope = next.isEmpty ? .all : .hosts(next)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(checked ? Color.rxAccent : .rxInkTertiary)

                                if let flag = machine.countryFlag, !flag.isEmpty {
                                    Text(flag)
                                        .font(.system(size: 12))
                                }

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(machine.name)
                                        .font(.system(size: 12.5, weight: checked ? .semibold : .regular))
                                        .foregroundStyle(.rxInk)
                                    Text(machine.remoteAddress)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.rxInkSecondary)
                                }

                                Spacer()

                                Circle()
                                    .fill(online ? Color.rxSuccess : Color.rxInkTertiary.opacity(0.4))
                                    .frame(width: 6, height: 6)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(
                                checked ? Color.rxAccentFill : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(12)
        .frame(width: 310)
    }

    private func scopeQuickChip(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(selected ? Color.rxAccent : .rxInkSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                selected ? Color.rxAccentFill : Color.primary.opacity(0.05),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(selected ? Color.rxAccent.opacity(0.32) : Color.clear, lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Model Presets Popover

struct MacModelPresetsPopover: View {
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
                                    .foregroundStyle(isCurrent ? Color.rxAccent : .rxInkSecondary)
                                    .frame(width: 14)
                                Text(m)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(isCurrent ? Color.rxAccent : .rxInk)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                if recommended.contains(m) {
                                    Text("Recommended")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.rxAccent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.rxAccentFill, in: Capsule())
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(
                                isCurrent ? Color.rxAccentFill : Color.clear,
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
