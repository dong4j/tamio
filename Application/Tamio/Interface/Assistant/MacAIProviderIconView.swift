//
//  MacAIProviderIconView.swift
//  Tamio (macOS)
//
//  Vector brand badges and inline icons for all supported AI providers
//  (OpenAI, Claude, Anthropic, Gemini, DeepSeek, OpenRouter, Magpie, xAI,
//  Ollama, and Apple Intelligence) using Assets.xcassets/AIProviders.
//

import AppKit
import SwiftUI
import TamioAssistant

// MARK: - Brand Asset Metadata

extension AIProviderKind {
    var macAssetImageName: String {
        switch self {
        case .openAI, .openAICompatible: "ai-provider-openai"
        case .anthropic: "ai-provider-claude"
        case .anthropicCompatible: "ai-provider-anthropic"
        case .gemini: "ai-provider-gemini"
        case .deepSeek: "ai-provider-deepseek"
        case .openRouter: "ai-provider-openrouter"
        case .magpie: "ai-provider-magpie"
        case .xAI: "ai-provider-xai"
        case .ollama: "ai-provider-ollama"
        }
    }

    var macIsTemplateAsset: Bool {
        switch self {
        case .anthropic, .gemini, .deepSeek:
            false
        case .openAI, .openRouter, .magpie, .xAI, .ollama, .openAICompatible, .anthropicCompatible:
            true
        }
    }

    var macBrandColor: Color {
        switch self {
        case .openAI: Color(red: 0.06, green: 0.64, blue: 0.50)
        case .anthropic: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .gemini: Color(red: 0.26, green: 0.52, blue: 0.96)
        case .deepSeek: Color(red: 0.30, green: 0.42, blue: 1.00)
        case .openRouter: Color(red: 0.39, green: 0.40, blue: 0.95)
        case .magpie: Color(red: 0.14, green: 0.46, blue: 0.82)
        case .xAI: .primary
        case .ollama: .primary
        case .openAICompatible: .teal
        case .anthropicCompatible: .orange
        }
    }

    var macBadgeForegroundColor: Color {
        switch self {
        case .openAI: Color(red: 0.06, green: 0.64, blue: 0.50)
        case .openRouter: Color(red: 0.39, green: 0.40, blue: 0.95)
        case .magpie: Color(red: 0.14, green: 0.46, blue: 0.82)
        case .openAICompatible: .teal
        case .anthropicCompatible: .orange
        case .xAI, .ollama, .anthropic, .gemini, .deepSeek: .primary
        }
    }

    var macIsCustomCompatible: Bool {
        self == .openAICompatible || self == .anthropicCompatible
    }
}

// MARK: - Icon Source

enum MacAIProviderIconSource: Equatable {
    case appleIntelligence
    case kind(AIProviderKind)
    case custom(AIProviderCustomIcon)

    static func from(provider: AIProviderConfig) -> MacAIProviderIconSource {
        if let customIcon = provider.customIcon {
            return .custom(customIcon)
        }
        return .kind(provider.kind)
    }

    @MainActor
    static func from(selection: AIActiveSelection, store: AIProviderStore) -> MacAIProviderIconSource {
        switch selection {
        case .appleIntelligence, .applePrivateCloudCompute:
            return .appleIntelligence
        case let .custom(id):
            if let provider = store.providers.first(where: { $0.id == id }) {
                return .from(provider: provider)
            }
            return .appleIntelligence
        }
    }

    fileprivate static let appleIntelligenceSymbol: String = {
        if NSImage(systemSymbolName: "apple.intelligence", accessibilityDescription: nil) != nil {
            return "apple.intelligence"
        }
        return "sparkles"
    }()

    fileprivate static func resolveTint(_ name: String) -> Color {
        switch name {
        case "teal": .teal
        case "blue": .blue
        case "indigo": .indigo
        case "purple": .purple
        case "pink": .pink
        case "orange": .orange
        case "green": .green
        case "red": .red
        case "primary": .primary
        default: .accentColor
        }
    }
}

// MARK: - Squircle Brand Badge

struct MacAIProviderBadgeView: View {
    enum Size {
        case compact // 24pt
        case regular // 32pt
        case large   // 44pt

        var containerLength: CGFloat {
            switch self {
            case .compact: 24
            case .regular: 32
            case .large: 44
            }
        }

        var iconLength: CGFloat {
            switch self {
            case .compact: 13.5
            case .regular: 17.5
            case .large: 23
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .compact: 7
            case .regular: 9
            case .large: 13
            }
        }
    }

    let source: MacAIProviderIconSource
    var size: Size = .regular
    var isDimmed: Bool = false

    init(kind: AIProviderKind, size: Size = .regular, isDimmed: Bool = false) {
        self.source = .kind(kind)
        self.size = size
        self.isDimmed = isDimmed
    }

    init(provider: AIProviderConfig, size: Size = .regular, isDimmed: Bool = false) {
        self.source = .from(provider: provider)
        self.size = size
        self.isDimmed = isDimmed
    }

    init(source: MacAIProviderIconSource, size: Size = .regular, isDimmed: Bool = false) {
        self.source = source
        self.size = size
        self.isDimmed = isDimmed
    }

