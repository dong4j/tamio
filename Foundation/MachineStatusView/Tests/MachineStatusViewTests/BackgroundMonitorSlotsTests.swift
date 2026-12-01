//
//  BackgroundMonitorSlotsTests.swift
//  MachineStatusViewTests
//
//  Exercises the shared admission queue without opening SSH connections.
//

@testable import MachineStatusView
import XCTest

/// Background pacing must leave capacity available for the first reading a user asks for.
final class BackgroundMonitorSlotsTests: XCTestCase {
    @MainActor func testFleetCadenceFollowsAppFocus() {
        let slots = BackgroundMonitorSlots(limit: 6)
        slots.setFleetSize(60)
        XCTAssertEqual(slots.minimumRefreshInterval, 30)
        slots.setApplicationActive(false)
        XCTAssertEqual(slots.minimumRefreshInterval, 120)
        XCTAssertEqual(slots.activeRefreshInterval, 30)
        slots.setFleetSize(3)
        XCTAssertEqual(slots.minimumRefreshInterval, 15)
        slots.setFleetSize(61)
        XCTAssertEqual(slots.minimumRefreshInterval, 122)
        slots.setApplicationActive(true)
        XCTAssertEqual(slots.minimumRefreshInterval, 31)
    }

    @MainActor func testPacedWaiterCanBePromotedAndWithdrawn() async {
        let slots = BackgroundMonitorSlots(limit: 1)
        slots.setApplicationActive(false)
        let first = await slots.acquire(for: UUID(), priority: .routine)
        XCTAssertTrue(first)
        slots.release()

        let requested = UUID()
        // Withdrawal immediately after promotion detects a stranded waiter
        // without a sub-second timing assertion on a busy test machine.
        Task { @MainActor in
            slots.prioritize(requested)
            slots.withdraw(requested)
        }
        let promoted = await slots.acquire(for: requested, priority: .routine)
        XCTAssertTrue(promoted)
        let cancelled = UUID()
        Task { @MainActor in slots.withdraw(cancelled) }
        let withdrawn = await slots.acquire(for: cancelled, priority: .requested)
        XCTAssertFalse(withdrawn, "Even an explicit request must wait while the only slot is occupied")
        slots.release()
    }

    @MainActor func testReturningToTheAppReleasesAPacedWaiter() async {
        let slots = BackgroundMonitorSlots(limit: 1)
        slots.setApplicationActive(false)
        _ = await slots.acquire(for: UUID(), priority: .routine)
        slots.release()
        let pending = UUID()
        Task { @MainActor in
            slots.setApplicationActive(true)
            slots.withdraw(pending)
        }
        let resumed = await slots.acquire(for: pending, priority: .routine)
        XCTAssertTrue(resumed)
        slots.release()
    }

    @MainActor func testRecurringReadsAreSpacedButNewHostCanStartDuringTheGap() async {
        let slots = BackgroundMonitorSlots(limit: 2)
        slots.setFleetSize(60)
        slots.setApplicationActive(false)
        let start = ContinuousClock.now
        _ = await slots.acquire(for: UUID(), priority: .routine)
        let newHost = UUID()
        Task { @MainActor in slots.withdraw(newHost) }
        let initial = await slots.acquire(for: newHost, priority: .firstReading)
        XCTAssertTrue(initial)
        guard initial else {
            slots.release()
            return
        }
        slots.release()
        let next = await slots.acquire(for: UUID(), priority: .routine)
        XCTAssertTrue(next)
        XCTAssertGreaterThanOrEqual(start.duration(to: .now), .seconds(2))
        slots.release()
        slots.release()
    }
}
