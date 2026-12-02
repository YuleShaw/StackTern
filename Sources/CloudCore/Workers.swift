import Foundation

public struct WorkerScript: Decodable, Identifiable, Sendable, Hashable {
    public let name: String
    public let tag: String?
    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name = "id"
        case tag
    }
}

public enum WorkerBuildState: Equatable, Sendable {
    case queued, initializing, running, succeeded, failed, skipped, cancelled, terminated
    case unknown(String?)

    public var isActive: Bool {
        self == .queued || self == .initializing || self == .running
    }

    public var isFailure: Bool { self == .failed || self == .terminated }

    public var label: String {
        switch self {
        case .queued: return "排队中"
        case .initializing: return "准备中"
        case .running: return "构建中"
        case .succeeded: return "成功"
        case .failed: return "失败"
        case .skipped: return "已跳过"
        case .cancelled: return "已取消"
        case .terminated: return "异常终止"
        case .unknown(let value): return value.map { "未知（\($0)）" } ?? "结果待确认"
        }
    }
}

public struct WorkerBuild: Decodable, Equatable, Sendable {
    public struct Git: Decodable, Equatable, Sendable {
        public let branch: String?
        public let commit: String?
        public let message: String?
        public let trigger: String?

        enum CodingKeys: String, CodingKey {
            case branch
            case commit = "commit_hash"
            case message = "commit_message"
            case trigger = "build_trigger_source"
        }
    }

    public struct PullRequest: Decodable, Equatable, Sendable {
        public let url: String?
        enum CodingKeys: String, CodingKey { case url = "pull_request_url" }
    }

    public let id: String?
    public let status: String?
    public let outcome: String?
    public let createdOn: String?
    public let git: Git?
    public let pullRequest: PullRequest?

    enum CodingKeys: String, CodingKey {
        case status
        case id = "build_uuid"
        case outcome = "build_outcome"
        case createdOn = "created_on"
        case git = "build_trigger_metadata"
        case pullRequest = "pull_request"
    }

    public var state: WorkerBuildState {
        switch outcome {
        case "success": return .succeeded
        case "fail": return .failed
        case "cancelled": return .cancelled
        case "skipped": return .skipped
        case "terminated": return .terminated
        case let value?: return .unknown(value)
        case nil:
            switch status {
            case "queued": return .queued
            case "initializing": return .initializing
            case "running": return .running
            case "stopped": return .unknown(nil)
            default: return .unknown(status)
            }
        }
    }
}

public struct WorkerDeployment: Decodable, Sendable {
    public struct Version: Decodable, Sendable {
        public let id: String
        public let percentage: Double
        enum CodingKeys: String, CodingKey {
            case id = "version_id"
            case percentage
        }
    }

    public let id: String
    public let createdOn: String
    public let source: String?
    public let versions: [Version]

    enum CodingKeys: String, CodingKey {
        case id, source, versions
        case createdOn = "created_on"
    }
}

private struct LatestBuildsResponse: Decodable {
    let builds: [String: WorkerBuild?]
}

private struct DeploymentList: Decodable {
    let deployments: [WorkerDeployment]
}

public struct WorkerOverview: Sendable {
    public let scripts: [WorkerScript]
    public let buildsByTag: [String: WorkerBuild]
    public let issuesByName: [String: String]
}

public extension CFClient {
    func workerOverview() async throws -> WorkerOverview {
        let scripts: [WorkerScript] = try await get(["accounts", accountID, "workers", "scripts"])
        let tagged = scripts.filter { $0.tag?.isEmpty == false }
        var builds: [String: WorkerBuild] = [:]
        var issues: [String: String] = [:]
        for script in scripts where script.tag?.isEmpty != false {
            issues[script.name] = "Cloudflare 未返回 Worker tag，无法关联构建。"
        }

        // The latest-builds endpoint accepts at most 20 immutable script tags per request.
        for start in stride(from: 0, to: tagged.count, by: 20) {
            try Task.checkCancellation()
            let chunk = tagged[start..<min(start + 20, tagged.count)]
            let tags = chunk.compactMap(\.tag)
            do {
                let response: LatestBuildsResponse = try await get(
                    ["accounts", accountID, "builds", "builds", "latest"],
                    query: [URLQueryItem(name: "external_script_ids", value: tags.joined(separator: ","))]
                )
                for tag in tags {
                    if let build = response.builds[tag] ?? nil { builds[tag] = build }
                }
            } catch {
                try Task.checkCancellation()
                for script in chunk { issues[script.name] = error.localizedDescription }
            }
        }
        return WorkerOverview(scripts: scripts, buildsByTag: builds, issuesByName: issues)
    }

    func recentBuilds(tag: String) async throws -> [WorkerBuild] {
        try await get(
            ["accounts", accountID, "builds", "workers", tag, "builds"],
            query: [URLQueryItem(name: "page", value: "1"), URLQueryItem(name: "per_page", value: "20")]
        )
    }

    func activeDeployment(scriptName: String) async throws -> WorkerDeployment? {
        let response: DeploymentList = try await get(
            ["accounts", accountID, "workers", "scripts", scriptName, "deployments"],
            query: [URLQueryItem(name: "per_page", value: "1")]
        )
        return response.deployments.first
    }
}
