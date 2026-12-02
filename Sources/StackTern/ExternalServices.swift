import CloudCore
import Foundation
import SwiftUI

extension ServiceKind {
    var title: String {
        switch self {
        case .github: return "GitHub"
        case .neon: return "Neon"
        case .upstash: return "Upstash Redis"
        case .custom: return "自定义 API"
        }
    }

    var symbol: String {
        switch self {
        case .github: return "point.3.connected.trianglepath.dotted"
        case .neon: return "cylinder.split.1x2"
        case .upstash: return "square.3.layers.3d"
        case .custom: return "curlybraces"
        }
    }

    var browserProvider: LoginProvider? {
        switch self { case .neon: return .neon; case .upstash: return .upstash; case .custom, .github: return nil }
    }

    var resourceTitle: String {
        switch self {
        case .github: return "仓库"
        case .neon: return "项目"
        case .upstash: return "数据库"
        case .custom: return "条目"
        }
    }
}

struct ServiceProfile: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    let kind: ServiceKind
    var browserAuthorized: Bool? = nil
}

struct ServiceSnapshot {
    var resources: [ServiceResource] = []
    var error: String?
    var loading = false
    var updated: Date?
}

struct ServiceCredentials {
    var read: (String) throws -> Data
    var write: (String, Data) throws -> Void
    var remove: (String) throws -> Void

    static let keychain = ServiceCredentials(
        read: { try Tokens.data($0, service: "local.edgedesk.services") },
        write: { try Tokens.save($1, for: $0, service: "local.edgedesk.services") },
        remove: { try Tokens.remove($0, service: "local.edgedesk.services") }
    )
}

private struct ServiceAccess: Codable {
    var config: ServiceConfig
    var apiKey: String
    var grant: CloudGrant? = nil
    var githubLogin: String? = nil
}

struct ServiceFormError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

@MainActor
final class ExternalServices: ObservableObject {
    typealias Loader = (ServiceKind, ServiceConfig, String) async throws -> [ServiceResource]
    @Published private(set) var profiles: [ServiceProfile]
    @Published private(set) var snapshots: [String: ServiceSnapshot] = [:]
    @Published private var selection: [String: String]
    private let defaults: UserDefaults
    private let credentials: ServiceCredentials
    private let loadBrowser: Loader
    private let githubToken: (String) async throws -> String
    private let githubRun: (ServiceResource, String) async throws -> GitHubWorkflowRun?
    private let githubIdentity: (String) async throws -> String
    @Published private var githubRevisions: [String: Int] = [:]
    private let renew: (CloudGrant) async throws -> CloudGrant
    private var pendingGrants: [String: CloudGrant] = [:]
    private let load: Loader
    private var requests: [String: Task<Void, Never>] = [:]
    private var saving = Set<String>()

    init(defaults: UserDefaults = .standard, credentials: ServiceCredentials = .keychain,
         loadBrowser: @escaping Loader = { kind, config, token in
             switch kind {
             case .neon: return try await ServiceCatalog().neonBrowserProjects(organizationID: config.organizationID, token: token)
             case .upstash: return try await ServiceCatalog().upstashBrowserDatabases(token: token)
             case .custom, .github: throw ServiceFormError("此服务使用 API 凭据连接。")
             }
         },
         githubToken: @escaping (String) async throws -> String = { try await GitHubCLI().token(for: $0) },
         githubRun: @escaping (ServiceResource, String) async throws -> GitHubWorkflowRun? = { row, key in
             try await ServiceCatalog().githubLatestRun(repository: row.name, repositoryID: row.id, apiKey: key)
         },
         githubIdentity: @escaping (String) async throws -> String = { try await ServiceCatalog().githubAuthenticatedLogin(apiKey: $0) },
         renew: @escaping (CloudGrant) async throws -> CloudGrant = { try await CloudLogin(provider: $0.provider ?? .cloudflare).refresh($0) },
         load: @escaping Loader = { try await ServiceCatalog().resources(kind: $0, config: $1, apiKey: $2) }) {
        self.defaults = defaults
        self.credentials = credentials
        self.load = load
        self.loadBrowser = loadBrowser
        self.renew = renew
        self.githubRun = githubRun
        self.githubToken = githubToken
        self.githubIdentity = githubIdentity
        profiles = defaults.data(forKey: "serviceProfiles").flatMap { try? JSONDecoder().decode([ServiceProfile].self, from: $0) } ?? []
        selection = defaults.dictionary(forKey: "currentServiceAccounts") as? [String: String] ?? [:]
    }

