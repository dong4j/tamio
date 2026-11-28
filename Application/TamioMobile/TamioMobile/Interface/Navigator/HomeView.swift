//
//  HomeView.swift
//  TamioMobile
//
//  Apple-native server telemetry cards on a grouped canvas:
//  - Header: live status dot, optional country flag, server title, concise
//    OS + uptime subtitle (or host when offline), and a crisp quick-terminal
//    icon button.
//  - Telemetry body: three symmetrical circular gauges (CPU, Memory/Swap,
//    Disk) with compact capacity sublabels so every Linux and macOS host
//    shares identical visual balance.
//  - Footer strip: live network ↑/↓ throughput (tap to flip to cumulative
//    totals) alongside system load averages.
//

import Combine
import MachineStatus
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule

private enum MobileHomeCardStyle: String, CaseIterable, Identifiable {
    case standard
    case telemetry
    case compact
    case list

    static let storageKey = "sb.moe.tamio.homeCardStyle"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .standard: "Standard"
        case .telemetry: "Telemetry"
        case .compact: "Compact"
        case .list: "List"
        }
    }

    var systemImage: String {
        switch self {
        case .standard: "rectangle.grid.2x2"
        case .telemetry: "waveform.path.ecg.rectangle"
        case .compact: "square.grid.3x2"
        case .list: "list.bullet.below.rectangle"
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var store: TamioStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.serverActions) private var actions
    @ObservedObject private var live = LiveStatusCenter.shared

    @AppStorage(MobileHomeCardStyle.storageKey) private var cardStyleRaw = MobileHomeCardStyle.standard.rawValue
    @AppStorage(MobileHomeOverviewDashboard.enabledKey) private var showOverviewDashboard = true

    @State private var search = ""
    @State private var groupFilter: String?
    @State private var selectedMachine: RDMachine.ID?
    @State private var pageWidth: CGFloat = 0
    @Namespace private var zoomNamespace
    @Namespace private var stylePickerNamespace

    private var cardStyle: MobileHomeCardStyle {
        MobileHomeCardStyle(rawValue: cardStyleRaw) ?? .standard
    }

    private var sideBySide: Bool { sizeClass == .regular && pageWidth >= 800 }
    private var isWideDashboard: Bool {
        let effectiveWidth = sideBySide && selectedMachine != nil ? max(0, pageWidth - 420) : pageWidth
        return sizeClass == .regular && effectiveWidth >= 760
    }

    private var groups: [String] {
        Set(store.machineGroup.machines.map(\.group))
            .filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var filteredMachines: [RDMachine] {
        store.machineGroup.machines
            .filter { machine in
                if let groupFilter, machine.group != groupFilter { return false }
                if !search.isEmpty { return machine.isQualifiedForSearch(text: search) }
                return true
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var gridColumns: [GridItem] {
        switch cardStyle {
        case .standard, .telemetry:
            if sizeClass == .compact {
                return [GridItem(.flexible(), spacing: 10)]
            }
            return [GridItem(.adaptive(minimum: 310, maximum: 440), spacing: 12)]
        case .compact:
            if sizeClass == .compact {
                return [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10),
                ]
            }
            return [GridItem(.adaptive(minimum: 205, maximum: 285), spacing: 10)]
        case .list:
            return [GridItem(.flexible(), spacing: 0)]
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            cardsCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if sideBySide, let selectedMachine, store.machineGroup.machines.contains(where: { $0.id == selectedMachine }) {
                Divider()
                NavigationStack {
                    ServerDetailView(machineID: selectedMachine, embedded: true)
                }
                .id(selectedMachine)
                .frame(width: 420)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .appleGroupedBackground()
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $search, prompt: Text("Search servers"))
        .navigationDestination(item: Binding(
            get: { sideBySide ? nil : selectedMachine.map(SelectedMachine.init) },
            set: { selectedMachine = $0?.id }
        )) { item in
            ServerDetailView(machineID: item.id)
                .appleZoomDestination(sourceID: item.id, in: zoomNamespace)
        }
        .onChange(of: groups) { _, next in
            if let groupFilter, !next.contains(groupFilter) { self.groupFilter = nil }
        }
        .onChange(of: store.machineGroup.machines.map(\.id)) { _, ids in
            if let selectedMachine, !ids.contains(selectedMachine) {
                self.selectedMachine = nil
            }
        }
        .task {
            await MachineGeoLocator.shared.backfillMissingRegions(in: store)
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["TAMIO_PREVIEW_OPEN"] == "inspector" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    selectedMachine = store.machineGroup.machines.first?.id
                }
            }
        }
        #endif
    }

    @ViewBuilder private var cardsCanvas: some View {
        let allMachines = store.machineGroup.machines
        if allMachines.isEmpty {
            ContentUnavailableView {
                Label("No Servers Yet", systemImage: "server.rack")
            } description: {
                Text("Add your first SSH server to monitor live metrics, browse SFTP files, and open Ghostty terminals.")
            } actions: {
                Button("New Server") {
                    actions.newServer()
                }
                .appleProminentButton()
            }
        } else {
            let currentGroups = groups
            let machines = filteredMachines
            if machines.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                let activeSessions = machines.compactMap { live.session(for: $0.id) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !currentGroups.isEmpty {
                            MobileGroupFilterBar(groups: currentGroups, selection: $groupFilter)
                        }

                        if showOverviewDashboard {
                            MobileHomeOverviewDashboard(
                                machines: machines,
                                sessions: activeSessions,
                                isWide: isWideDashboard
                            )
                            .padding(.horizontal, 14)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        homeControlsBar(machines: machines, sessions: activeSessions)
                            .padding(.horizontal, 16)

                        Group {
                            if cardStyle == .list {
                                MobileServerListTableCard(
                                    machines: machines,
                                    live: live,
                                    selectedMachine: sideBySide ? selectedMachine : nil,
                                    isWide: sizeClass == .regular,
                                    zoomNamespace: zoomNamespace,
                                    onOpenDetail: { id in selectedMachine = id }
                                )
                            } else {
                                LazyVGrid(columns: gridColumns, spacing: 10) {
                                    ForEach(machines) { machine in
                                        switch cardStyle {
                                        case .standard:
                                            ServerStatusCard(
                                                machine: machine,
                                                session: live.session(for: machine.id),
                                                liveEnabled: live.isEnabled,
                                                isSelected: sideBySide && selectedMachine == machine.id,
                                                onOpenDetail: { selectedMachine = machine.id }
                                            )
                                            .appleZoomSource(id: machine.id, in: zoomNamespace, cornerRadius: 16)
                                        case .telemetry:
                                            ServerTelemetryCard(
                                                machine: machine,
                                                session: live.session(for: machine.id),
                                                liveEnabled: live.isEnabled,
                                                isSelected: sideBySide && selectedMachine == machine.id,
                                                onOpenDetail: { selectedMachine = machine.id }
                                            )
                                            .appleZoomSource(id: machine.id, in: zoomNamespace, cornerRadius: 16)
                                        case .compact:
                                            ServerCompactCard(
                                                machine: machine,
                                                session: live.session(for: machine.id),
                                                liveEnabled: live.isEnabled,
                                                isSelected: sideBySide && selectedMachine == machine.id,
                                                onOpenDetail: { selectedMachine = machine.id }
                                            )
                                            .appleZoomSource(id: machine.id, in: zoomNamespace, cornerRadius: 14)
                                        case .list:
                                            EmptyView()
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: cardStyle)
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: showOverviewDashboard)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                }
            }
        }
    }

    @ViewBuilder
    private func homeControlsBar(machines: [RDMachine], sessions: [MonitorSession]) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if showOverviewDashboard {
                HStack(spacing: 6) {
                    Text(String(localized: "Nodes Overview"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize()
                    Text("\(machines.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                }
            } else if live.isEnabled, machines.count > 1 {
                FleetStatusLine(machines: machines, sessions: sessions)
            }

            Spacer(minLength: 4)

            dashboardToggleButton
            cardStyleSwitcher
        }
    }

    private var dashboardToggleButton: some View {
        Button {
            HapticsPreference.impact()
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                showOverviewDashboard.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "globe.asia.australia.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                if sizeClass == .regular {
                    Text(String(localized: "Dashboard"))
                        .font(.caption2.weight(.semibold))
                }
            }
            .foregroundStyle(showOverviewDashboard ? Color.accentColor : Color.secondary)
            .padding(.horizontal, sizeClass == .regular ? 10 : 8)
            .padding(.vertical, 6)
            .background(
                showOverviewDashboard
                    ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12)
                    : Color(uiColor: .secondarySystemGroupedBackground),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    showOverviewDashboard ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08),
                    lineWidth: 0.6
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showOverviewDashboard
            ? String(localized: "Hide Fleet Overview Dashboard")
            : String(localized: "Show Fleet Overview Dashboard"))
    }

    private var cardStyleSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(MobileHomeCardStyle.allCases) { style in
                let active = style == cardStyle
                Button {
                    HapticsPreference.impact()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                        cardStyleRaw = style.rawValue
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: style.systemImage)
                            .font(.system(size: 11, weight: .semibold))
                        if active, sizeClass == .regular {
                            Text(style.title)
                                .font(.caption2.weight(.semibold))
                                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        }
                    }
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, active && sizeClass == .regular ? 9 : 7)
                    .padding(.vertical, 5)
                    .background {
                        if active {
                            Capsule()
                                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14))
                                .matchedGeometryEffect(id: "mobile-home-card-style-pill", in: stylePickerNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.title)
            }
        }
        .padding(3)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }

    private struct SelectedMachine: Identifiable, Hashable { let id: RDMachine.ID }
}