    private var appleGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.35, green: 0.56, blue: 1.0),
                Color(red: 0.72, green: 0.40, blue: 0.96),
                Color(red: 0.98, green: 0.42, blue: 0.52),
                Color(red: 1.0, green: 0.62, blue: 0.25),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                .fill(backgroundFill)
                .overlay(
                    RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.75)
                )

            iconGlyph
                .frame(width: size.iconLength, height: size.iconLength)
                .frame(width: size.containerLength, height: size.containerLength)

            if case let .kind(kind) = source, kind.macIsCustomCompatible, size != .compact {
                Image(systemName: "link.circle.fill")
                    .font(.system(size: size == .large ? 12 : 10, weight: .semibold))
                    .foregroundStyle(.white, kind.macBrandColor)
                    .offset(x: 2.5, y: 2.5)
            }
        }
        .frame(width: size.containerLength, height: size.containerLength)
        .opacity(isDimmed ? 0.45 : 1.0)
    }

    private var backgroundFill: AnyShapeStyle {
        switch source {
        case .appleIntelligence:
            AnyShapeStyle(
                LinearGradient(
                    colors: [Color.blue.opacity(0.14), Color.purple.opacity(0.14), Color.pink.opacity(0.12)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        case let .kind(kind):
            if kind == .xAI || kind == .ollama {
                AnyShapeStyle(Color.primary.opacity(0.07))
            } else {
                AnyShapeStyle(kind.macBrandColor.opacity(0.12))
            }
        case let .custom(custom):
            if custom.tintName == "primary" {
                AnyShapeStyle(Color.primary.opacity(0.07))
            } else {
                AnyShapeStyle(customTint(custom).opacity(0.13))
            }
        }
    }

    private var borderColor: Color {
        switch source {
        case .appleIntelligence:
            Color.purple.opacity(0.24)
        case let .kind(kind):
            (kind == .xAI || kind == .ollama) ? Color.primary.opacity(0.14) : kind.macBrandColor.opacity(0.24)
        case let .custom(custom):
            custom.tintName == "primary" ? Color.primary.opacity(0.14) : customTint(custom).opacity(0.24)
        }
    }

    private func customTint(_ custom: AIProviderCustomIcon) -> Color {
        if custom.kind == .brandAsset,
           let brand = AIProviderKind(rawValue: custom.value),
           !brand.macIsTemplateAsset
        {
            return brand.macBrandColor
        }
        return MacAIProviderIconSource.resolveTint(custom.tintName)
    }

    @ViewBuilder
    private var iconGlyph: some View {
        switch source {
        case .appleIntelligence:
            Image(systemName: MacAIProviderIconSource.appleIntelligenceSymbol)
                .resizable()
                .scaledToFit()
                .foregroundStyle(appleGradient)
        case let .kind(kind):
            if kind.macIsTemplateAsset {
                Image(kind.macAssetImageName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(kind.macBadgeForegroundColor)
            } else {
                Image(kind.macAssetImageName)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            }
        case let .custom(custom):
            switch custom.kind {
            case .brandAsset:
                let brand = AIProviderKind(rawValue: custom.value) ?? .openAI
                if brand.macIsTemplateAsset {
                    Image(brand.macAssetImageName)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(MacAIProviderIconSource.resolveTint(custom.tintName))
                } else {
                    Image(brand.macAssetImageName)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                }
            case .symbol:
                Image(systemName: custom.value)
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.semibold)
                    .foregroundStyle(MacAIProviderIconSource.resolveTint(custom.tintName))
            }
        }
    }
}

// MARK: - Inline Icon (Toolbar & Compact Pills)

struct MacAIProviderInlineIcon: View {
    let source: MacAIProviderIconSource
    var length: CGFloat = 15

    init(kind: AIProviderKind, length: CGFloat = 15) {
        self.source = .kind(kind)
        self.length = length
    }

    init(provider: AIProviderConfig, length: CGFloat = 15) {
        self.source = .from(provider: provider)
        self.length = length
    }

    init(source: MacAIProviderIconSource, length: CGFloat = 15) {
        self.source = source
        self.length = length
    }

    var body: some View {
        switch source {
        case .appleIntelligence:
            Image(systemName: MacAIProviderIconSource.appleIntelligenceSymbol)
                .resizable()
                .scaledToFit()
                .frame(width: length, height: length)
                .foregroundStyle(
                    LinearGradient(
                        colors: [.blue, .purple, .pink, .orange],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        case let .kind(kind):
            if kind.macIsTemplateAsset {
                Image(kind.macAssetImageName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: length, height: length)
                    .foregroundStyle(kind.macBadgeForegroundColor)
            } else {
                Image(kind.macAssetImageName)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: length, height: length)
            }
        case let .custom(custom):
            switch custom.kind {
            case .brandAsset:
                let brand = AIProviderKind(rawValue: custom.value) ?? .openAI
                if brand.macIsTemplateAsset {
                    Image(brand.macAssetImageName)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: length, height: length)
                        .foregroundStyle(MacAIProviderIconSource.resolveTint(custom.tintName))
                } else {
                    Image(brand.macAssetImageName)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                        .frame(width: length, height: length)
                }
            case .symbol:
                Image(systemName: custom.value)
                    .resizable()
                    .scaledToFit()
                    .frame(width: length, height: length)
                    .foregroundStyle(MacAIProviderIconSource.resolveTint(custom.tintName))
            }
        }
    }
}
