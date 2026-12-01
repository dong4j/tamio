//
//  HomeOverviewDashboard.swift
//  Tamio (macOS)
//
//  Native Apple-styled Fleet Overview Dashboard optionally shown above the
//  Home server cards:
//  - 4 crisp KPI summary tiles (Online Nodes, Fleet CPU, Fleet Memory, Regions)
//  - Native Apple MapKit 3D Globe / Flat Map switcher with geodesic arcs & region focus
//  - Aggregated Live Network Swift Charts view with hover inspection & click-to-pin
//

import Charts
import Combine
import MachineStatus
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule

// MARK: - Fleet Overview Telemetry Aggregator

@MainActor
final class HomeFleetOverviewModel: ObservableObject {
    struct Snapshot: Identifiable, Equatable {
        struct NodeTraffic: Identifiable, Equatable {
            let id: String
            let name: String
            let upload: Double
            let download: Double
            var total: Double { upload + download }
        }

        let id: Int
        let timestamp: Date
        let onlineCount: Int
        let totalCount: Int
        let totalCores: Int
        let avgCPU: Double
        let memoryUsedBytes: Double
        let memoryTotalBytes: Double
        let uploadBytesPerSec: Double
        let downloadBytesPerSec: Double
        let topNodes: [NodeTraffic]

        var memoryPercent: Double {
            guard memoryTotalBytes > 0 else { return 0 }
            return min(100, max(0, memoryUsedBytes / memoryTotalBytes * 100))
        }
    }

