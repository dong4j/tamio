//
//  TamioAssistantCompat.swift
//  TamioAssistant
//
//  Re-exports standalone `AssistantKit` and bridges Tamio-specific SSH/Fleet
//  domain types, JSONValue conversions, risk levels, and legacy aliases.
//

@_exported import AssistantKit
import Foundation
import TamioModule

// MARK: - Backward-Compatible Type Aliases

public typealias ServerAssistant = AssistantManager
public typealias MacServerAssistant = AssistantManager
public typealias ConversationSession = AssistantSession
public typealias RewriteAction = AssistantRewriteAction
public typealias ServerOpsSkill = AssistantSkill
public typealias ServerOpsSkillStore = AssistantSkillStore
public typealias ServerSkillMDParser = SkillMDParser

// MARK: - Tool Groups

public nonisolated enum AssistantToolGroup: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case observation
    case remoteShell
    case fleetManagement
    case skills

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .observation: String(localized: "Hosts & Metrics")
        case .remoteShell: String(localized: "Remote Commands")
        case .fleetManagement: String(localized: "Fleet Management")
        case .skills: String(localized: "Ops Skills")
        }
    }

    public var subtitle: String {
        switch self {
        case .observation: String(localized: "Read-only server inventory, live status & metrics")
        case .remoteShell: String(localized: "Approval-gated shell commands, background jobs & snippets")
        case .fleetManagement: String(localized: "Add/edit servers, SSH keys, snippets & port forwards")
        case .skills: String(localized: "Load built-in and custom server operations runbooks")
        }
    }

    public var systemImage: String {
        switch self {
        case .observation: "gauge.with.dots.needle.67percent"
        case .remoteShell: "terminal"
        case .fleetManagement: "server.rack"
        case .skills: "wand.and.stars"
        }
    }

    public var isReadOnly: Bool {
        switch self {
        case .observation, .skills: true
        case .remoteShell, .fleetManagement: false
        }
    }

    public var descriptor: AssistantToolGroupDescriptor {
        AssistantToolGroupDescriptor(
            id: rawValue,
            displayName: displayName,
            subtitle: subtitle,
            systemImage: systemImage,
            isReadOnly: isReadOnly
        )
    }
}

// MARK: - Server Target Scope

public nonisolated enum AssistantTargetScope: Codable, Equatable, Hashable, Sendable {
    case all
    case group(String)
    case hosts(Set<RDMachine.ID>)

    public var isFiltered: Bool {
        switch self {
        case .all: false
        case .group, .hosts: true
        }
    }

    public func encodedJSONValue() -> AssistantJSONValue {
        guard let data = try? JSONEncoder().encode(self),
              let val = try? JSONDecoder().decode(AssistantJSONValue.self, from: data)
        else {
            return .object(["all": .object([:])])
        }
        return val
    }

    public static func decode(from value: AssistantJSONValue?) -> AssistantTargetScope {
        guard let value,
              let data = try? JSONEncoder().encode(value),
              let scope = try? JSONDecoder().decode(AssistantTargetScope.self, from: data)
        else {
            return .all
        }
        return scope
    }
}

// MARK: - Model Compatibility Extensions

public nonisolated extension AssistantConversation {
    var targetScope: AssistantTargetScope {
        get { AssistantTargetScope.decode(from: customMetadata["targetScope"]) }
        set {
            if newValue == .all {
                customMetadata.removeValue(forKey: "targetScope")
            } else {
                customMetadata["targetScope"] = newValue.encodedJSONValue()
            }
        }
    }
}

public nonisolated extension AssistantToolExecution {
    var targetHosts: [String] {
        get { targets }
        set { targets = newValue }
    }

    init(
        callID: String,
        toolName: String,
        argumentsJSON: String,
        rawArgumentsJSON: String? = nil,
        reason: String? = nil,
        output: String = "",
        isError: Bool = false,
        status: AssistantToolExecutionStatus? = nil,
        targetHosts: [String],
        durationMs: Int = 0,
        turnGroupID: UUID? = nil
    ) {
        self.init(
            callID: callID,
            toolName: toolName,
            argumentsJSON: argumentsJSON,
            rawArgumentsJSON: rawArgumentsJSON,
            reason: reason,
            output: output,
            isError: isError,
            status: status,
            targets: targetHosts,
            durationMs: durationMs,
            turnGroupID: turnGroupID
        )
    }
}

