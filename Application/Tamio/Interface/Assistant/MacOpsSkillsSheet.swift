//
//  MacOpsSkillsSheet.swift
//  Tamio
//
//  Hosts `AssistantUI`'s `AssistantMacSkillsSheet` inside Tamio's theme.
//

import SwiftUI
import TamioAssistant
import TamioAssistantUI

struct MacOpsSkillsSheet: View {
    @Bindable var store: ServerOpsSkillStore
    let assistant: ServerAssistant
    let onDone: () -> Void

    var body: some View {
        AssistantMacSkillsSheet(assistant: assistant)
            .tamioAssistantTheme()
            .onDisappear(perform: onDone)
    }
}