    enum TimeWindow: Int, CaseIterable, Identifiable {
        case seconds60 = 60
        case seconds180 = 180
        case seconds300 = 300

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .seconds60: String(localized: "Last 60s")
            case .seconds180: String(localized: "Last 3 min")
            case .seconds300: String(localized: "Last 5 min")
            }
        }
    }

    @Published private(set) var snapshots: [Snapshot] = []
    @Published private(set) var lastHeartbeatAt: Date?
    @Published private(set) var regions: [FleetRegionSummary] = []

    private var boundMachines: [RDMachine] = []
    private var boundSessions: [RDMachine.ID: MonitorSession] = [:]
    private var nextID = 1
    private var lastSampledAt: Date = .distantPast
    private static let sampleInterval = 5.0
    private static let maxStoredSnapshots = 61

    func bind(machines: [RDMachine], sessions: [MonitorSession]) {
        boundMachines = machines
        boundSessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.machine.id, $0) })
    }

    /// The visible dashboard samples the cached fleet once per tick, even when
    /// several servers update together. Returning to it reuses the same history.
    func sampleWhileVisible() async {
        while !Task.isCancelled {
            if snapshots.isEmpty {
                seedFromSessionHistories()
            }
            let remaining = Self.sampleInterval - Date().timeIntervalSince(lastSampledAt)
            if remaining > 0 {
                try? await Task.sleep(for: .seconds(remaining))
                continue
            }
            sampleNow()
        }
    }

    func snapshots(in window: TimeWindow) -> [Snapshot] {
        guard let latest = snapshots.last?.timestamp else { return [] }
        let cutoff = latest.addingTimeInterval(-Double(window.rawValue))
        let filtered = snapshots.filter { $0.timestamp >= cutoff }
        return filtered.isEmpty ? Array(snapshots.suffix(2)) : filtered
    }

    private func seedFromSessionHistories() {
        let connected = boundSessions.values.filter { $0.phase == .connected && !$0.history.cpu.isEmpty }
        guard !connected.isEmpty else { return }
        let maxCount = connected.map { $0.history.cpu.count }.max() ?? 0
        guard maxCount >= 2 else { return }

        let now = Date()
        let interval = Double(max(3, TamioStore.shared.monitorInterval))
        let count = min(maxCount, 24)
        let totalCores = connected.reduce(0) { $0 + $1.status.cores }
        let memTotal = connected.reduce(0.0) { $0 + Double($1.status.memory.memTotal) * 1024.0 }
        var seeded: [Snapshot] = []
        seeded.reserveCapacity(count)

        for offset in 0 ..< count {
            let fromEnd = count - 1 - offset
            var cpuSum = 0.0
            var cpuCount = 0
            var memPctSum = 0.0
            var memCount = 0
            var upSum = 0.0
            var downSum = 0.0

            for session in connected {
                let h = session.history
                let idx = h.cpu.count - 1 - fromEnd
                guard idx >= 0 else { continue }
                cpuSum += h.cpu[idx]
                cpuCount += 1
                if idx < h.memory.count {
                    memPctSum += h.memory[idx]
                    memCount += 1
                }
                if idx < h.transmit.count { upSum += h.transmit[idx] }
                if idx < h.receive.count { downSum += h.receive[idx] }
            }

            let avgMemPct = memCount > 0 ? memPctSum / Double(memCount) : 0
            let ts = now.addingTimeInterval(-Double(fromEnd) * interval)

            seeded.append(Snapshot(
                id: allocateID(),
                timestamp: ts,
                onlineCount: connected.count,
                totalCount: boundMachines.count,
                totalCores: totalCores,
                avgCPU: cpuCount > 0 ? cpuSum / Double(cpuCount) : 0,
                memoryUsedBytes: memTotal * (avgMemPct / 100.0),
                memoryTotalBytes: memTotal,
                uploadBytesPerSec: upSum,
                downloadBytesPerSec: downSum,
                topNodes: []
            ))
        }
        snapshots = seeded
        lastHeartbeatAt = connected.compactMap(\.lastUpdate).max()
    }

    private func sampleNow() {
        let now = Date()
        lastSampledAt = now

        var online = 0
        var totalCores = 0
        var cpuSum = 0.0
        var memUsed = 0.0
        var memTotal = 0.0
        var upSum = 0.0
        var downSum = 0.0
        var latestUpdate: Date?
        var contributors: [Snapshot.NodeTraffic] = []

        for machine in boundMachines {
            guard let session = boundSessions[machine.id],
                  session.phase == .connected,
                  session.status.hasData
            else { continue }

            online += 1
            let status = session.status
            totalCores += status.cores
            cpuSum += Double(status.processor.summary.sumUsed)
            memUsed += status.memoryUsedKB * 1024.0
            memTotal += Double(status.memory.memTotal) * 1024.0

            let up = Double(status.physicalTransmitPerSecond)
            let down = Double(status.physicalReceivePerSecond)
            upSum += up
            downSum += down

            contributors.append(Snapshot.NodeTraffic(
                id: machine.id.uuidString,
                name: machine.name,
                upload: up,
                download: down
            ))

            if let updated = session.lastUpdate {
                if latestUpdate == nil || updated > latestUpdate! {
                    latestUpdate = updated
                }
            }
        }

        let top = contributors.sorted { $0.total > $1.total }.prefix(4)
        let snap = Snapshot(
            id: allocateID(),
            timestamp: now,
            onlineCount: online,
            totalCount: boundMachines.count,
            totalCores: totalCores,
            avgCPU: online > 0 ? cpuSum / Double(online) : 0,
            memoryUsedBytes: memUsed,
            memoryTotalBytes: memTotal,
            uploadBytesPerSec: upSum,
            downloadBytesPerSec: downSum,
            topNodes: Array(top)
        )

        snapshots.append(snap)
        if snapshots.count > Self.maxStoredSnapshots {
            snapshots.removeFirst(snapshots.count - Self.maxStoredSnapshots)
        }
        if let latestUpdate, lastHeartbeatAt != latestUpdate {
            lastHeartbeatAt = latestUpdate
        }
        recomputeRegions()
    }

    private func recomputeRegions() {
        var counts: [String: (online: Int, total: Int, coords: [(lat: Double, lon: Double)])] = [:]
        for machine in boundMachines {
            guard let code = FleetRegionCatalog.detectRegionCode(for: machine) else { continue }
            var entry = counts[code] ?? (0, 0, [])
            entry.total += 1
            if let session = boundSessions[machine.id], session.phase == .connected, session.status.hasData {
                entry.online += 1
            }
            if let loc = GeoCatalog.location(for: machine) {
                entry.coords.append((loc.latitude, loc.longitude))
            }
            counts[code] = entry
        }

        let nextRegions = counts.compactMap { code, value -> FleetRegionSummary? in
            let coords: (lat: Double, lon: Double)
            if let centroid = EarthGeoMath.centroid(of: value.coords) {
                coords = centroid
            } else if let country = GeoCatalog.coordinates(forCountry: code) {
                coords = (country.latitude, country.longitude)
            } else {
                return nil
            }
            return FleetRegionSummary(
                code: code,
                displayName: FleetRegionCatalog.localizedName(for: code),
                flag: FleetRegionCatalog.flag(for: code),
                latitude: coords.lat,
                longitude: coords.lon,
                onlineCount: value.online,
                totalCount: value.total
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalCount != rhs.totalCount { return lhs.totalCount > rhs.totalCount }
            if lhs.onlineCount != rhs.onlineCount { return lhs.onlineCount > rhs.onlineCount }
            return lhs.code < rhs.code
        }
        if nextRegions != regions {
            regions = nextRegions
        }
    }

    private func allocateID() -> Int {
        defer { nextID += 1 }
        return nextID
    }
}

