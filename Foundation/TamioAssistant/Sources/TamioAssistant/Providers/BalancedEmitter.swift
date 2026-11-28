//
//  BalancedEmitter.swift
//  TamioAssistant
//
//  FlowDown-inspired streaming text pacer that smooths bursty SSE chunks into
//  a steady cadence so MarkdownView's fade-in reveal feels fluid rather than jumpy.
//

import Foundation

public actor BalancedEmitter {
    private var buffer = ""
    private var isRunning = false
    private var continuation: CheckedContinuation<Void, Never>?
    private var emittedCharCount = 0

    private let onEmit: @Sendable (String) -> Void
    private let duration: Double
    private let baseFrequency: Int
    private let adaptiveToLength: Bool
    private var batchSize = 1

    public init(
        duration: Double = 0.35,
        frequency: Int = 30,
        adaptiveToLength: Bool = false,
        onEmit: @escaping @Sendable (String) -> Void
    ) {
        self.duration = max(0.08, duration)
        self.baseFrequency = max(1, frequency)
        self.adaptiveToLength = adaptiveToLength
        self.onEmit = onEmit
    }

    /// FlowDown-inspired adaptive cadence: slows Markdown re-layout frequency as
    /// the document grows so long replies stay fluid without stalling the main actor.
    private var effectiveFrequency: Int {
        guard adaptiveToLength else { return baseFrequency }
        switch emittedCharCount {
        case ..<1_000: return min(baseFrequency, 24)
        case 1_000 ..< 2_000: return min(baseFrequency, 15)
        case 2_000 ..< 5_000: return min(baseFrequency, 9)
        default: return min(baseFrequency, 4)
        }
    }

    public func add(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        buffer += chunk
        let freq = effectiveFrequency
        batchSize = max(1, Int(ceil(Double(buffer.count) / Double(max(1, Int(Double(freq) * duration))))))
        dispatchLoopIfRequired()
    }

    public func flushAndWait() async {
        if buffer.isEmpty, !isRunning { return }
        await withCheckedContinuation { cont in
            clean()
            dispatchLoopIfRequired()
            if buffer.isEmpty, !isRunning {
                cont.resume()
            } else {
                continuation = cont
            }
        }
    }

    public func cancel() {
        buffer = ""
        clean()
    }

    private func dispatchLoopIfRequired() {
        guard !isRunning else { return }
        isRunning = true
        Task {
            while !buffer.isEmpty {
                let freq = effectiveFrequency
                let stepDelayMs = max(16, Int(1000.0 / Double(max(1, freq))))
                let targetSteps = max(1, Int(ceil(duration * Double(freq))))
                let dynamicBatch = max(batchSize, Int(ceil(Double(buffer.count) / Double(targetSteps))))
                let len = min(dynamicBatch, buffer.count)
                let emitText = String(buffer.prefix(len))
                buffer.removeFirst(emitText.count)
                emittedCharCount += emitText.count
                onEmit(emitText)
                if buffer.isEmpty { break }
                try? await Task.sleep(for: .milliseconds(stepDelayMs))
            }
            isRunning = false
            clean()
        }
    }

    private func clean() {
        continuation?.resume()
        continuation = nil
    }
}
