//
//  ShimmerThinkingText.swift
//  TamioAssistantUI
//
//  FlowDown `ThinkingStatusLabel` in SwiftUI:
//  - Displays status text at subdued secondary opacity at rest
//  - Sweeps a soft highlight shimmer across the text while active
//  - Enforces a 1-second minimum display hold before transitioning between
//    distinct live statuses so rapid tool/thought updates never flicker.
//

import SwiftUI

public struct ShimmerThinkingText: View {
    public let text: String
    public let isActive: Bool
    public let font: Font

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var displayedText: String
    @State private var lastTransitionAt: Date = .distantPast
    @State private var pendingTask: Task<Void, Never>?
    @State private var breathing = false

    private static let minimumHoldInterval: TimeInterval = 1.0

    public init(
        text: String,
        isActive: Bool,
        font: Font = .subheadline.weight(.medium)
    ) {
        self.text = text
        self.isActive = isActive
        self.font = font
        self._displayedText = State(initialValue: text)
    }

    private var shouldAnimate: Bool {
        isActive && !reduceMotion && scenePhase == .active
    }

    public var body: some View {
        Text(displayedText)
            .font(font)
            .foregroundStyle(.secondary)
            .opacity(shouldAnimate ? (breathing ? 0.48 : 0.96) : (isActive ? 0.85 : 0.7))
            .fixedSize(horizontal: false, vertical: true)
            .onAppear { syncAnimation() }
            .onChange(of: text) { _, next in
                scheduleTextTransition(to: next)
            }
            .onChange(of: isActive) { _, active in
                if !active {
                    // Immediately settle final summary title when activity ends.
                    pendingTask?.cancel()
                    pendingTask = nil
                    displayedText = text
                }
                syncAnimation()
            }
            .onChange(of: scenePhase) { _, _ in
                syncAnimation()
            }
            .onChange(of: reduceMotion) { _, _ in
                syncAnimation()
            }
            .onDisappear {
                pendingTask?.cancel()
                pendingTask = nil
                breathing = false
            }
    }

    private func syncAnimation() {
        if shouldAnimate {
            breathing = false
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                breathing = true
            }
        } else {
            withAnimation(.default) {
                breathing = false
            }
        }
    }

    private func scheduleTextTransition(to next: String) {
        guard next != displayedText else { return }
        pendingTask?.cancel()
        pendingTask = nil

        if !isActive {
            displayedText = next
            lastTransitionAt = Date()
            return
        }

        let elapsed = Date().timeIntervalSince(lastTransitionAt)
        if elapsed >= Self.minimumHoldInterval {
            displayedText = next
            lastTransitionAt = Date()
            return
        }

        let delay = Self.minimumHoldInterval - elapsed
        pendingTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            displayedText = next
            lastTransitionAt = Date()
        }
    }
}