// MARK: - Subtle Fleet Summary Line

/// Compact single-line fleet pulse above multi-server grids without adding a heavy banner.
private struct FleetStatusLine: View {
    let machines: [RDMachine]
    let sessions: [MonitorSession]

    @StateObject private var watcher = Watcher()

    private var sessionIDs: [MonitorSession.ID] { sessions.map(\.id) }

    var body: some View {
        let _ = watcher.revision
        let online = sessions.filter { $0.phase == .connected && $0.status.hasData }.count
        let offline = sessions.filter {
            if case .failed = $0.phase { return true }
            return false
        }.count

        HStack(spacing: 8) {
            MobileStatusDot(state: online > 0 ? .online : (offline > 0 ? .offline : .connecting))
            Text("\(online) of \(machines.count) online")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
            if offline > 0 {
                Text("·")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text("\(offline) offline")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.red)
            }
        }
        .onAppear { watcher.bind(sessions) }
        .onChange(of: sessionIDs) { _, _ in watcher.bind(sessions) }
    }

    @MainActor
    private final class Watcher: ObservableObject {
        @Published var revision = 0
        private var boundIDs: [MonitorSession.ID] = []
        private var cancellables = Set<AnyCancellable>()

        func bind(_ sessions: [MonitorSession]) {
            let ids = sessions.map(\.id)
            guard ids != boundIDs else { return }
            boundIDs = ids
            cancellables.removeAll()
            for session in sessions {
                session.$phase
                    .dropFirst()
                    .combineLatest(session.$lastUpdate.map { $0 != nil }.removeDuplicates())
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _, _ in self?.revision &+= 1 }
                    .store(in: &cancellables)
                session.$lastUpdate
                    .map { $0 != nil }
                    .removeDuplicates()
                    .dropFirst()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.revision &+= 1 }
                    .store(in: &cancellables)
            }
        }
    }
}

// MARK: - Redesigned Apple-Native Server Card

