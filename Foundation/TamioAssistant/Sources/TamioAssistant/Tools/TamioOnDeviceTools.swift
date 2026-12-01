//
//  TamioOnDeviceTools.swift
//  TamioAssistant
//
//  Native Apple Intelligence `FoundationModels.Tool` adapters backed by Tamio's
//  server store and MCP engine.
//

import AssistantKit
import Foundation
import TamioModule

#if canImport(FoundationModels)
import FoundationModels

@available(macOS 26.0, iOS 26.0, *)
enum TamioOnDeviceTools {
    @MainActor
    static func makeTools() -> [any FoundationModels.Tool] {
        [
            ListHostsOnDeviceTool(),
            GetMetricsOnDeviceTool(),
            RunCommandOnDeviceTool(),
        ]
    }
}

@available(macOS 26.0, iOS 26.0, *)
private struct ListHostsOnDeviceTool: Tool {
    let name = "list_hosts"
    let description = "List saved SSH servers (name, address, port, group, tags). Never returns passwords or private keys."

    @Generable
    struct Arguments {
        @Guide(description: "Optional group name filter.")
        var group: String?
    }

    func call(arguments: Arguments) async throws -> String {
        var args: [String: JSONValue] = [:]
        if let g = arguments.group, !g.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args["group"] = .string(g)
        }
        let reply = await AgentServer.shared.invokeTool(
            "list_hosts",
            arguments: .object(args),
            client: "Tamio AI (On-Device)"
        )
        return String(reply.text.prefix(4000))
    }
}

@available(macOS 26.0, iOS 26.0, *)
private struct GetMetricsOnDeviceTool: Tool {
    let name = "get_metrics"
    let description = "Fetch live CPU, memory, disk, load, and network metrics for saved servers."

    @Generable
    struct Arguments {
        @Guide(description: "Comma-separated server names, or empty for all servers.")
        var hostsCSV: String?
    }

    func call(arguments: Arguments) async throws -> String {
        var args: [String: JSONValue] = [:]
        if let csv = arguments.hostsCSV, !csv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let names = csv
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !names.isEmpty { args["hosts"] = .array(names.map { .string($0) }) }
        }
        let reply = await AgentServer.shared.invokeTool(
            "get_metrics",
            arguments: .object(args),
            client: "Tamio AI (On-Device)"
        )
        return String(reply.text.prefix(4000))
    }
}

@available(macOS 26.0, iOS 26.0, *)
private struct RunCommandOnDeviceTool: Tool {
    let name = "run_command"
    let description = "Run a shell command in parallel on one or more servers after the user approves."

    @Generable
    struct Arguments {
        @Guide(description: "Shell command to run.")
        var command: String
        @Guide(description: "Comma-separated server names, or 'all' for every server.")
        var targets: String
        @Guide(description: "Short task title for server history, e.g. 'Check disk space'.")
        var task: String
    }

    func call(arguments: Arguments) async throws -> String {
        let trimmedTargets = arguments.targets.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetSpec: JSONValue
        if trimmedTargets.lowercased() == "all" || trimmedTargets.isEmpty {
            targetSpec = ["all": .bool(true)]
        } else {
            let names = trimmedTargets
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            targetSpec = ["hosts": .array(names.map { .string($0) })]
        }
        let payload: JSONValue = [
            "targets": targetSpec,
            "command": .string(arguments.command),
            "task": .string(arguments.task.isEmpty ? "AI Assistant" : arguments.task),
        ]
        let reply = await AssistantTaskContext.$toolReason.withValue(arguments.task) {
            await AgentServer.shared.invokeTool(
                "run_command",
                arguments: payload,
                client: "Tamio AI (On-Device)"
            )
        }
        return String(reply.text.prefix(4000))
    }
}
#endif