// MARK: - Native Apple Fleet Overview Dashboard

struct HomeOverviewDashboard: View {
    static let enabledKey = "sb.moe.tamio.homeOverviewDashboardEnabled"

    let machines: [RDMachine]
    let fleetSize: Int
    let sessions: [MonitorSession]
    let onHide: () -> Void

    @StateObject private var model = HomeFleetOverviewModel()
    @Environment(\.scenePhase) private var scenePhase

    @State private var inViewport = true
    @State private var containerWidth: CGFloat = 1000

    private var latest: HomeFleetOverviewModel.Snapshot? { model.snapshots.last }
    private var isVisible: Bool { inViewport && scenePhase == .active }
    private var isLargeFleet: Bool { fleetSize > 20 }

    var body: some View {
        if #available(macOS 15.0, *) {
            dashboard.onScrollVisibilityChange(threshold: 0.05) { inViewport = $0 }
        } else {
            dashboard
        }
    }

    private var dashboard: some View {
        let wideKPI = containerWidth >= 820
        let wideRow2 = containerWidth >= 840
        return VStack(alignment: .leading, spacing: 12) {
            // Row 1: 4 Clean Native KPI Cards (single branch avoids ViewThatFits double-building)
            if wideKPI {
                HStack(spacing: 12) {
                    onlineNodesCard
                    avgCPUCard
                    memoryUsageCard
                    regionsCard
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    onlineNodesCard
                    avgCPUCard
                    memoryUsageCard
                    regionsCard
                }
            }

            // Row 2: Isolated child cards so chart hover / globe selection never invalidate the KPI row
            if wideRow2 {
                HStack(alignment: .top, spacing: 12) {
                    MacNodeDistributionCard(regions: model.regions, isVisible: isVisible, isLargeFleet: isLargeFleet)
                        .frame(maxWidth: .infinity)
                    MacLiveNetworkCard(model: model)
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 12) {
                    MacNodeDistributionCard(regions: model.regions, isVisible: isVisible, isLargeFleet: isLargeFleet)
                    MacLiveNetworkCard(model: model)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 10, abs(width - containerWidth) > 2 {
                containerWidth = width
            }
        }
        .onChange(of: machines, initial: true) { _, _ in
            model.bind(machines: machines, sessions: sessions)
        }
        .onChange(of: Set(sessions.map(\.id))) { _, _ in
            model.bind(machines: machines, sessions: sessions)
        }
        .task(id: isVisible) {
            if isVisible { await model.sampleWhileVisible() }
        }
    }

    // MARK: - KPI 1: Online Nodes

    private var onlineNodesCard: some View {
        let online = latest?.onlineCount ?? 0
        let total = max(machines.count, latest?.totalCount ?? 0)
        let allOnline = total > 0 && online == total
        let statusTint: Color = allOnline ? .rxSuccess : (online > 0 ? .rxWarning : .rxDanger)
        let ratio = total > 0 ? Double(online) / Double(total) : 0

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                CapsLabel("Online Nodes")
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    RXLivePulseDot(color: statusTint, size: 6, isActive: false)
                    Text(allOnline
                        ? String(localized: "All Online")
                        : (online > 0 ? String(localized: "\(total - online) Offline") : String(localized: "Offline")))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(statusTint)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(statusTint.opacity(0.12), in: Capsule())
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(online)")
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.rxInk)
                    .contentTransition(.numericText())
                Text("/ \(total)")
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .foregroundStyle(.rxInkTertiary)
            }
            .padding(.top, 6)

            Spacer(minLength: 8)

            MacHeartbeatCaption(lastHeartbeatAt: model.lastHeartbeatAt, sampledAt: latest?.timestamp)
                .padding(.bottom, 6)

            UsageBar(fraction: ratio, color: statusTint, height: 5)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .rxCard()
        .rxRise(0)
    }

    // MARK: - KPI 2: Fleet CPU

    private var avgCPUCard: some View {
        let cpu = latest?.avgCPU ?? 0
        let cores = latest?.totalCores ?? 0
        let series = model.snapshots.suffix(24).map(\.avgCPU)
        let tint = rxUsageColor(cpu, base: .rxAccent)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                CapsLabel("Average CPU")
                Spacer(minLength: 4)
                if cores > 0 {
                    Text(String(localized: "\(cores) cores"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.rxInkTertiary)
                }
            }

            MetricView(RXFormat.oneDecimal(cpu), unit: "%", size: .xl)
                .padding(.top, 4)

            Spacer(minLength: 6)

            Sparkline(
                series,
                maxValue: 100,
                color: tint,
                smooth: true,
                showsLiveDot: true,
                showsBaseline: true
            )
            .frame(height: 24)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .rxCard()
        .rxRise(1)
    }

    // MARK: - KPI 3: Fleet Memory

    private var memoryUsageCard: some View {
        let memPct = latest?.memoryPercent ?? 0
        let usedStr = ShortBytes.string(latest?.memoryUsedBytes ?? 0)
        let totalStr = ShortBytes.string(latest?.memoryTotalBytes ?? 0)
        let series = model.snapshots.suffix(24).map(\.memoryPercent)
        let tint = rxUsageColor(memPct, base: .rxSeries2)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                CapsLabel("Memory Usage")
                Spacer(minLength: 4)
                if (latest?.memoryTotalBytes ?? 0) > 0 {
                    Text("\(usedStr) / \(totalStr)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.rxInkTertiary)
                }
            }

            MetricView(RXFormat.oneDecimal(memPct), unit: "%", size: .xl)
                .padding(.top, 4)

            Spacer(minLength: 6)

            Sparkline(
                series,
                maxValue: 100,
                color: tint,
                smooth: true,
                showsLiveDot: true,
                showsBaseline: true
            )
            .frame(height: 24)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .rxCard()
        .rxRise(2)
    }

    // MARK: - KPI 4: Regions

    private var regionsCard: some View {
        let regionCount = model.regions.count
        let onlineRegions = model.regions.filter(\.hasOnline).count

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                CapsLabel("Regions")
                Spacer(minLength: 4)
                Text(String(localized: "\(onlineRegions) active"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.rxInkTertiary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(regionCount)")
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.rxInk)
                    .contentTransition(.numericText())
                Text(regionCount == 1 ? String(localized: "region") : String(localized: "regions"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.rxInkSecondary)
            }
            .padding(.top, 6)

            Spacer(minLength: 8)

            if !model.regions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.regions) { region in
                            HStack(spacing: 3) {
                                Text(region.flag)
                                    .font(.caption)
                                Text(region.code)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(region.hasOnline ? .rxInk : .rxInkTertiary)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.rxSurfaceSunken, in: Capsule())
                        }
                    }
                }
            } else {
                Text(String(localized: "No region labels"))
                    .font(.caption2)
                    .foregroundStyle(.rxInkTertiary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .rxCard()
        .rxRise(3)
    }

}