public nonisolated extension AssistantApprovalRequest {
    var hosts: [String] { targets }

    init(
        id: UUID = UUID(),
        conversationID: UUID,
        client: String,
        toolName: String,
        title: String,
        icon: String = "wrench.and.screwdriver",
        source: String? = nil,
        reason: String? = nil,
        task: String? = nil,
        detail: String,
        argumentsJSON: String = "{}",
        argumentOrder: [String] = [],
        hosts: [String] = [],
        risk: CommandRiskAssessment,
        allowsOneHourTrust: Bool = true,
        createdAt: Date = Date()
    ) {
        self.init(
            id: id,
            conversationID: conversationID,
            client: client,
            toolName: toolName,
            title: title,
            icon: icon,
            source: source,
            reason: reason,
            task: task,
            detail: detail,
            argumentsJSON: argumentsJSON,
            argumentOrder: argumentOrder,
            targets: hosts,
            risk: risk.asAssistantRiskAssessment,
            allowsOneHourTrust: allowsOneHourTrust,
            createdAt: createdAt
        )
    }
}

public nonisolated extension AssistantToolOutput {
    init(text: String, isError: Bool = false, targetHosts: [String]) {
        self.init(text: text, isError: isError, targets: targetHosts)
    }
}

public nonisolated extension AssistantActivitySummary {
    typealias SSHOperation = Operation
    var sshOperations: [Operation] { operations }
}

public nonisolated extension AssistantActivitySummary.Operation {
    var hosts: [String] { targets }
    var sudo: Bool { elevated }
    var isShellCommand: Bool { isProminentOperation || Self.sshToolNames.contains(toolName) }
    static var sshToolNames: Set<String> { TamioAssistantConfig.sshToolNames }
}

@MainActor
public extension AssistantSession {
    var activeSSHOperation: AssistantActivitySummary.Operation? {
        activeOperation
    }

    func recentSSHOperations(limit: Int = 6) -> [AssistantActivitySummary.Operation] {
        recentOperations(limit: limit)
    }
}

// MARK: - Singleton Store Accessors for Tamio App & Backups

@MainActor
public extension AIProviderStore {
    static var shared: AIProviderStore {
        ServerAssistant.shared.providerStore
    }
}

@MainActor
public extension AssistantSkillStore {
    static var shared: AssistantSkillStore {
        ServerAssistant.shared.skillStore
    }
}

// MARK: - JSONValue & Risk Assessment Bridges

public nonisolated extension JSONValue {
    var asAssistantJSONValue: AssistantJSONValue {
        switch self {
        case .null: .null
        case let .bool(v): .bool(v)
        case let .number(v): .number(v)
        case let .string(v): .string(v)
        case let .array(arr): .array(arr.map(\.asAssistantJSONValue))
        case let .object(dict): .object(dict.mapValues(\.asAssistantJSONValue))
        }
    }
}

public nonisolated extension AssistantJSONValue {
    var asTamioJSONValue: JSONValue {
        switch self {
        case .null: .null
        case let .bool(v): .bool(v)
        case let .number(v): .number(v)
        case let .string(v): .string(v)
        case let .array(arr): .array(arr.map(\.asTamioJSONValue))
        case let .object(dict): .object(dict.mapValues(\.asTamioJSONValue))
        }
    }
}

public nonisolated extension CommandRiskAssessment {
    var asAssistantRiskAssessment: AssistantRiskAssessment {
        let mappedLevel: AssistantRiskLevel = switch level {
        case .readOnly: .readOnly
        case .modify: .modify
        case .destructive: .destructive
        }
        return AssistantRiskAssessment(level: mappedLevel, reasons: reasons)
    }
}
