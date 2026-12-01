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
    enum Priority: Int { case routine, firstReading, requested }

    private struct Waiter {
        let id: UUID
        var priority: Priority
        let ready: CheckedContinuation<Bool, Never>
    }

    private let inactiveRoutineSpacing = 2
    private var fleetSize = 0
    var activeRefreshInterval: Int { max(15, (fleetSize + 1) / 2) }

    /// Give every host a turn at the inactive connection rate before it queues again.
    var minimumRefreshInterval: Int {
        applicationActive ? activeRefreshInterval : max(activeRefreshInterval, fleetSize * inactiveRoutineSpacing)
    }

    private var applicationActive = true
    private var nextRoutineStart = ContinuousClock.now
    private var pacingTask: Task<Void, Never>?
    private let limit: Int
    private var inUse = 0
    private var waiters: [Waiter] = []

    init(limit: Int) {
        self.limit = limit
    }

    /// Increase the interval for large fleets to spread recurring handshakes
    /// across time without delaying the first sample.
    func setFleetSize(_ count: Int) {
        fleetSize = count
    }

    func setApplicationActive(_ active: Bool) {
        guard applicationActive != active else { return }
        applicationActive = active
        pacingTask?.cancel()
        pacingTask = nil
        nextRoutineStart = .now
        admitWaiters()
    }

    /// A monitor can withdraw while waiting if it closes or becomes visible.
    func acquire(for id: UUID, priority: Priority) async -> Bool {
        await withCheckedContinuation { ready in
            enqueue(Waiter(id: id, priority: priority, ready: ready))
            admitWaiters()
        }
    }

    func release() {
        inUse -= 1
        admitWaiters()
    }

    func prioritize(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id && $0.priority != .requested }) else { return }
        var waiter = waiters.remove(at: index)
        waiter.priority = .requested
        enqueue(waiter)
        admitWaiters()
    }

    func withdraw(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).ready.resume(returning: false)
        admitWaiters()
    }

    private func enqueue(_ waiter: Waiter) {
        if let lowerPriority = waiters.firstIndex(where: { $0.priority.rawValue < waiter.priority.rawValue }) {
            waiters.insert(waiter, at: lowerPriority)
        } else {
            waiters.append(waiter)
        }
    }

    /// A fleet that finished its last round together would otherwise start up
    /// to six expensive key derivations together again. Pace recurring inactive
    /// reads without reserving a slot while waiting or delaying explicit reads.
    private func admitWaiters() {
        while inUse < limit, let first = waiters.first {
            if !applicationActive, first.priority == .routine {
                let now = ContinuousClock.now
                if now < nextRoutineStart {
                    if pacingTask == nil {
                        let deadline = nextRoutineStart
                        pacingTask = Task { [weak self] in
                            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                            self?.pacingTask = nil
                            self?.admitWaiters()
                        }
                    }
                    return
                }
                nextRoutineStart = now.advanced(by: .seconds(inactiveRoutineSpacing))
            }
            inUse += 1
            waiters.removeFirst().ready.resume(returning: true)
        }
    }
}