// MARK: - Isolated Node Distribution Card

private struct MacNodeDistributionCard: View {
    let regions: [FleetRegionSummary]
    let isVisible: Bool
    let isLargeFleet: Bool

    @AppStorage(HomeGlobeStyle.storageKey) private var globeStyleRaw: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedRegionCode: String?
    @State private var globeResetToken = 0

    private var globeStyle: HomeGlobeStyle {
        globeStyleRaw.flatMap(HomeGlobeStyle.init(rawValue:)) ?? (isLargeFleet ? .map : .globe)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: globeStyle == .globe ? "globe.asia.australia.fill" : "map.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.rxSeries2)
                        .frame(width: 20, height: 20)
                        .background(Color.rxSeries2.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    CapsLabel("Node Distribution")
                }

                Spacer(minLength: 6)

                if selectedRegionCode != nil {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                            selectedRegionCode = nil
                            globeResetToken += 1
                        }
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.rxInkSecondary)
                            .frame(width: 24, height: 22)
                            .background(Color.rxSurfaceSunken, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Reset Globe View"))
                }

                RXSegmented(
                    selection: Binding(
                        get: { globeStyle },
                        set: { globeStyleRaw = $0.rawValue }
                    ),
                    options: [
                        .init(.globe, "3D Globe"),
                        .init(.map, "Map"),
                    ],
                    caps: false
                )
            }

            HomeGlobeMapView(
                regions: regions,
                style: globeStyle,
                selectedRegionCode: selectedRegionCode,
                resetToken: globeResetToken,
                isVisible: isVisible,
                usesOnDemandGlobe: isLargeFleet
            ) { code in
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                    selectedRegionCode = (selectedRegionCode == code) ? nil : code
                }
            }
            .equatable()
            .frame(height: 242)

            // Compact clickable region pills under the map
            if !regions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(regions) { region in
                            let selected = region.code == selectedRegionCode
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                                    selectedRegionCode = selected ? nil : region.code
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(region.hasOnline ? Color.rxSeries2 : Color.secondary.opacity(0.45))
                                        .frame(width: 6, height: 6)
                                    Text(region.flag)
                                        .font(.caption2)
                                    Text(region.displayName)
                                        .font(.caption.weight(selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? .rxInk : .rxInkSecondary)
                                    Text("\(region.onlineCount)/\(region.totalCount)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.rxInkTertiary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    selected
                                        ? Color.rxSeries2.opacity(colorScheme == .dark ? 0.18 : 0.12)
                                        : Color.rxSurfaceSunken.opacity(0.7),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        selected ? Color.rxSeries2.opacity(0.55) : Color.rxHairline,
                                        lineWidth: selected ? 1.0 : 0.5
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                Text(String(localized: "Prefix server names with a country code like JP, SG, HK, or US to plot them on the globe."))
                    .font(.caption2)
                    .foregroundStyle(.rxInkTertiary)
            }
        }
        .frame(minHeight: 332, alignment: .topLeading)
        .rxCard()
        .rxRise(4)
    }
}