    func current(_ kind: ServiceKind) -> ServiceProfile? {
        let candidates = profiles.filter { $0.kind == kind }
        return candidates.first { $0.id == selection[kind.rawValue] } ?? candidates.first
    }

    func select(_ profile: ServiceProfile) {
        guard profiles.contains(where: { $0.id == profile.id && $0.kind == profile.kind }) else { return }
        selection[profile.kind.rawValue] = profile.id
        defaults.set(selection, forKey: "currentServiceAccounts")
    }

    private func access(_ id: String) throws -> ServiceAccess {
        try JSONDecoder().decode(ServiceAccess.self, from: credentials.read(id))
    }

    func editingConfig(_ profile: ServiceProfile) throws -> (config: ServiceConfig, hasKey: Bool, githubLogin: String?) {
        let access = try access(profile.id)
        return (access.config, !access.apiKey.isEmpty, access.githubLogin)
    }

    private func browserRows(_ profile: ServiceProfile, saved: ServiceAccess, grant: CloudGrant) async throws -> [ServiceResource] {
        var current = pendingGrants[profile.id] ?? grant
        if current.expiresAt.timeIntervalSinceNow <= 60 {
            current = try await renew(current)
            try Task.checkCancellation()
            pendingGrants[profile.id] = current
        }
        if pendingGrants[profile.id] != nil {
            var renewed = saved
            renewed.grant = current
            try credentials.write(profile.id, JSONEncoder().encode(renewed))
            pendingGrants[profile.id] = nil
        }
        return try await loadBrowser(profile.kind, saved.config, current.accessToken)
    }

    func refresh(_ id: String) async {
        guard let profile = profiles.first(where: { $0.id == id }) else { return }
        if let running = requests[id] { await running.value; return }
        snapshots[id, default: ServiceSnapshot()].loading = true
        let request = Task { @MainActor in
            do {
                let saved = try access(id)
                let rows: [ServiceResource]
                if let grant = saved.grant {
                    guard let provider = profile.kind.browserProvider, grant.provider == provider else { throw ServiceFormError("授权服务不匹配。") }
                    rows = try await browserRows(profile, saved: saved, grant: grant)
                } else {
                    let token = try await token(for: saved)
                    rows = try await load(profile.kind, saved.config, token)
                }
                guard !Task.isCancelled else { return }
                snapshots[id] = ServiceSnapshot(resources: rows, updated: Date())
            } catch {
                guard !Task.isCancelled else { return }
                snapshots[id, default: ServiceSnapshot()].error = error.localizedDescription
                snapshots[id]?.loading = false
            }
            requests[id] = nil
        }
        requests[id] = request
        await request.value
    }

    private func verifiedGitHubToken(for login: String) async throws -> String {
        let key = try await githubToken(login)
        guard try await githubIdentity(key).caseInsensitiveCompare(login) == .orderedSame else {
            throw ServiceFormError("GitHub 返回的账号与所选账号不同，请重新登录。")
        }
        return key
    }

    private func token(for saved: ServiceAccess) async throws -> String {
        if let login = saved.githubLogin { return try await verifiedGitHubToken(for: login) }
        return saved.apiKey
    }

    func githubAccessRevision(for connectionID: String) -> Int { githubRevisions[connectionID, default: 0] }

    func latestGitHubRun(for connectionID: String, repository: ServiceResource) async throws -> GitHubWorkflowRun? {
        guard profiles.contains(where: { $0.id == connectionID && $0.kind == .github }),
              snapshots[connectionID]?.resources.contains(where: { $0.id == repository.id && $0.name == repository.name }) == true else {
            throw ServiceFormError("仓库不在此连接的清单中，请刷新。")
        }
        let revision = githubAccessRevision(for: connectionID)
        let key = try await token(for: access(connectionID))
        let run = try await githubRun(repository, key)
        guard githubAccessRevision(for: connectionID) == revision else { throw ServiceFormError("GitHub 连接已改变，请刷新。") }
        return run
    }

