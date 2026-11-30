//
//  MacOpsSkillsSheet.swift
//  Tamio (macOS)
//
//  Redesigned Ops Skills (SKILL.md) manager with category filter pills,
//  collapsible URL/File importer, pin-to-chat toggles, and one-click execution.
//

import AppKit
import SwiftUI
import TamioAssistant
import TamioDesign
import UniformTypeIdentifiers

struct MacOpsSkillsSheet: View {
    @Bindable var store: ServerOpsSkillStore
    let assistant: ServerAssistant
    let close: () -> Void

    @State private var search = ""
    @State private var selectedCategory: ServerOpsSkillCategory?
    @State private var showImporter = false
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
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.rxInkTertiary)
                            TextField("Search skills…", text: $search)
                                .textFieldStyle(.plain)
                                .font(.rxBody)
                            if !search.isEmpty {
                                Button { search = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.rxInkTertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.rxSurfaceSunken, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.rxHairline, lineWidth: 0.5)
                        )

                        Button {
                            withAnimation(.snappy(duration: 0.22)) {
                                showImporter.toggle()
                            }
                        } label: {
                            Label("Import SKILL.md", systemImage: showImporter ? "chevron.up" : "square.and.arrow.down")
                        }
                        .buttonStyle(.rx)
                    }

                    if showImporter {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                TextField("GitHub or raw SKILL.md URL…", text: $importURL)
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
                                    .font(.rxHelp)
                                    .foregroundStyle(.rxInkSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(10)
                        .background(Color.rxSurfaceSunken.opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.rxHairline, lineWidth: 0.5)
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    // Horizontal category filter pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            categoryChip(
                                title: String(localized: "All (\(store.skills.count))"),
                                icon: "square.grid.2x2",
                                selected: selectedCategory == nil
                            ) {
                                selectedCategory = nil
                            }

                            ForEach(ServerOpsSkillCategory.allCases) { cat in
                                let count = store.skills.filter { $0.category == cat }.count
                                if count > 0 {
                                    categoryChip(
                                        title: "\(cat.displayName) (\(count))",
                                        icon: cat.systemImage,
                                        selected: selectedCategory == cat
                                    ) {
                                        selectedCategory = cat
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Hairline()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(filteredSkills) { skill in
                            skillCard(skill)
                        }
                    }
                    .padding(16)
                }
            }
            .frame(width: 680, height: 560)
        } footer: {
            Text("\(store.enabledSkills.count) enabled · \(assistant.pinnedSkillIDs.count) pinned to chat")
                .font(.rxHelp)
                .foregroundStyle(.rxInkSecondary)
            Spacer()
            Button("Done", action: close)
                .buttonStyle(.rxPrimary)
        }
    }

    private func categoryChip(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { action() }
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(selected ? Color.rxAccent : .rxInkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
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

    private func skillCard(_ skill: ServerOpsSkill) -> some View {
        let isPinned = assistant.pinnedSkillIDs.contains(skill.id)
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: skill.category.systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(skill.isEnabled ? Color.rxAccent : .rxInkTertiary)
                .frame(width: 32, height: 32)
                .background(
                    (skill.isEnabled ? Color.rxAccent : Color.primary).opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(skill.name)
                        .font(.rxBodyStrong)
                        .foregroundStyle(skill.isEnabled ? .rxInk : .rxInkSecondary)

                    if !skill.isBuiltIn {
                        Text("Custom")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.purple.opacity(0.14), in: Capsule())
                            .foregroundStyle(.purple)
                    }

                    if isPinned {
                        Text("Pinned")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }

                Text(skill.description)
                    .font(.rxHelp)
                    .foregroundStyle(.rxInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Toggle("", isOn: Binding(
                    get: { skill.isEnabled },
                    set: { _ in store.toggleEnabled(id: skill.id) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

                Button {
                    assistant.togglePinnedSkill(skill.id)
                } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .foregroundStyle(isPinned ? .orange : .rxInkSecondary)
                }
                .buttonStyle(.rx(.bordered, size: .small, iconOnly: true))
                .help(isPinned ? String(localized: "Unpin from chat") : String(localized: "Pin to current chat"))

                Button("Run") {
                    assistant.activeSession.send(skill.effectiveRunPrompt)
                    close()
                }
                .buttonStyle(.rx(size: .small))

                if !skill.isBuiltIn {
                    Button(role: .destructive) {
                        store.deleteSkill(id: skill.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.rx(.bordered, size: .small, iconOnly: true))
                    .help(String(localized: "Delete Skill"))
                }
            }
        }
        .padding(12)
        .background(RXCardBackground(radius: 13))
        .opacity(skill.isEnabled ? 1 : 0.72)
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
