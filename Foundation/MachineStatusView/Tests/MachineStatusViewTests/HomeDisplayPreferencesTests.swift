//
//  HomeDisplayPreferencesTests.swift
//  MachineStatusViewTests
//
//  Exercises Home ordering without changing the user's saved preferences.
//

@testable import MachineStatusView
import TamioModule
import XCTest

/// Home sorting and drag order must survive the dashboard merge.
final class HomeDisplayPreferencesTests: XCTestCase {
    /// Dragging from a preset sort switches to a persistent custom order.
    @MainActor func testDragFromNameSortPersistsCustomOrder() throws {
        let suiteName = "tamio.home-sort-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let alpha = RDMachine(name: "alpha")
        let beta = RDMachine(name: "beta")
        let zeta = RDMachine(name: "zeta")
        let machines = [zeta, beta, alpha]
        let store = HomeDisplayStore(defaults: defaults)
        store.sortOrder = .name

        let sorted = store.arrange(machines, sessionLookup: { _ in nil }, liveEnabled: true).visible
        XCTAssertEqual(sorted.map(\.name), ["alpha", "beta", "zeta"])

        store.move(sourceID: zeta.id, to: alpha.id, visibleMachines: sorted, allMachines: machines)
        XCTAssertEqual(store.sortOrder, .custom)
        XCTAssertEqual(store.arrange(machines, sessionLookup: { _ in nil }, liveEnabled: true).visible.map(\.name), ["zeta", "alpha", "beta"])

        let restored = HomeDisplayStore(defaults: defaults)
        XCTAssertEqual(restored.sortOrder, .custom)
        XCTAssertEqual(restored.arrange(machines, sessionLookup: { _ in nil }, liveEnabled: true).visible.map(\.name), ["zeta", "alpha", "beta"])
    }

    /// Reordering a filtered group keeps other servers in their original slots.
    @MainActor func testReorderingGroupPreservesOtherServers() throws {
        let suiteName = "tamio.home-group-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let alpha = RDMachine(name: "alpha")
        let beta = RDMachine(name: "beta")
        let gamma = RDMachine(name: "gamma")
        let delta = RDMachine(name: "delta")
        let allMachines = [alpha, beta, gamma, delta]
        let store = HomeDisplayStore(defaults: defaults)

        store.moveVisible(fromOffsets: IndexSet(integer: 1), toOffset: 0, visibleMachines: [alpha, gamma], allMachines: allMachines)

        XCTAssertEqual(store.arrange(allMachines, sessionLookup: { _ in nil }, liveEnabled: true).visible.map(\.name), ["gamma", "beta", "alpha", "delta"])
    }
}
