//
//  TamioSessionAttributes.swift
//  TamioMobile & TamioMobileWidgets
//
//  Shared ActivityKit attributes for Dynamic Island and Lock Screen status
//  across active SSH, Ghost Remote, and AI Assistant runs.
//

import ActivityKit
import Foundation

struct TamioSessionAttributes: ActivityAttributes {
    enum ActivityMode: String, Codable, Hashable, Sendable {
        case ssh
        case ghostRemote
        case aiAssistant
    }

    enum AIPhase: String, Codable, Hashable, Sendable {
        case thinking
        case runningTool
        case awaitingApproval
        case responding
        case completed
        case failed
    }

    struct ContentState: Codable, Hashable, Sendable {
        var mode: ActivityMode
        var activeCount: Int
        var primaryHost: String
        var countryFlag: String
        var endpoint: String
        var detail: String
        var primarySessionID: String
        var isGhostRemote: Bool
        var cpuPercent: Int?
        var memPercent: Int?

        // AI Assistant live status fields (populated when `mode == .aiAssistant`).
        var aiPhase: AIPhase?
        var aiStepCount: Int?
        var aiModelName: String?
        var aiTargetHosts: String?
        var aiCommandPreview: String?
        var aiStartedAt: Date?
        var backgroundSessionCount: Int

        init(
            mode: ActivityMode = .ssh,
            activeCount: Int,
            primaryHost: String,
            countryFlag: String,
            endpoint: String,
            detail: String,
            primarySessionID: String,
            isGhostRemote: Bool,
            cpuPercent: Int? = nil,
            memPercent: Int? = nil,
            aiPhase: AIPhase? = nil,
            aiStepCount: Int? = nil,
            aiModelName: String? = nil,
            aiTargetHosts: String? = nil,
            aiCommandPreview: String? = nil,
            aiStartedAt: Date? = nil,
            backgroundSessionCount: Int = 0
        ) {
            self.mode = mode
            self.activeCount = activeCount
            self.primaryHost = primaryHost
            self.countryFlag = countryFlag
            self.endpoint = endpoint
            self.detail = detail
            self.primarySessionID = primarySessionID
            self.isGhostRemote = isGhostRemote
            self.cpuPercent = cpuPercent
            self.memPercent = memPercent
            self.aiPhase = aiPhase
            self.aiStepCount = aiStepCount
            self.aiModelName = aiModelName
            self.aiTargetHosts = aiTargetHosts
            self.aiCommandPreview = aiCommandPreview
            self.aiStartedAt = aiStartedAt
            self.backgroundSessionCount = backgroundSessionCount
        }
    }

    var startedAt: Date
}