    /// An explicit empty string selects public access. Nil and whitespace-only edits retain the saved key.
    func save(existing: ServiceProfile?, name: String, kind: ServiceKind, config: ServiceConfig,
              replacementKey: String?, browserGrant: CloudGrant? = nil, githubLogin: String? = nil) async throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ServiceFormError("请输入连接名称。") }
        if let existing, existing.kind != kind || !profiles.contains(where: { $0.id == existing.id }) {
            throw ServiceFormError("此连接已改变，请重新打开编辑窗口。")
        }
        if let browserGrant {
            guard let provider = kind.browserProvider, browserGrant.provider == provider else { throw ServiceFormError("授权服务不匹配。") }
        }
        if githubLogin != nil && (kind != .github || browserGrant != nil) { throw ServiceFormError("GitHub 账号与服务类型不匹配。") }
        let profile = ServiceProfile(id: existing?.id ?? UUID().uuidString, name: title, kind: kind,
                                     browserAuthorized: browserGrant == nil && githubLogin == nil ? nil : true)
        guard saving.insert(profile.id).inserted else { throw ServiceFormError("正在保存此连接。") }
        defer { saving.remove(profile.id) }
        let key: String
        if let githubLogin {
            key = try await verifiedGitHubToken(for: githubLogin)
        } else if browserGrant != nil || (replacementKey == "" && kind == .custom) {
            key = ""
        } else if let replacement = replacementKey?.trimmingCharacters(in: .whitespacesAndNewlines), !replacement.isEmpty {
            key = replacement
        } else {
            guard let existing else { throw ServiceFormError("请输入 API Key。") }
            let saved = try access(existing.id)
            guard !saved.apiKey.isEmpty else { throw ServiceFormError("请输入 API Key。") }
            if kind == .custom, saved.config.endpoint != config.endpoint {
                throw ServiceFormError("接口地址已更改，请为新地址重新输入 Token，或选择公开访问。")
            }
            key = saved.apiKey
        }
        let resources: [ServiceResource]
        if let browserGrant {
            resources = try await loadBrowser(kind, config, browserGrant.accessToken)
        } else {
            resources = try await load(kind, config, key)
        }
        try Task.checkCancellation()
        var next = profiles.filter { $0.id != profile.id } + [profile]
        next.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let metadata = try JSONEncoder().encode(next)
        let encoded = try JSONEncoder().encode(ServiceAccess(config: config, apiKey: githubLogin == nil ? key : "", grant: browserGrant, githubLogin: githubLogin))
        try credentials.write(profile.id, encoded)
        defaults.set(metadata, forKey: "serviceProfiles")
        requests.removeValue(forKey: profile.id)?.cancel()
        pendingGrants[profile.id] = nil
        if profile.kind == .github { githubRevisions[profile.id, default: 0] += 1 }
        profiles = next
        snapshots[profile.id] = ServiceSnapshot(resources: resources, updated: Date())
        select(profile)
    }

    func remove(_ profile: ServiceProfile) throws {
        guard !saving.contains(profile.id) else { throw ServiceFormError("请等此连接完成保存后再移除。") }
        let next = profiles.filter { $0.id != profile.id }
        let metadata = try JSONEncoder().encode(next)
        try credentials.remove(profile.id)
        defaults.set(metadata, forKey: "serviceProfiles")
        requests.removeValue(forKey: profile.id)?.cancel()
        pendingGrants[profile.id] = nil
        snapshots.removeValue(forKey: profile.id)
        if profile.kind == .github { githubRevisions[profile.id, default: 0] += 1 }
        profiles = next
        if selection[profile.kind.rawValue] == profile.id {
            selection[profile.kind.rawValue] = next.first(where: { $0.kind == profile.kind })?.id
            defaults.set(selection, forKey: "currentServiceAccounts")
        }
    }
}