private struct ServerStatusCard: View {
    let machine: RDMachine
    let session: MonitorSession?
    let liveEnabled: Bool
    let isSelected: Bool
    let onOpenDetail: () -> Void

    @EnvironmentObject private var store: TamioStore
    @Environment(\.serverActions) private var actions
    @Environment(\.colorScheme) private var colorScheme

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Compact header: status dot, flag, title, subtitle + quick terminal trigger
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        CardStatusDot(session: session)
                            .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 3 }

                        if let flag = machine.countryFlag {
                            Text(flag)
                                .font(.footnote)
                                .fixedSize()
                                .accessibilityHidden(true)
                        }

                        RedactableText(machine.name, redacted: store.machineRedacted == .all)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        if store.showRenewalReminder,
                           let badge = machine.renewalBadgeText(),
                           let urgency = machine.renewalUrgency()
                        {
                            let tint: Color = switch urgency {
                            case .expired: .red
                            case .urgent: .orange
                            case .soon: .yellow
                            case .normal: .secondary
                            }
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(urgency == .soon ? .orange : tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tint.opacity(0.14), in: Capsule())
                                .fixedSize()
                        }
                    }

                    CardSubtitle(machine: machine, session: session)

                    if store.showServerNotes, !machine.trimmedComment.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: "note.text")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                            Text(machine.trimmedComment)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 6)

                Button {
                    actions.openTerminal(machine.id)
                } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 30, height: 30)
                        .background(
                            Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Terminal")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            // Body + Footer
            if let session {
                CardLiveBody(session: session, machine: machine)
            } else {
                CardUnmonitoredBody(machine: machine, liveEnabled: liveEnabled)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 148, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: cardShape)
        .overlay {
            if isSelected {
                cardShape.strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5)
            } else {
                cardShape.strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                    lineWidth: 0.5
                )
            }
        }
        .shadow(
            color: colorScheme == .dark ? .clear : Color.black.opacity(0.03),
            radius: 4,
            x: 0,
            y: 1
        )
        .contentShape(cardShape)
        .onTapGesture(perform: onOpenDetail)
        .contextMenu {
            ServerMenuItems(machine: machine.id)
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Header Helpers

private struct CardStatusDot: View {
    let session: MonitorSession?

    var body: some View {
        if let session {
            Observed(session: session)
        } else {
            MobileStatusDot(state: .idle)
        }
    }

    private struct Observed: View {
        @ObservedObject var session: MonitorSession

        var body: some View {
            MobileStatusDot(state: dotState)
        }

        private var dotState: MobileStatusDot.State {
            switch session.phase {
            case .connected:
                return session.status.hasData ? .online : .connecting
            case .connecting:
                return .connecting
            case .failed, .closed:
                return .offline
            }
        }
    }
}

private struct CardSubtitle: View {
    let machine: RDMachine
    let session: MonitorSession?

    @EnvironmentObject private var store: TamioStore

    var body: some View {
        if let session {
            Observed(machine: machine, session: session)
        } else {
            addressLine
        }
    }

    private var addressLine: some View {
        let portSuffix = (machine.remotePort.isEmpty || machine.remotePort == "22") ? "" : ":\(machine.remotePort)"
        return RedactableText("\(machine.remoteAddress)\(portSuffix)", redacted: store.machineRedacted != .none)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private struct Observed: View {
        let machine: RDMachine
        @ObservedObject var session: MonitorSession
        @EnvironmentObject private var store: TamioStore

        var body: some View {
            if session.phase == .connected, session.status.hasData {
                let release = shortOSRelease(session.status.system.releaseName)
                let uptimeSec = session.status.system.uptimeSec
                let uptime = uptimeSec > 0 ? String(localized: "up \(RXFormat.duration(uptimeSec))") : ""

                HStack(spacing: 5) {
                    OSLogo(session: session, size: 12)
                    FirstThatFits {
                        if !release.isEmpty, !uptime.isEmpty {
                            metaText("\(release) · \(uptime)")
                        }
                        if !release.isEmpty {
                            metaText(release)
                        }
                        if !uptime.isEmpty {
                            metaText(uptime)
                        }
                        addressFallback
                    }
                }
            } else {
                addressFallback
            }
        }

        private func metaText(_ text: String) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
        }

        private var addressFallback: some View {
            let portSuffix = (machine.remotePort.isEmpty || machine.remotePort == "22") ? "" : ":\(machine.remotePort)"
            return RedactableText("\(machine.remoteAddress)\(portSuffix)", redacted: store.machineRedacted != .none)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Live Telemetry Body (3 Symmetrical Rings + Compact Footer)

private struct CardLiveBody: View {
    @ObservedObject var session: MonitorSession
    let machine: RDMachine

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.serverActions) private var actions

    @State private var showsSwap = false
    @State private var showsNetTotals = false

    var body: some View {
        let isConnected = session.phase == .connected && session.status.hasData
        Group {
            if isConnected {
                connectedBody(session.status)
                    .transition(.opacity)
            } else if case let .failed(reason) = session.phase, !session.status.hasData {
                offlineBody(reason: reason)
                    .transition(.opacity)
            } else {
                CardConnectingSkeleton()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isConnected)
    }

    // MARK: Connected (Compact 3-Column Bar Metrics + Rich Footer)

    @ViewBuilder
    private func connectedBody(_ status: ServerStatus) -> some View {
        let cpu = Double(status.processor.summary.sumUsed)
        let memUsed = status.memoryUsedPercent / 100
        let memCache = status.memory.memTotal > 0 ? status.memoryCacheKB / status.memory.memTotal : 0
        let swapUsed = status.memory.swapTotal > 0 ? status.memory.swapUsed : 0
        let rootDisk = status.fileSystem.elements.first { $0.mountPoint == "/" }
            ?? status.fileSystem.elements.max { $0.percent < $1.percent }

        let coresCaption = status.cores == 1
            ? String(localized: "1 core")
            : String(localized: "\(status.cores) cores")

        let memDetail = status.memory.memTotal > 0
            ? "\(ShortBytes.string(status.memoryUsedKB * 1000))/\(ShortBytes.string(status.memory.memTotal * 1000))"
            : "—"
        let swapUsedBytes = max(0, status.memory.swapTotal - status.memory.swapFree) * 1000
        let swapDetail = "\(ShortBytes.string(swapUsedBytes))/\(ShortBytes.string(status.memory.swapTotal * 1000))"
        let diskDetail = rootDisk.map { "\($0.used)/\($0.size)" } ?? "—"

        VStack(spacing: 0) {
            // Compact 3-column telemetry bars
            HStack(alignment: .top, spacing: 10) {
                metricColumn(
                    title: String(localized: "CPU"),
                    percentText: "\(Int(cpu.rounded()))%",
                    fraction: cpu / 100,
                    secondaryFraction: 0,
                    detail: coresCaption
                )

                metricColumn(
                    title: showsSwap && status.memory.swapTotal > 0
                        ? String(localized: "Swap")
                        : String(localized: "Memory"),
                    percentText: showsSwap && status.memory.swapTotal > 0
                        ? "\(Int((swapUsed * 100).rounded()))%"
                        : "\(Int(status.memoryUsedPercent.rounded()))%",
                    fraction: showsSwap && status.memory.swapTotal > 0 ? swapUsed : memUsed,
                    secondaryFraction: showsSwap && status.memory.swapTotal > 0 ? 0 : memCache,
                    detail: showsSwap && status.memory.swapTotal > 0 ? swapDetail : memDetail
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    guard status.memory.swapTotal > 0 else { return }
                    withAnimation(.snappy(duration: 0.22)) { showsSwap.toggle() }
                }

                metricColumn(
                    title: String(localized: "Disk"),
                    percentText: rootDisk.map { "\(Int($0.percent))%" } ?? "—",
                    fraction: Double(rootDisk?.percent ?? 0) / 100,
                    secondaryFraction: 0,
                    detail: diskDetail,
                    empty: rootDisk == nil
                )
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Spacer(minLength: 0)

            Divider()
                .opacity(colorScheme == .dark ? 0.5 : 0.45)
                .padding(.horizontal, 14)

            // Rich single-line footer: Network + Processes + Load average
            footerStrip(status)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func metricColumn(
        title: String,
        percentText: String,
        fraction: Double,
        secondaryFraction: Double,
        detail: String,
        empty: Bool = false
    ) -> some View {
        let clampedPrimary = min(max(fraction, 0), 1)
        let clampedSecondary = min(max(secondaryFraction, 0), max(0, 1 - clampedPrimary))
        let tint = metricColor(for: clampedPrimary, empty: empty)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(percentText)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(empty ? .tertiary : .primary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
            }

            GeometryReader { geo in
                let width = geo.size.width
                let primaryWidth = width * clampedPrimary
                let totalWidth = width * min(1, clampedPrimary + clampedSecondary)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))

                    if clampedSecondary > 0.01 {
                        Capsule()
                            .fill(tint.opacity(colorScheme == .dark ? 0.34 : 0.26))
                            .frame(width: max(4, totalWidth))
                    }

                    if !empty, clampedPrimary > 0.005 {
                        Capsule()
                            .fill(tint)
                            .frame(width: max(4, primaryWidth))
                    }
                }
                .animation(.easeOut(duration: 0.35), value: clampedPrimary)
            }
            .frame(height: 5)

            Text(detail)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.tertiary)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.8)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metricColor(for fraction: Double, empty: Bool) -> Color {
        if empty { return .secondary }
        if fraction >= 0.85 { return .red }
        if fraction >= 0.65 { return .orange }
        return .accentColor
    }

    @ViewBuilder
    private func footerStrip(_ status: ServerStatus) -> some View {
        let physicalNet = status.network.elements.filter { !NetworkFilter.isVirtual($0.device) }
        let netUp = Double(physicalNet.map(\.txBytesPerSec).reduce(0, +))
        let netDown = Double(physicalNet.map(\.rxBytesPerSec).reduce(0, +))
        let netUpTotal = Double(physicalNet.map(\.txBytesTotal).reduce(0, +))
        let netDownTotal = Double(physicalNet.map(\.rxBytesTotal).reduce(0, +))

        let load1 = Double(status.system.load1)
        let load5 = Double(status.system.load5)
        let load15 = Double(status.system.load15)
        let loadRatio = load1 / Double(max(1, status.cores))
        let loadColor: Color = loadRatio >= 1.0 ? .red : (loadRatio >= 0.75 ? .orange : .secondary)
        let procs = status.system.totalProcs

        HStack(alignment: .center, spacing: 8) {
            // Network live rate / cumulative totals (tap to toggle)
            HStack(spacing: 8) {
                if showsNetTotals {
                    netPill(symbol: "arrow.up", text: ShortBytes.string(netUpTotal), active: netUpTotal > 0)
                    netPill(symbol: "arrow.down", text: ShortBytes.string(netDownTotal), active: netDownTotal > 0)
                } else {
                    netPill(symbol: "arrow.up", text: "\(ShortBytes.string(netUp))/s", active: netUp > 0)
                    netPill(symbol: "arrow.down", text: "\(ShortBytes.string(netDown))/s", active: netDown > 0)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.snappy(duration: 0.2)) { showsNetTotals.toggle() }
            }

            Spacer(minLength: 4)

            // Load average + optional process count, stepping down cleanly without ellipsis
            FirstThatFits {
                if procs > 0 {
                    HStack(spacing: 8) {
                        HStack(spacing: 3) {
                            Image(systemName: "cpu")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                            Text("\(procs)")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize()
                        loadText(
                            prefix: String(localized: "Load"),
                            values: String(format: "%.2f · %.2f · %.2f", load1, load5, load15),
                            color: loadColor
                        )
                    }
                }
                loadText(
                    prefix: String(localized: "Load"),
                    values: String(format: "%.2f · %.2f · %.2f", load1, load5, load15),
                    color: loadColor
                )
                loadText(
                    prefix: String(localized: "Load"),
                    values: String(format: "%.2f", load1),
                    color: loadColor
                )
                Text(String(format: "%.2f", load1))
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(loadColor)
                    .fixedSize()
            }
        }
    }

    private func netPill(symbol: String, text: String, active: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(active ? Color.green : Color(uiColor: .tertiaryLabel))
            Text(text)
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(active ? Color.primary : Color.secondary)
                .contentTransition(.numericText())
                .fixedSize()
        }
    }

    private func loadText(prefix: String, values: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Text(prefix)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(values)
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText())
        }
        .fixedSize()
    }

    // MARK: Offline

    private func offlineBody(reason: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                Color.red.opacity(colorScheme == .dark ? 0.14 : 0.07),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.red.opacity(0.18), lineWidth: 0.5)
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Spacer(minLength: 0)

            Divider()
                .opacity(colorScheme == .dark ? 0.5 : 0.45)
                .padding(.horizontal, 14)

            HStack {
                HStack(spacing: 5) {
                    Circle().fill(Color.red.opacity(0.85)).frame(width: 5.5, height: 5.5)
                    Text("Offline")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                }
                Spacer()
                Button("Edit Server") {
                    actions.edit(machine.id)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Animated Connecting Skeleton (Matches Compact Connected Card Geometry)

private struct CardConnectingSkeleton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var sweepPhase = false
    @State private var shimmerPhase = false

    private var trackColor: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)
    }

    private var pillBaseColor: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.08)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Compact 3-column animated bar placeholders matching connectedBody
            HStack(alignment: .top, spacing: 10) {
                skeletonColumn(title: String(localized: "CPU"), detailWidth: 40)
                skeletonColumn(title: String(localized: "Memory"), detailWidth: 56)
                skeletonColumn(title: String(localized: "Disk"), detailWidth: 48)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Spacer(minLength: 0)

            Divider()
                .opacity(colorScheme == .dark ? 0.5 : 0.45)
                .padding(.horizontal, 14)

            // Footer strip matching connectedBody height & alignment
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 8) {
                    networkSkeletonPill(symbol: "arrow.up", width: 38)
                    networkSkeletonPill(symbol: "arrow.down", width: 38)
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Connecting…")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: true)) {
                sweepPhase = true
            }
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                shimmerPhase = true
            }
        }
    }

    private func skeletonColumn(title: String, detailWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Capsule()
                    .fill(pillBaseColor)
                    .frame(width: 24, height: 11)
                    .opacity(shimmerPhase ? 0.95 : 0.40)
            }

            GeometryReader { geo in
                let width = geo.size.width
                let barWidth = max(18, width * 0.42)
                ZStack(alignment: .leading) {
                    Capsule().fill(trackColor)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.accentColor.opacity(0.05),
                                    Color.accentColor.opacity(0.50),
                                    Color.accentColor.opacity(0.05),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: barWidth)
                        .offset(x: sweepPhase ? width - barWidth : 0)
                }
                .clipShape(Capsule())
            }
            .frame(height: 5)

            Capsule()
                .fill(pillBaseColor)
                .frame(width: detailWidth, height: 9)
                .padding(.vertical, 1)
                .opacity(shimmerPhase ? 0.95 : 0.40)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func networkSkeletonPill(symbol: String, width: CGFloat) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color(uiColor: .tertiaryLabel))
            Capsule()
                .fill(pillBaseColor)
                .frame(width: width, height: 9)
                .opacity(shimmerPhase ? 0.95 : 0.40)
        }
    }
}

