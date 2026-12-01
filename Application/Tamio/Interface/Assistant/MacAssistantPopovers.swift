//
//  MacAssistantPopovers.swift
//  Tamio
//
//  Wraps `AssistantUI`'s model switcher and context budget popovers while
//  preserving Tamio's server-scope filter popover (`MacHostScopePopover`).
//

import MachineStatusView
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioDesign
import TamioModule

struct MacProviderModelPopover: View {
    let providerStore: AIProviderStore
    @Bindable var assistant: ServerAssistant
    let appleReady: Bool
    let pccReady: Bool
    let effectiveSelection: AIActiveSelection
    let onManageProviders: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        AssistantMacProviderModelPopover(
            assistant: assistant,
            conversationID: assistant.activeConversationID,
            onOpenProvidersSheet: onManageProviders
        )
        .tamioAssistantTheme()
        .onDisappear(perform: onDismiss)
    }
}

struct MacContextUsagePopover: View {
    @Bindable var assistant: ServerAssistant
    let activeConversationID: UUID
    let session: ConversationSession
    let usage: ServerAssistant.ContextUsageSnapshot
    let onDismiss: () -> Void

    static func formatCompactTokens(_ tokens: Int) -> String {
        AssistantMacContextUsagePopover.formatCompactTokens(tokens)
    }

    var body: some View {
        AssistantMacContextUsagePopover(
            assistant: assistant,
            conversationID: activeConversationID
        )
        .tamioAssistantTheme()
        .onDisappear(perform: onDismiss)
    }
}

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
