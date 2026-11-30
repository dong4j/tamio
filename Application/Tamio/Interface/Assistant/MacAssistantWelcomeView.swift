//
//  MacAssistantWelcomeView.swift
//  Tamio (macOS)
//
//  Fleet-aware welcome screen and provider onboarding hero for the macOS
//  AI Assistant, integrating live server status, quick prompt cards, and
//  one-click Ops Skills.
//

import MachineStatusView
import SwiftUI
import TamioAssistant
import TamioDesign
import TamioModule

struct MacAssistantSetupView: View {
    let onManageProviders: () -> Void

    private let featuredBrands: [AIProviderKind] = [
        .anthropic, .openAI, .gemini, .deepSeek, .openRouter, .ollama,
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 48)

                VStack(spacing: 16) {
                    HStack(spacing: 10) {
                        MacAIProviderBadgeView(source: .appleIntelligence, size: .regular)
                        ForEach(featuredBrands) { brand in
                            MacAIProviderBadgeView(kind: brand, size: .regular)
                        }
                    }
                    .rxPop()

                    VStack(spacing: 6) {
                        Text("Configure an AI Provider")
                            .font(.rxPageTitle)
                            .foregroundStyle(.rxInk)

                        Text("Connect Anthropic Claude, OpenAI, Gemini, DeepSeek, Ollama, or enable Apple Intelligence to inspect live fleet metrics and run approval-gated SSH tools.")
                            .font(.rxBody)
                            .foregroundStyle(.rxInkSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 480)
                    }

                    Button {
                        onManageProviders()
                    } label: {
                        Label("Configure AI Provider…", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.rxPrimary)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 32)
                .rxCard(padding: 0)
                .frame(maxWidth: 560)

                Spacer(minLength: 40)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct MacAssistantWelcomeView: View {
    @EnvironmentObject private var store: TamioStore
    @ObservedObject private var live = LiveStatusCenter.shared
    @Bindable var assistant: ServerAssistant
    @Bindable var providerStore: AIProviderStore
    @Bindable var skillStore: ServerOpsSkillStore
    let scopedCountLabel: String
    let onSelectPrompt: (String) -> Void
    let onTapScope: () -> Void
    let onTapModel: () -> Void
    let onTapSkills: () -> Void

    private var effectiveSelection: AIActiveSelection {
        assistant.effectiveSelection(for: assistant.activeConversationID)
    }

    private var iconSource: MacAIProviderIconSource {
        MacAIProviderIconSource.from(selection: effectiveSelection, store: providerStore)
    }

    private var scopedMachines: [RDMachine] {
        assistant.resolvedScopedMachines(for: assistant.activeConversationID)
    }

    private var onlineScopedCount: Int {
        scopedMachines.filter { live.session(for: $0.id)?.phase == .connected }.count
    }

    private var quickSkills: [ServerOpsSkill] {
        let pinnedIDs = assistant.pinnedSkillIDs
        let enabled = skillStore.enabledSkills
        let pinned = enabled.filter { pinnedIDs.contains($0.id) }
        let others = enabled.filter { !pinnedIDs.contains($0.id) }
        return Array((pinned + others).prefix(6))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Spacer(minLength: 26)

                // Hero identity & live fleet context strip
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color.rxAccent.opacity(0.22), Color.rxAccent.opacity(0.0)],
                                    center: .center,
                                    startRadius: 8,
                                    endRadius: 42
                                )
                            )
                            .frame(width: 80, height: 80)

