//
//  AIProviderSettingsView.swift
//  TamioMobile
//
//  Hosts `AssistantUI`'s iOS AI Providers and Ops Skills screens inside TamioMobile.
//

import SwiftUI
import TamioAssistant
import TamioAssistantUI

struct AIProviderSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var store: AIProviderStore
    var showsDoneButton: Bool = false

    var body: some View {
        AssistantIOSProvidersView(assistant: ServerAssistant.shared)
            .tamioAssistantTheme()
            .toolbar {
                if showsDoneButton {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(String(localized: "Done")) {
                            dismiss()
                        }
                    }
                }
            }
    }
}

struct ServerOpsSkillsView: View {
    @Bindable var store: ServerOpsSkillStore
    let assistant: ServerAssistant
    var showsDoneButton: Bool = false
    var onRunSkill: ((ServerOpsSkill) -> Void)?

    var body: some View {
        AssistantIOSSkillsView(
            assistant: assistant,
            showsDoneButton: showsDoneButton,
            onRunSkill: onRunSkill
        )
        .tamioAssistantTheme()
    }
}
