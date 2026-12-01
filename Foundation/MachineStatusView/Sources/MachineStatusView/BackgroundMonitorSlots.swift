//
//  BackgroundMonitorSlots.swift
//  MachineStatusView
//
//  Shares a small number of SSH connections among background monitors.
//

import Foundation

/// A slot covers a full round, including disconnect, so queued hosts do not
/// own a shell or an event-loop thread. An explicit metrics request moves
/// ahead of routine refreshes without increasing the connection limit.
@MainActor
final class BackgroundMonitorSlots {
    private struct Waiter {
        let id: UUID
        var urgent: Bool
        let ready: CheckedContinuation<Bool, Never>
    }

    private(set) var minimumRefreshInterval = 15
    private let limit: Int
    private var inUse = 0
    private var waiters: [Waiter] = []

    init(limit: Int) {
        self.limit = limit
    }

    /// Increase the interval for large fleets to spread recurring handshakes
    /// across time without delaying the first sample.
    func setFleetSize(_ count: Int) {
        minimumRefreshInterval = max(15, (count + 1) / 2)
    }

    /// A monitor can withdraw while waiting if it closes or becomes visible.
    func acquire(for id: UUID, urgent: Bool) async -> Bool {
        if inUse < limit {
            inUse += 1
            return true
        }
        return await withCheckedContinuation { ready in
            enqueue(Waiter(id: id, urgent: urgent, ready: ready))
        }
    }

    func release() {
        if waiters.isEmpty {
            inUse -= 1
        } else {
            waiters.removeFirst().ready.resume(returning: true)
        }
    }

    func prioritize(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id && !$0.urgent }) else { return }
        var waiter = waiters.remove(at: index)
        waiter.urgent = true
        enqueue(waiter)
    }

    func withdraw(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).ready.resume(returning: false)
    }

    private func enqueue(_ waiter: Waiter) {
        if waiter.urgent, let firstRoutine = waiters.firstIndex(where: { !$0.urgent }) {
            waiters.insert(waiter, at: firstRoutine)
        } else {
            waiters.append(waiter)
        }
    }
}