// MARK: - Unmonitored State (No Credentials / Live Status Off)

private struct CardUnmonitoredBody: View {
    let machine: RDMachine
    let liveEnabled: Bool

    @Environment(\.serverActions) private var actions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: liveEnabled ? "key" : "waveform.path.ecg")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(liveEnabled
                    ? "Add credentials to see live metrics"
                    : "Live status is paused in Settings")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                Color(uiColor: .tertiarySystemGroupedBackground).opacity(colorScheme == .dark ? 0.7 : 0.8),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Spacer(minLength: 0)

            Divider()
                .opacity(colorScheme == .dark ? 0.5 : 0.45)
                .padding(.horizontal, 14)

            HStack {
                Text(liveEnabled ? String(localized: "No credentials") : String(localized: "Live status paused"))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.tertiary)
                Spacer()
                if liveEnabled {
                    Button("Edit Server") {
                        actions.edit(machine.id)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Release Name Trimming

/// Condenses verbose `/etc/os-release` names ("Debian GNU/Linux 12 (bookworm)")
/// into clean card-friendly labels ("Debian 12") so subtitles stay crisp without truncation.
private func shortOSRelease(_ raw: String) -> String {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return "" }
    if let paren = text.range(of: " (") {
        text = String(text[..<paren.lowerBound])
    }
    text = text
        .replacingOccurrences(of: " GNU/Linux", with: "")
        .replacingOccurrences(of: " Linux", with: "")
        .replacingOccurrences(of: " LTS", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return text
}

// MARK: - Telemetry Card Style (Ring Gauges + Live CPU Sparkline Cockpit)

private struct ServerTelemetryCard: View {
    let machine: RDMachine
    let session: MonitorSession?
    let liveEnabled: Bool
    let isSelected: Bool
    let onOpenDetail: () -> Void

    @EnvironmentObject private var store: TamioStore
    @Environment(\.serverActions) private var actions
    @Environment(\.colorScheme) private var colorScheme

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        CardStatusDot(session: session)
                            .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 3 }
                        if let flag = machine.countryFlag {
                            Text(flag).font(.footnote).fixedSize().accessibilityHidden(true)
                        }
                        RedactableText(machine.name, redacted: store.machineRedacted == .all)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    CardSubtitle(machine: machine, session: session)
                }

                Spacer(minLength: 6)

                Button {
                    actions.openTerminal(machine.id)
                } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 30, height: 30)
                        .background(
                            Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Terminal")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            if let session {
                TelemetryBody(session: session, machine: machine)
            } else {
                CardUnmonitoredBody(machine: machine, liveEnabled: liveEnabled)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 222, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: cardShape)
        .overlay {
            if isSelected {
                cardShape.strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5)
            } else {
                cardShape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.5)
            }
        }
        .shadow(color: colorScheme == .dark ? .clear : Color.black.opacity(0.03), radius: 4, x: 0, y: 1)
        .contentShape(cardShape)
        .onTapGesture(perform: onOpenDetail)
        .contextMenu { ServerMenuItems(machine: machine.id) }
    }

    private struct TelemetryBody: View {
        @ObservedObject var session: MonitorSession
        let machine: RDMachine
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.serverActions) private var actions

        var body: some View {
            if session.phase == .connected, session.status.hasData {
                let status = session.status
                let cpu = Double(status.processor.summary.sumUsed)
                let mem = status.memoryUsedPercent
                let rootDisk = status.fileSystem.elements.first { $0.mountPoint == "/" }
                    ?? status.fileSystem.elements.max { $0.percent < $1.percent }
                let disk = Double(rootDisk?.percent ?? 0)
                let netUp = Double(status.physicalTransmitPerSecond)
                let netDown = Double(status.physicalReceivePerSecond)
                let coresText = status.cores == 1 ? String(localized: "1 core") : String(localized: "\(status.cores) cores")
                let memDetail = status.memory.memTotal > 0
                    ? "\(ShortBytes.string(status.memoryUsedKB * 1000))/\(ShortBytes.string(status.memory.memTotal * 1000))"
                    : "—"
                let diskDetail = rootDisk.map { "\($0.used)/\($0.size)" } ?? "—"
                let cpuTint = rxUsageColor(cpu, base: .rxAccent)
                let peakCPU = session.history.cpu.max() ?? cpu
                let load1 = Double(status.system.load1)
                let loadRatio = load1 / Double(max(1, status.cores))
                let loadTint: Color = loadRatio >= 1.0 ? .red : (loadRatio >= 0.75 ? .orange : .rxSuccess)
                let loadBadgeText: String = loadRatio >= 1.0
                    ? String(localized: "High Load")
                    : (loadRatio >= 0.75 ? String(localized: "Busy") : String(localized: "Healthy"))

                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        ringStat(title: String(localized: "CPU"), detail: coresText, percent: cpu, tint: cpuTint)
                        ringStat(title: String(localized: "Memory"), detail: memDetail, percent: mem, tint: rxUsageColor(mem, base: .rxSeries2))
                        ringStat(title: String(localized: "Disk"), detail: diskDetail, percent: disk, tint: rxUsageColor(disk, base: .purple))
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            RXLivePulseDot(color: cpuTint, size: 5.5, isActive: true)
                            Text(String(localized: "CPU Trend"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("· \(Int(peakCPU.rounded()))%")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Spacer(minLength: 4)
                            HStack(spacing: 6) {
                                trafficChip("arrow.up", "\(ShortBytes.string(netUp))/s", tint: .rxSeries2, active: netUp > 0)
                                trafficChip("arrow.down", "\(ShortBytes.string(netDown))/s", tint: .rxAccent, active: netDown > 0)
                            }
                        }
                        Sparkline(
                            session.history.cpu,
                            maxValue: 100,
                            color: cpuTint,
                            smooth: true,
                            showsLiveDot: true,
                            showsBaseline: true
                        )
                        .frame(height: 32)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.5)
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)

                    Spacer(minLength: 0)

                    Divider()
                        .opacity(colorScheme == .dark ? 0.5 : 0.45)
                        .padding(.horizontal, 14)

                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Circle().fill(loadTint).frame(width: 5.5, height: 5.5)
                            Text(loadBadgeText)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(loadTint)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(loadTint.opacity(0.12), in: Capsule())

                        if status.system.totalProcs > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "cpu").font(.system(size: 9)).foregroundStyle(.tertiary)
                                Text("\(status.system.totalProcs)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer(minLength: 4)

                        Text(String(format: "%.2f · %.2f · %.2f", load1, Double(status.system.load5), Double(status.system.load15)))
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if case let .failed(reason) = session.phase, !session.status.hasData {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color.red.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.red.opacity(0.18), lineWidth: 0.5)
                    )
                    .padding(.horizontal, 14)

                    Spacer(minLength: 0)

                    Divider()
                        .opacity(colorScheme == .dark ? 0.5 : 0.45)
                        .padding(.horizontal, 14)

                    HStack {
                        HStack(spacing: 5) {
                            Circle().fill(Color.red.opacity(0.85)).frame(width: 5.5, height: 5.5)
                            Text("Offline")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                        Spacer()
                        Button("Edit Server") {
                            actions.edit(machine.id)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                CardConnectingSkeleton()
            }
        }

        private func ringStat(title: String, detail: String, percent: Double, tint: Color) -> some View {
            VStack(spacing: 4) {
                RXRingGauge(
                    fraction: percent / 100,
                    color: tint,
                    lineWidth: 4.2,
                    size: 42,
                    centerText: "\(Int(percent.rounded()))%"
                )
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .minimumScaleFactor(0.8)
                    .lineLimit(1)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }

        private func trafficChip(_ symbol: String, _ text: String, tint: Color, active: Bool) -> some View {
            HStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(active ? tint : Color(uiColor: .tertiaryLabel))
                Text(text)
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(active ? .primary : .secondary)
                    .contentTransition(.numericText())
            }
        }
    }
}

