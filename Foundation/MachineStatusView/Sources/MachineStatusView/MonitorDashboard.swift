//
//  MonitorDashboard.swift
//  MachineStatusView
//

import MachineStatus
import SwiftUI
import TamioDesign
import TamioModule

/// The monitor's card grid. Two columns when there is room (Load, Processor,
/// Memory, Disks on the left; Receive and Transmit, Network, Graphics on the right),
/// one otherwise.
public struct MonitorDashboard: View {
    @ObservedObject var session: MonitorSession

    public init(session: MonitorSession) {
        self.session = session
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: RX.Space.s4) {
                leftColumn
                rightColumn
            }
            .frame(minWidth: 760)
            VStack(spacing: RX.Space.s4) {
                leftColumn
                rightColumn
            }
        }
    }

    var leftColumn: some View {
        VStack(spacing: RX.Space.s4) {
            // The cards arrive one after another, across both columns.
            SystemCard(session: session).rxRise(0)
            ProcessorCard(session: session).rxRise(2)
            MemoryCard(session: session).rxRise(4)
            DiskCard(session: session).rxRise(6)
        }
        .frame(maxWidth: .infinity)
    }

    var rightColumn: some View {
        VStack(spacing: RX.Space.s4) {
            HStack(spacing: RX.Space.s4) {
                ThroughputCard(session: session, direction: .receive)
                ThroughputCard(session: session, direction: .transmit)
            }
            .rxRise(1)
            NetworkCard(session: session).rxRise(3)
            GraphicsCard(session: session).rxRise(5)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Hostname, OS, Uptime and Address under the page title.
public struct MonitorFacts: View {
    @ObservedObject var session: MonitorSession
    let redactAddress: Bool

    public init(session: MonitorSession, redactAddress: Bool = false) {
        self.session = session
        self.redactAddress = redactAddress
    }

    public var body: some View {
        let system = session.status.system
        FactsRow([
            .init("Hostname", value: system.hostname.isEmpty ? "—" : system.hostname),
            .init("OS", value: system.releaseName.isEmpty ? "—" : system.releaseName),
            .init("Uptime", value: RXFormat.duration(system.uptimeSec)),
            .init("Address", value: session.machine.remoteAddress, monospaced: true, redacted: redactAddress),
        ])
        .padding(.horizontal, RX.Space.s4)
        .padding(.vertical, RX.Space.s3)
        .background(RXCardBackground(radius: RX.Radius.lg))
    }
}

/// What a monitor shows before its first reading or after it fails.
public struct MonitorPlaceholder: View {
    @ObservedObject var session: MonitorSession
    let retry: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wavePulse = false

    public init(session: MonitorSession, retry: (() -> Void)? = nil) {
        self.session = session
        self.retry = retry
    }

    public var body: some View {
        Group {
            switch session.phase {
            case let .failed(message):
                EmptyStateView(
                    "Can't connect",
                    systemImage: "exclamationmark.triangle",
                    message: "\(message)",
                    actionTitle: retry == nil ? nil : "Try Again",
                    action: retry
                )
            case .closed:
                EmptyStateView("Monitor closed", systemImage: "waveform.path.ecg")
            default:
                VStack(spacing: RX.Space.s3) {
                    ZStack {
                        if !reduceMotion {
                            Circle()
                                .stroke(Color.rxAccent.opacity(0.35), lineWidth: 2)
                                .frame(width: 48, height: 48)
                                .scaleEffect(wavePulse ? 1.45 : 0.85)
                                .opacity(wavePulse ? 0 : 0.85)
                                .onAppear {
                                    withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                                        wavePulse = true
                                    }
                                }
                                .onDisappear { wavePulse = false }
                        }
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.rxAccent)
                            .frame(width: 44, height: 44)
                            .background(Color.rxAccent.opacity(0.14), in: Circle())
                    }
                    Text("Connecting…")
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                    Text("Establishing SSH telemetry stream…")
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            }
        }
        .rxCard()
    }
}