// MARK: - Isolated Live Network Card

private struct MacLiveNetworkCard: View {
    @ObservedObject var model: HomeFleetOverviewModel

    @State private var timeWindow: HomeFleetOverviewModel.TimeWindow = .seconds60
    @State private var hoveredNetworkDate: Date?
    @State private var pinnedNetworkSnapshotID: Int?

    var body: some View {
        let series = model.snapshots(in: timeWindow)
        let activeSnap: HomeFleetOverviewModel.Snapshot? = {
            if let pinnedID = pinnedNetworkSnapshotID, let hit = series.first(where: { $0.id == pinnedID }) {
                return hit
            }
            if let date = hoveredNetworkDate {
                return series.min(by: { abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date)) })
            }
            return series.last ?? model.snapshots.last
        }()

        let upRate = activeSnap?.uploadBytesPerSec ?? 0
        let downRate = activeSnap?.downloadBytesPerSec ?? 0
        let peakRate = series.map { max($0.uploadBytesPerSec, $0.downloadBytesPerSec) }.max() ?? 0
        let yMax = max(1024.0, peakRate * 1.2)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "network")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.rxAccent)
                        .frame(width: 20, height: 20)
                        .background(Color.rxAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    CapsLabel("Live Network")
                }

                Spacer(minLength: 6)

                if pinnedNetworkSnapshotID != nil {
                    Button {
                        withAnimation(.snappy(duration: 0.18)) { pinnedNetworkSnapshotID = nil }
                    } label: {
                        Label(String(localized: "Unpin"), systemImage: "pin.slash")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Menu {
                    ForEach(HomeFleetOverviewModel.TimeWindow.allCases) { window in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { timeWindow = window }
                        } label: {
                            Label(window.title, systemImage: timeWindow == window ? "checkmark" : "clock")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(timeWindow.title)
                            .font(.caption2.weight(.medium))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundStyle(.rxInkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.rxSurfaceSunken, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.rxHairline, lineWidth: 0.5)
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            HStack(spacing: 22) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.rxSeries2).frame(width: 6, height: 6)
                        Text(String(localized: "Upload"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.rxInkSecondary)
                    }
                    Text("\(ShortBytes.string(upRate))/s")
                        .font(.system(size: 19, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.rxInk)
                        .contentTransition(.numericText())
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.rxAccent).frame(width: 6, height: 6)
                        Text(String(localized: "Download"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.rxInkSecondary)
                    }
                    Text("\(ShortBytes.string(downRate))/s")
                        .font(.system(size: 19, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.rxInk)
                        .contentTransition(.numericText())
                }

                Spacer(minLength: 4)

                Text(String(localized: "Peak \(ShortBytes.string(peakRate))/s"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.rxInkTertiary)
            }

            if series.count < 2 {
                VStack(spacing: 8) {
                    RXLivePulseDot(color: .rxSeries2, size: 7, isActive: false)
                    Text(String(localized: "Collecting aggregated fleet network samples…"))
                        .font(.caption)
                        .foregroundStyle(.rxInkSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 184)
            } else {
                Chart {
                    ForEach(series) { point in
                        AreaMark(
                            x: .value("Time", point.timestamp),
                            yStart: .value("Base", 0),
                            yEnd: .value("Upload", point.uploadBytesPerSec),
                            series: .value("Series", "upload")
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.rxSeries2.opacity(0.20), Color.rxSeries2.opacity(0.01)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Upload", point.uploadBytesPerSec),
                            series: .value("Series", "upload")
                        )
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(Color.rxSeries2)

                        AreaMark(
                            x: .value("Time", point.timestamp),
                            yStart: .value("Base", 0),
                            yEnd: .value("Download", point.downloadBytesPerSec),
                            series: .value("Series", "download")
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.rxAccent.opacity(0.18), Color.rxAccent.opacity(0.01)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Download", point.downloadBytesPerSec),
                            series: .value("Series", "download")
                        )
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(Color.rxAccent)
                    }

                    if let target = activeSnap, (hoveredNetworkDate != nil || pinnedNetworkSnapshotID != nil) {
                        RuleMark(x: .value("Selected", target.timestamp))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .foregroundStyle(Color.secondary.opacity(0.55))
                    }
                }
                .chartYScale(domain: 0 ... yMax)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, yMax * 0.5, yMax]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                            .foregroundStyle(Color.rxHairline.opacity(0.5))
                        AxisValueLabel {
                            if let rate = value.as(Double.self) {
                                Text("\(ShortBytes.string(rate))/s")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.rxInkTertiary)
                            }
                        }
                    }
                }
                .chartXAxis(.hidden)
                .chartLegend(.hidden)
                .chartXSelection(value: $hoveredNetworkDate)
                .frame(height: 184)
                .contentShape(Rectangle())
                .onTapGesture {
                    if let snap = activeSnap {
                        withAnimation(.snappy(duration: 0.18)) {
                            pinnedNetworkSnapshotID = (pinnedNetworkSnapshotID == snap.id) ? nil : snap.id
                        }
                    }
                }
            }

            if let snap = activeSnap, (hoveredNetworkDate != nil || pinnedNetworkSnapshotID != nil), !snap.topNodes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text(snap.timestamp.formatted(date: .omitted, time: .standard))
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                        ForEach(snap.topNodes.prefix(3)) { node in
                            Text("\(node.name) ↑\(ShortBytes.string(node.upload)) ↓\(ShortBytes.string(node.download))")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.rxInkSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Color.rxSurfaceSunken, in: Capsule())
                        }
                    }
                }
            } else {
                HStack {
                    if let first = series.first?.timestamp {
                        Text(first.formatted(date: .omitted, time: .standard))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.rxInkTertiary)
                    }
                    Spacer()
                    Text(String(localized: "Hover to inspect · Click chart to pin"))
                        .font(.system(size: 10))
                        .foregroundStyle(.rxInkTertiary)
                    Spacer()
                    if let last = series.last?.timestamp {
                        Text(last.formatted(date: .omitted, time: .standard))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.rxInkTertiary)
                    }
                }
            }
        }
        .frame(minHeight: 332, alignment: .topLeading)
        .rxCard()
        .rxRise(5)
    }
}

private struct MacHeartbeatCaption: View {
    let lastHeartbeatAt: Date?
    let sampledAt: Date?

    var body: some View {
        Text(caption)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.rxInkSecondary)
    }

    private var caption: String {
        guard let lastHeartbeatAt, let sampledAt else { return String(localized: "Waiting for telemetry…") }
        let seconds = max(0, Int(sampledAt.timeIntervalSince(lastHeartbeatAt)))
        return seconds <= 1
            ? String(localized: "Updated just now")
            : String(localized: "Updated \(seconds)s ago")
    }
}