// MARK: - Compact High-Density Card Style

private struct ServerCompactCard: View {
    let machine: RDMachine
    let session: MonitorSession?
    let liveEnabled: Bool
    let isSelected: Bool
    let onOpenDetail: () -> Void

    @EnvironmentObject private var store: TamioStore
    @Environment(\.serverActions) private var actions
    @Environment(\.colorScheme) private var colorScheme

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 0) {
            MobileHealthRail(session: session)
                .padding(.vertical, 10)
                .padding(.leading, 6)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    if let flag = machine.countryFlag {
                        Text(flag).font(.caption).fixedSize().accessibilityHidden(true)
                    }
                    RedactableText(machine.name, redacted: store.machineRedacted == .all)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 2)
                    Button {
                        actions.openTerminal(machine.id)
                    } label: {
                        Image(systemName: "terminal")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24, height: 24)
                            .background(
                                Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open Terminal")
                }
                .padding(.horizontal, 9)
                .padding(.top, 9)
                .padding(.bottom, 7)

                if let session {
                    CompactLiveStrip(session: session, machine: machine)
                } else {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        Text(liveEnabled ? String(localized: "No credentials") : String(localized: "Live status paused"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 9)
                        Spacer(minLength: 0)
                        Divider().opacity(0.4).padding(.horizontal, 9)
                        HStack {
                            Text(store.machineRedacted != .none ? "••••••" : machine.remoteAddress)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.tertiary)
                            Spacer(minLength: 2)
                            if liveEnabled {
                                Button("Edit") { actions.edit(machine.id) }
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: cardShape)
        .overlay {
            if isSelected {
                cardShape.strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5)
            } else {
                cardShape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.5)
            }
        }
        .contentShape(cardShape)
        .onTapGesture(perform: onOpenDetail)
        .contextMenu { ServerMenuItems(machine: machine.id) }
    }

    private struct CompactLiveStrip: View {
        @ObservedObject var session: MonitorSession
        let machine: RDMachine
        @Environment(\.serverActions) private var actions

        var body: some View {
            if session.phase == .connected, session.status.hasData {
                let status = session.status
                let cpu = Double(status.processor.summary.sumUsed)
                let mem = status.memoryUsedPercent
                let disk = status.primaryDiskUsedPercent
                let up = Double(status.physicalTransmitPerSecond)
                let down = Double(status.physicalReceivePerSecond)
                let load1 = Double(status.system.load1)
                let loadRatio = load1 / Double(max(1, status.cores))
                let loadTint: Color = loadRatio >= 1.0 ? .red : (loadRatio >= 0.75 ? .orange : .secondary)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        miniBar("CPU", cpu, base: .rxAccent)
                        miniBar("MEM", mem, base: .rxSeries2)
                        miniBar("DSK", disk, base: .purple)
                    }
                    .padding(.horizontal, 9)
                    .padding(.bottom, 7)

                    Spacer(minLength: 0)

                    Divider().opacity(0.4).padding(.horizontal, 9)

                    HStack(spacing: 4) {
                        Text("↑\(ShortBytes.string(up)) ↓\(ShortBytes.string(down))")
                            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                        Spacer(minLength: 2)
                        Text(String(format: "%.2f", load1))
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(loadTint)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if case let .failed(reason) = session.phase {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                        Text(reason)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(.horizontal, 9)

                    Spacer(minLength: 0)

                    Divider().opacity(0.4).padding(.horizontal, 9)

                    HStack {
                        Text("Offline")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.red)
                        Spacer()
                        Button("Edit") { actions.edit(machine.id) }
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        ForEach(0 ..< 3, id: \.self) { _ in
                            Capsule().fill(Color.primary.opacity(0.08)).frame(height: 4)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.top, 8)

                    Spacer(minLength: 0)

                    Divider().opacity(0.4).padding(.horizontal, 9)

                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Connecting…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }

        private func miniBar(_ label: String, _ percent: Double, base: Color) -> some View {
            let p = max(0, min(1, percent / 100))
            return VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 1) {
                    Text(label)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 1)
                    Text("\(Int(percent.rounded()))%")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                }
                UsageBar(fraction: p, color: rxUsageColor(percent, base: base), height: 4.5)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct MobileHealthRail: View {
    let session: MonitorSession?

    var body: some View {
        if let session {
            Observed(session: session)
        } else {
            Capsule()
                .fill(Color.secondary.opacity(0.30))
                .frame(width: 3)
        }
    }

    private struct Observed: View {
        @ObservedObject var session: MonitorSession

        var body: some View {
            let color: Color = switch session.phase {
            case .connected: session.status.hasData ? .rxSuccess : .orange
            case .connecting: .orange
            case .failed, .closed: .red
            }
            Capsule()
                .fill(color.opacity(0.85))
                .frame(width: 3)
        }
    }
}

// MARK: - Unified Pro Table List Style

private struct MobileServerListTableCard: View {
    let machines: [RDMachine]
    @ObservedObject var live: LiveStatusCenter
    let selectedMachine: RDMachine.ID?
    let isWide: Bool
    let zoomNamespace: Namespace.ID
    let onOpenDetail: (RDMachine.ID) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var containerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    var body: some View {
        let headerBg: Color = Color(uiColor: .tertiarySystemGroupedBackground).opacity(0.85)
        return VStack(spacing: 0) {
            if isWide {
                HStack(spacing: 12) {
                    Text(String(localized: "Server"))
                        .frame(minWidth: 185, maxWidth: 240, alignment: .leading)
                    HStack(spacing: 12) {
                        Text(String(localized: "CPU")).frame(width: 78, alignment: .leading)
                        Text(String(localized: "Memory")).frame(width: 78, alignment: .leading)
                        Text(String(localized: "Disk")).frame(width: 78, alignment: .leading)
                        Text(String(localized: "Network")).frame(minWidth: 74, alignment: .trailing)
                    }
                    .frame(maxWidth: .infinity)
                    Spacer().frame(width: 30)
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(headerBg)

                Divider().opacity(colorScheme == .dark ? 0.5 : 0.45)
            }

            LazyVStack(spacing: 0) {
                ForEach(Array(machines.enumerated()), id: \.element.id) { index, machine in
                    ServerListRowCard(
                        machine: machine,
                        session: live.session(for: machine.id),
                        liveEnabled: live.isEnabled,
                        isSelected: selectedMachine == machine.id,
                        isWide: isWide,
                        onOpenDetail: { onOpenDetail(machine.id) }
                    )
                    .appleZoomSource(id: machine.id, in: zoomNamespace, cornerRadius: 12)

                    if index < machines.count - 1 {
                        Divider()
                            .opacity(colorScheme == .dark ? 0.5 : 0.45)
                            .padding(.leading, 24)
                    }
                }
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: containerShape)
        .clipShape(containerShape)
        .overlay(
            containerShape.strokeBorder(
                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                lineWidth: 0.5
            )
        )
        .shadow(color: colorScheme == .dark ? .clear : Color.black.opacity(0.03), radius: 4, x: 0, y: 1)
    }
}

private struct ServerListRowCard: View {
    let machine: RDMachine
    let session: MonitorSession?
    let liveEnabled: Bool
    let isSelected: Bool
    let isWide: Bool
    let onOpenDetail: () -> Void

    @EnvironmentObject private var store: TamioStore
    @Environment(\.serverActions) private var actions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let rowBg: Color = isSelected ? Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.10) : Color.clear

        return HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 8) {
                MobileHealthRail(session: session)
                    .frame(height: 28)
                if let flag = machine.countryFlag {
                    Text(flag).font(.callout).fixedSize().accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    RedactableText(machine.name, redacted: store.machineRedacted == .all)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    CardSubtitle(machine: machine, session: session)
                }
            }
            .frame(minWidth: isWide ? 185 : 112, maxWidth: isWide ? 240 : .infinity, alignment: .leading)

            if isWide {
                Spacer(minLength: 4)
            }

            if let session {
                ListLiveColumns(session: session, isWide: isWide)
            } else {
                Text(liveEnabled ? String(localized: "No credentials") : String(localized: "Live status paused"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: isWide ? .infinity : nil, alignment: .leading)
            }

            Button {
                actions.openTerminal(machine.id)
            } label: {
                Image(systemName: "terminal")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 30, height: 30)
                    .background(
                        Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Terminal")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 58)
        .background(rowBg, in: Rectangle())
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpenDetail)
        .contextMenu { ServerMenuItems(machine: machine.id) }
    }

    private struct ListLiveColumns: View {
        @ObservedObject var session: MonitorSession
        let isWide: Bool

        var body: some View {
            if session.phase == .connected, session.status.hasData {
                let status = session.status
                let cpu = Double(status.processor.summary.sumUsed)
                let mem = status.memoryUsedPercent
                let disk = status.primaryDiskUsedPercent
                let up = Double(status.physicalTransmitPerSecond)
                let down = Double(status.physicalReceivePerSecond)

                if isWide {
                    HStack(spacing: 12) {
                        listMetric(cpu, base: .rxAccent, sub: "\(status.cores)c")
                        listMetric(mem, base: .rxSeries2, sub: status.memory.memTotal > 0 ? ShortBytes.string(status.memoryUsedKB * 1000) : nil)
                        listMetric(disk, base: .purple, sub: nil)
                        VStack(alignment: .trailing, spacing: 2) {
                            HStack(spacing: 2) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(up > 0 ? Color.rxSeries2 : Color.secondary.opacity(0.45))
                                Text("\(ShortBytes.string(up))/s")
                            }
                            .foregroundStyle(up > 0 ? .primary : .secondary)
                            HStack(spacing: 2) {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(down > 0 ? Color.rxAccent : Color.secondary.opacity(0.45))
                                Text("\(ShortBytes.string(down))/s")
                            }
                            .foregroundStyle(down > 0 ? .primary : .secondary)
                        }
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .frame(minWidth: 74, alignment: .trailing)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 7) {
                        compactStat("CPU", cpu, base: .rxAccent)
                        compactStat("MEM", mem, base: .rxSeries2)
                        compactStat("DSK", disk, base: .purple)
                    }
                }
            } else if case .failed = session.phase {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                    Text("Offline")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.red.opacity(0.09), in: Capsule())
                .frame(maxWidth: isWide ? .infinity : nil, alignment: .leading)
            } else {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    if isWide {
                        Text("Connecting…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: isWide ? .infinity : nil, alignment: .leading)
            }
        }

        private func listMetric(_ percent: Double, base: Color, sub: String?) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) {
                    Text("\(Int(percent.rounded()))%")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Spacer(minLength: 2)
                    if let sub {
                        Text(sub)
                            .font(.system(size: 9).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                UsageBar(fraction: max(0, min(1, percent / 100)), color: rxUsageColor(percent, base: base), height: 4.5)
            }
            .frame(width: 78)
        }

        private func compactStat(_ label: String, _ percent: Double, base: Color) -> some View {
            VStack(alignment: .trailing, spacing: 2) {
                Text(label)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                Text("\(Int(percent.rounded()))%")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(rxUsageColor(percent, base: .primary))
                    .contentTransition(.numericText())
                UsageBar(fraction: max(0, min(1, percent / 100)), color: rxUsageColor(percent, base: base), height: 3)
                    .frame(width: 32)
            }
            .frame(minWidth: 34, alignment: .trailing)
        }
    }
}
