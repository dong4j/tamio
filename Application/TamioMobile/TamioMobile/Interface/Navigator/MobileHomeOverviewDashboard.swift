//
//  MobileHomeOverviewDashboard.swift
//  TamioMobile
//
//  Apple HIG adaptive Fleet Overview Dashboard for iPhone & iPad:
//  - 4 compact KPI summary tiles (2x2 on iPhone, 4-up on wide iPad)
//  - Switchable 4K NASA 3D Globe / 360° Interactive Flat Map card with
//    clickable region pills
//  - Aggregated Live Network Swift Charts card with touch scrub & tap-to-pin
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
final class MobileFleetOverviewModel: ObservableObject {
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

    private var boundMachineIDSet: Set<RDMachine.ID> = []
    private var boundMachines: [RDMachine] = []
    private var boundSessions: [RDMachine.ID: MonitorSession] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var nextID = 1
    private var lastSampledAt: Date = .distantPast
    private static let maxStoredSnapshots = 160

    func bind(machines: [RDMachine], sessions: [MonitorSession]) {
        let idSet = Set(machines.map(\.id))
        let sessionMap = Dictionary(uniqueKeysWithValues: sessions.map { ($0.machine.id, $0) })
        let sameMembership = idSet == boundMachineIDSet && Set(sessionMap.keys) == Set(boundSessions.keys)

        boundMachines = machines
        boundSessions = sessionMap

        if !sameMembership {
            boundMachineIDSet = idSet
            cancellables.removeAll()

            for session in sessions {
                session.$lastUpdate
                    .merge(with: session.$phase.map { _ in Optional<Date>.none })
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in
                        self?.sampleNow(throttled: true)
                    }
                    .store(in: &cancellables)
            }

            if snapshots.isEmpty {
                seedFromSessionHistories()
            }
            sampleNow(throttled: false)
        } else {
            recomputeRegions()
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

    private func sampleNow(throttled: Bool) {
        let now = Date()
        if throttled, now.timeIntervalSince(lastSampledAt) < 2.0 {
            return
        }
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

// MARK: - Adaptive iOS / iPadOS Fleet Overview Dashboard

struct MobileHomeOverviewDashboard: View {
    static let enabledKey = "sb.moe.tamio.homeOverviewDashboardEnabled"

    let machines: [RDMachine]
    let sessions: [MonitorSession]
    let isWide: Bool

    @StateObject private var model = MobileFleetOverviewModel()
    @Environment(\.colorScheme) private var colorScheme

    private var latest: MobileFleetOverviewModel.Snapshot? { model.snapshots.last }

    private var regionSignature: String {
        machines.map { "\($0.id.uuidString):\($0.regionCode ?? ""):\($0.name)" }.sorted().joined(separator: "|")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Row 1: 4 Adaptive KPI Cards (4-across on wide iPad, 2x2 on iPhone)
            if isWide {
                HStack(spacing: 10) {
                    onlineNodesCard
                    avgCPUCard
                    memoryUsageCard
                    regionsCard
                }
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10),
                    ],
                    spacing: 10
                ) {
                    onlineNodesCard
                    avgCPUCard
                    memoryUsageCard
                    regionsCard
                }
            }

            // Row 2: Isolated child cards so chart scrubbing / globe selection never invalidate the KPI row
            if isWide {
                HStack(alignment: .top, spacing: 10) {
                    MobileNodeDistributionCard(regions: model.regions, isWide: isWide)
                        .frame(maxWidth: .infinity)
                    MobileLiveNetworkCard(model: model, isWide: isWide)
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 10) {
                    MobileNodeDistributionCard(regions: model.regions, isWide: isWide)
                    MobileLiveNetworkCard(model: model, isWide: isWide)
                }
            }
        }
        .onAppear {
            model.bind(machines: machines, sessions: sessions)
        }
        .onChange(of: regionSignature) { _, _ in
            model.bind(machines: machines, sessions: sessions)
        }
        .onChange(of: Set(sessions.map(\.id))) { _, _ in
            model.bind(machines: machines, sessions: sessions)
        }
    }

    // MARK: - Card Container Helper

    private func mobileCard<Content: View>(minHeight: CGFloat = 104, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return content()
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
            .overlay(
                shape.strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.07),
                    lineWidth: 0.5
                )
            )
    }

    // MARK: - KPI 1: Online Nodes

    private var onlineNodesCard: some View {
        let online = latest?.onlineCount ?? 0
        let total = max(machines.count, latest?.totalCount ?? 0)
        let allOnline = total > 0 && online == total
        let statusTint: Color = allOnline ? .rxSuccess : (online > 0 ? .rxWarning : .rxDanger)
        let ratio = total > 0 ? Double(online) / Double(total) : 0

        return mobileCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Text(String(localized: "Online Nodes"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    RXLivePulseDot(color: statusTint, size: 6, isActive: online > 0)
                }

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(online)")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text("/ \(total)")
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .padding(.top, 4)

                Spacer(minLength: 6)

                MobileHeartbeatCaption(lastHeartbeatAt: model.lastHeartbeatAt)
                    .padding(.bottom, 5)

                UsageBar(fraction: ratio, color: statusTint, height: 5)
            }
        }
    }

    // MARK: - KPI 2: Fleet CPU

    private var avgCPUCard: some View {
        let cpu = latest?.avgCPU ?? 0
        let cores = latest?.totalCores ?? 0
        let series = model.snapshots.suffix(24).map(\.avgCPU)
        let tint = rxUsageColor(cpu, base: .rxAccent)

        return mobileCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(String(localized: "Average CPU"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    if cores > 0 {
                        Text(String(localized: "\(cores)c"))
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(RXFormat.oneDecimal(cpu))
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text("%")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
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
                .frame(height: 22)
            }
        }
    }

    // MARK: - KPI 3: Fleet Memory

    private var memoryUsageCard: some View {
        let memPct = latest?.memoryPercent ?? 0
        let usedStr = ShortBytes.string(latest?.memoryUsedBytes ?? 0)
        let totalStr = ShortBytes.string(latest?.memoryTotalBytes ?? 0)
        let series = model.snapshots.suffix(24).map(\.memoryPercent)
        let tint = rxUsageColor(memPct, base: .rxSeries2)

        return mobileCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(String(localized: "Memory Usage"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                }

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(RXFormat.oneDecimal(memPct))
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text("%")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)

                if (latest?.memoryTotalBytes ?? 0) > 0 {
                    Text("\(usedStr) / \(totalStr)")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .padding(.top, 1)
                }

                Spacer(minLength: 4)

                Sparkline(
                    series,
                    maxValue: 100,
                    color: tint,
                    smooth: true,
                    showsLiveDot: true,
                    showsBaseline: true
                )
                .frame(height: 20)
            }
        }
    }

    // MARK: - KPI 4: Regions

    private var regionsCard: some View {
        let regionCount = model.regions.count
        let onlineRegions = model.regions.filter(\.hasOnline).count

        return mobileCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(String(localized: "Regions"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    Text("\(onlineRegions)/\(regionCount)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(regionCount)")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text(regionCount == 1 ? String(localized: "region") : String(localized: "regions"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)

                Spacer(minLength: 6)

                if !model.regions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(model.regions) { region in
                                HStack(spacing: 2.5) {
                                    Text(region.flag)
                                        .font(.caption2)
                                    Text(region.code)
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(region.hasOnline ? Color.primary : Color.secondary)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                            }
                        }
                    }
                } else {
                    Text(String(localized: "No region labels"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

}

private func mobileOverviewCard<Content: View>(
    colorScheme: ColorScheme,
    minHeight: CGFloat = 104,
    @ViewBuilder content: () -> Content
) -> some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    return content()
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
        .overlay(
            shape.strokeBorder(
                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.07),
                lineWidth: 0.5
            )
        )
}

// MARK: - Isolated Node Distribution Card (3D Globe / Flat Map)

private struct MobileNodeDistributionCard: View {
    let regions: [FleetRegionSummary]
    let isWide: Bool

    @AppStorage(HomeGlobeStyle.storageKey) private var globeStyleRaw = HomeGlobeStyle.globe.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedRegionCode: String?
    @State private var globeResetToken = 0

    private var globeStyle: HomeGlobeStyle {
        HomeGlobeStyle(rawValue: globeStyleRaw) ?? .globe
    }

    var body: some View {
        mobileOverviewCard(colorScheme: colorScheme, minHeight: isWide ? 330 : 300) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: globeStyle == .globe ? "globe.asia.australia.fill" : "map.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.rxSeries2)
                            .frame(width: 22, height: 22)
                            .background(Color.rxSeries2.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Text(String(localized: "Node Distribution"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }

                    Spacer(minLength: 4)

                    if selectedRegionCode != nil {
                        Button {
                            HapticsPreference.impact()
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                selectedRegionCode = nil
                                globeResetToken += 1
                            }
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Reset Globe View")
                    }

                    globeStyleSwitcher
                }

                MobileHomeGlobeMapView(
                    regions: regions,
                    style: globeStyle,
                    selectedRegionCode: selectedRegionCode,
                    resetToken: globeResetToken
                ) { code in
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                        selectedRegionCode = (selectedRegionCode == code) ? nil : code
                    }
                }
                .equatable()
                .frame(height: isWide ? 242 : 226)

                if !regions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(regions) { region in
                                let selected = region.code == selectedRegionCode
                                Button {
                                    HapticsPreference.impact()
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
                                            .foregroundStyle(selected ? .primary : .secondary)
                                        Text("\(region.onlineCount)/\(region.totalCount)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(
                                        selected
                                            ? Color.rxSeries2.opacity(colorScheme == .dark ? 0.20 : 0.13)
                                            : Color(uiColor: .tertiarySystemGroupedBackground),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            selected ? Color.rxSeries2.opacity(0.55) : Color.primary.opacity(0.08),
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
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var globeStyleSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(HomeGlobeStyle.allCases) { option in
                let active = option == globeStyle
                Button {
                    HapticsPreference.impact()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        globeStyleRaw = option.rawValue
                    }
                } label: {
                    Text(option.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(active ? .white : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            active ? Color.accentColor : Color.clear,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
    }
}

// MARK: - Isolated Live Network Chart Card

private struct MobileLiveNetworkCard: View {
    @ObservedObject var model: MobileFleetOverviewModel
    let isWide: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var timeWindow: MobileFleetOverviewModel.TimeWindow = .seconds60
    @State private var selectedNetworkDate: Date?
    @State private var pinnedNetworkSnapshotID: Int?

    var body: some View {
        let series = model.snapshots(in: timeWindow)
        let activeSnap: MobileFleetOverviewModel.Snapshot? = {
            if let pinnedID = pinnedNetworkSnapshotID, let hit = series.first(where: { $0.id == pinnedID }) {
                return hit
            }
            if let date = selectedNetworkDate {
                return series.min(by: { abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date)) })
            }
            return series.last ?? model.snapshots.last
        }()

        let upRate = activeSnap?.uploadBytesPerSec ?? 0
        let downRate = activeSnap?.downloadBytesPerSec ?? 0
        let peakRate = series.map { max($0.uploadBytesPerSec, $0.downloadBytesPerSec) }.max() ?? 0
        let yMax = max(1024.0, peakRate * 1.2)

        return mobileOverviewCard(colorScheme: colorScheme, minHeight: isWide ? 330 : 270) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "network")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.rxAccent)
                            .frame(width: 22, height: 22)
                            .background(Color.rxAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Text(String(localized: "Live Network"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }

                    Spacer(minLength: 4)

                    if pinnedNetworkSnapshotID != nil {
                        Button {
                            withAnimation(.snappy(duration: 0.18)) { pinnedNetworkSnapshotID = nil }
                        } label: {
                            Label(String(localized: "Unpin"), systemImage: "pin.slash")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Menu {
                        ForEach(MobileFleetOverviewModel.TimeWindow.allCases) { window in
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
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Circle().fill(Color.rxSeries2).frame(width: 6, height: 6)
                            Text(String(localized: "Upload"))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Text("\(ShortBytes.string(upRate))/s")
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Circle().fill(Color.rxAccent).frame(width: 6, height: 6)
                            Text(String(localized: "Download"))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Text("\(ShortBytes.string(downRate))/s")
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())
                    }

                    Spacer(minLength: 4)

                    Text(String(localized: "Peak \(ShortBytes.string(peakRate))/s"))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                if series.count < 2 {
                    VStack(spacing: 8) {
                        RXLivePulseDot(color: .rxSeries2, size: 7, isActive: true)
                        Text(String(localized: "Collecting aggregated fleet network samples…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: isWide ? 184 : 152)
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

                        if let target = activeSnap, (selectedNetworkDate != nil || pinnedNetworkSnapshotID != nil) {
                            RuleMark(x: .value("Selected", target.timestamp))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .foregroundStyle(Color.secondary.opacity(0.55))
                        }
                    }
                    .chartYScale(domain: 0 ... yMax)
                    .chartYAxis {
                        AxisMarks(position: .leading, values: [0, yMax * 0.5, yMax]) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                                .foregroundStyle(Color.primary.opacity(0.10))
                            AxisValueLabel {
                                if let rate = value.as(Double.self) {
                                    Text("\(ShortBytes.string(rate))/s")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartLegend(.hidden)
                    .chartXSelection(value: $selectedNetworkDate)
                    .frame(height: isWide ? 184 : 152)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let snap = activeSnap {
                            HapticsPreference.impact()
                            withAnimation(.snappy(duration: 0.18)) {
                                pinnedNetworkSnapshotID = (pinnedNetworkSnapshotID == snap.id) ? nil : snap.id
                            }
                        }
                    }
                }

                if let snap = activeSnap, (selectedNetworkDate != nil || pinnedNetworkSnapshotID != nil), !snap.topNodes.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text(snap.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                            ForEach(snap.topNodes.prefix(3)) { node in
                                Text("\(node.name) ↑\(ShortBytes.string(node.upload)) ↓\(ShortBytes.string(node.download))")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                            }
                        }
                    }
                } else {
                    HStack {
                        if let first = series.first?.timestamp {
                            Text(first.formatted(date: .omitted, time: .standard))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        if let last = series.last?.timestamp {
                            Text(last.formatted(date: .omitted, time: .standard))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }
}

private struct MobileHeartbeatCaption: View {
    let lastHeartbeatAt: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { timeline in
            let caption: String = {
                guard let hb = lastHeartbeatAt else { return String(localized: "Waiting…") }
                let secs = max(0, Int(timeline.date.timeIntervalSince(hb)))
                return secs <= 1
                    ? String(localized: "Updated just now")
                    : String(localized: "Updated \(secs)s ago")
            }()
            Text(caption)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