                        MacAIProviderBadgeView(source: iconSource, size: .large)
                    }
                    .rxPop()

                    VStack(spacing: 5) {
                        Text("How can I help with your fleet?")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.rxInk)
                            .rxRise(0)

                        Text("Inspect live telemetry, troubleshoot services, and execute approval-gated SSH operations across servers.")
                            .font(.rxBody)
                            .foregroundStyle(.rxInkSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 500)
                            .rxRise(1)
                    }

                    // Live fleet & model context pills
                    HStack(spacing: 8) {
                        if !store.machineGroup.machines.isEmpty {
                            Button(action: onTapScope) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(onlineScopedCount > 0 ? Color.rxSuccess : Color.rxInkTertiary)
                                        .frame(width: 6.5, height: 6.5)
                                    Text(scopedCountLabel)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.rxInk)
                                    if onlineScopedCount > 0 {
                                        Text("· \(onlineScopedCount) online")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.rxInkSecondary)
                                    }
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(.rxInkTertiary)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5.5)
                                .background(RXCardBackground(radius: 999))
                            }
                            .buttonStyle(.plain)
                        }

                        Button(action: onTapModel) {
                            HStack(spacing: 6) {
                                MacAIProviderInlineIcon(source: iconSource, length: 13)
                                let model = assistant.activeModelLabel()
                                Text(model.isEmpty ? assistant.activeProviderLabel : model)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.rxInkSecondary)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.rxInkTertiary)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(RXCardBackground(radius: 999))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 2)
                    .rxRise(2)
                }

                // 2x2 starter prompt cards
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                    ],
                    spacing: 12
                ) {
                    MacQuickPromptCard(
                        title: "Fleet Health Check",
                        subtitle: "CPU, memory, disk & load anomalies across servers",
                        icon: "heart.text.square",
                        tint: .rxSuccess
                    ) {
                        onSelectPrompt("Run a fleet health check across my servers: summarize CPU, memory, disk usage, load average, and flag any anomalies.")
                    }
                    .rxRise(2)

                    MacQuickPromptCard(
                        title: "Disk & Log Audit",
                        subtitle: "Largest directories, journalctl & Docker space",
                        icon: "internaldrive",
                        tint: .orange
                    ) {
                        onSelectPrompt("Check disk usage across my servers and find the largest directories, systemd journal size, and reclaimable Docker space.")
                    }
                    .rxRise(3)

                    MacQuickPromptCard(
                        title: "Docker Fleet Audit",
                        subtitle: "Exited, restarting & unhealthy containers",
                        icon: "shippingbox",
                        tint: .rxSeries2
                    ) {
                        onSelectPrompt("Check Docker containers across my servers and highlight any exited, restarting, or unhealthy containers.")
                    }
                    .rxRise(4)

                    MacQuickPromptCard(
                        title: "Security & SSH Baseline",
                        subtitle: "Listening ports, SSH policy & failed logins",
                        icon: "lock.shield",
                        tint: .rxAccent
                    ) {
                        onSelectPrompt("Audit open listening ports, SSH authentication policy, and recent failed login attempts across my servers.")
                    }
                    .rxRise(5)
                }
                .frame(maxWidth: 740)

                // Quick Ops Skills strip
                if !quickSkills.isEmpty {
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            CapsLabel("Ops Skills")
                            Spacer()
                            Button {
                                onTapSkills()
                            } label: {
                                HStack(spacing: 3) {
                                    Text("Browse all (\(skillStore.enabledSkills.count))")
                                        .font(.system(size: 11, weight: .medium))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                }
                                .foregroundStyle(.rxInkSecondary)
                            }
                            .buttonStyle(.plain)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickSkills) { skill in
                                    let isPinned = assistant.pinnedSkillIDs.contains(skill.id)
                                    MacQuickSkillChip(skill: skill, isPinned: isPinned) {
                                        onSelectPrompt(skill.effectiveRunPrompt)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .frame(maxWidth: 740)
                    .rxRise(6)
                }

                Spacer(minLength: 16)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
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
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(tint.opacity(0.22), lineWidth: 0.5)
                    )

                VStack(alignment: .leading, spacing: 4) {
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
                    .foregroundStyle(tint)
                    .opacity(isHovered ? 1 : 0)
                    .offset(x: isHovered ? 0 : -4, y: isHovered ? 0 : 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RXCardBackground(radius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isHovered ? tint.opacity(0.42) : Color.clear, lineWidth: 1)
            )
            .offset(y: isHovered ? -1.5 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                isHovered = hovering
            }
        }
    }
}

private struct MacQuickSkillChip: View {
    let skill: ServerOpsSkill
    let isPinned: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isPinned ? "pin.fill" : skill.opsCategory.systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isPinned ? .orange : .rxAccent)
                Text(skill.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.rxInk)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(RXCardBackground(radius: 999))
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHovered ? Color.rxAccent.opacity(0.4) : Color.clear,
                        lineWidth: 0.8
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(skill.description)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
    }
}
