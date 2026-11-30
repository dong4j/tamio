//
//  MacAIProvidersSheet.swift
//  Tamio
//
//  Hosts `AssistantUI`'s `AssistantMacProvidersSheet` inside Tamio's theme.
//

import SwiftUI
import TamioAssistant
import TamioAssistantUI

struct MacAIProvidersSheet: View {
    let store: AIProviderStore
    @Bindable var assistant: ServerAssistant
    let onDone: () -> Void

    var body: some View {
        AssistantMacProvidersSheet(assistant: assistant)
            .tamioAssistantTheme()
            .onDisappear(perform: onDone)
    }
}
