import CloudCore
import Foundation
import SwiftUI

extension ServiceKind {
    var title: String {
        switch self {
        case .router: return "ImmortalWrt"
        case .github: return "GitHub"
        case .neon: return "Neon"
        case .upstash: return "Upstash Redis"
        case .custom: return L10n.text("自定义 API")
        }
    }

    var symbol: String {
        switch self {
        case .router: return "wifi.router"
        case .github: return "point.3.connected.trianglepath.dotted"
        case .neon: return "cylinder.split.1x2"
        case .upstash: return "square.3.layers.3d"
        case .custom: return "curlybraces"
        }
    }

    var browserProvider: LoginProvider? {
        switch self { case .neon: return .neon; case .upstash: return .upstash; case .custom, .github, .router: return nil }
    }

    var resourceTitle: String {
        switch self {
        case .router: return L10n.text("设备资源")
        case .github: return L10n.text("仓库")
        case .neon: return L10n.text("项目")
        case .upstash: return L10n.text("数据库")
        case .custom: return L10n.text("条目")
        }
    }
}

struct ServiceProfile: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    let kind: ServiceKind
    var browserAuthorized: Bool? = nil
    var routerVerificationPending: Bool? = nil
}

struct ServiceSnapshot {
    var resources: [ServiceResource] = []
    var error: String?
    var loading = false
    var updated: Date?
    var refreshResult: DashboardRefresh = .pending

    func refreshed(with rows: [ServiceResource]) -> ServiceSnapshot {
        let change = DashboardRefresh(sameAsPrevious: updated.map { _ in sameResources(resources, rows) })
        return ServiceSnapshot(resources: rows, updated: Date(), refreshResult: change)
    }
}

struct ServiceCredentials {
    var read: (String) throws -> Data
    var write: (String, Data) throws -> Void
    var remove: (String) throws -> Void

    static let keychain = ServiceCredentials(
        read: { try Tokens.data($0, service: AppIdentity.keychain("services")) },
        write: { try Tokens.save($1, for: $0, service: AppIdentity.keychain("services")) },
        remove: { try Tokens.remove($0, service: AppIdentity.keychain("services")) }
    )
}

private struct ServiceAccess: Codable {
    var config: ServiceConfig
    var apiKey: String
    var grant: CloudGrant? = nil
    var githubLogin: String? = nil
    var controllerSecret: String? = nil
}

struct ServiceFormError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

@MainActor
final class ExternalServices: ObservableObject {
    typealias Loader = (ServiceKind, ServiceConfig, String) async throws -> [ServiceResource]
    @Published private(set) var profiles: [ServiceProfile]
    let profileReadError: String?
    @Published private(set) var snapshots: [String: ServiceSnapshot] = [:]
    @Published private var selection: [String: String]
    private let defaults: UserDefaults
    private let credentials: ServiceCredentials
    private let discoverNeon: (String, Bool) async throws -> [NeonOrganization]
    private let loadBrowser: Loader
    private let githubToken: (String) async throws -> String
    private let githubRun: (ServiceResource, String) async throws -> GitHubWorkflowRun?
    private let githubIdentity: (String) async throws -> String
    @Published private var githubRevisions: [String: Int] = [:]
    private let renew: (CloudGrant) async throws -> CloudGrant
    private var pendingGrants: [String: CloudGrant] = [:]
    typealias RouterLoader = (RouterConfiguration, String, String, Bool) async throws -> RouterSnapshot
    typealias RouterSelector = (RouterConfiguration, String, String, String, String) async throws -> RouterProxyGroup
    private let routerLoader: RouterLoader
    private let routerSelector: RouterSelector
    @Published private var routerSnapshots: [String: RouterSnapshot] = [:]
    @Published private var switchingRouters: [String: String] = [:]
    private var routerRevisions: [String: Int] = [:]
    private let load: Loader
    private var requests: [String: Task<Void, Never>] = [:]
    private var saving = Set<String>()

    init(defaults: UserDefaults = .standard, credentials: ServiceCredentials = .keychain,
         discoverNeon: @escaping (String, Bool) async throws -> [NeonOrganization] = {
             try await ServiceCatalog().neonOrganizations(token: $0, browser: $1)
         },
         loadBrowser: @escaping Loader = { kind, config, token in
             switch kind {
             case .neon: return try await ServiceCatalog().neonBrowserProjects(organizationID: config.organizationID, token: token)
             case .upstash: return try await ServiceCatalog().upstashBrowserDatabases(token: token)
             case .custom, .github, .router: throw ServiceFormError("此服务使用 API 凭据连接。")
             }
         },
         githubToken: @escaping (String) async throws -> String = { try await GitHubCLI().token(for: $0) },
         githubRun: @escaping (ServiceResource, String) async throws -> GitHubWorkflowRun? = { row, key in
             try await ServiceCatalog().githubLatestRun(repository: row.name, repositoryID: row.id, apiKey: key)
         },
         githubIdentity: @escaping (String) async throws -> String = { try await ServiceCatalog().githubAuthenticatedLogin(apiKey: $0) },
         renew: @escaping (CloudGrant) async throws -> CloudGrant = { try await CloudLogin(provider: $0.provider ?? .cloudflare).refresh($0) },
         routerLoader: @escaping RouterLoader = { config, password, secret, strict in
             try await RouterClient(configuration: config, password: password, controllerSecret: secret).snapshot(requireAllEndpoints: strict)
         },
         routerSelector: @escaping RouterSelector = { config, password, secret, group, node in
             try await RouterClient(configuration: config, password: password, controllerSecret: secret).select(group: group, node: node)
         },
         load: @escaping Loader = { try await ServiceCatalog().resources(kind: $0, config: $1, apiKey: $2) }) {
        self.defaults = defaults
        self.credentials = credentials
        self.routerLoader = routerLoader
        self.routerSelector = routerSelector
        self.load = load
        self.discoverNeon = discoverNeon
        self.loadBrowser = loadBrowser
        self.renew = renew
        self.githubRun = githubRun
        self.githubToken = githubToken
        self.githubIdentity = githubIdentity
        do {
            profiles = try AccountList.read([ServiceProfile].self, key: "serviceProfiles", defaults: defaults)
            profileReadError = nil
        } catch { profiles = []; profileReadError = error.localizedDescription }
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

    func editingConfig(_ profile: ServiceProfile) throws -> (config: ServiceConfig, hasKey: Bool, githubLogin: String?, hasControllerSecret: Bool) {
        let access = try access(profile.id)
        return (access.config, !access.apiKey.isEmpty, access.githubLogin, access.controllerSecret?.isEmpty == false)
    }

    func neonOrganizations(existing: ServiceProfile?, replacementKey: String?, grant: CloudGrant?) async throws -> [NeonOrganization] {
        if let existing, existing.kind != .neon { throw ServiceFormError("此连接不是 Neon 账号。") }
        let token: String
        if let grant {
            guard grant.provider == .neon else { throw ServiceFormError("授权服务不匹配。") }
            token = grant.accessToken
        } else if let key = replacementKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            token = key
        } else if let existing {
            token = try access(existing.id).apiKey
        } else { throw ServiceFormError("请输入 Neon API Key。") }
        let options = try await discoverNeon(token, grant != nil)
        guard !options.isEmpty else { throw ServiceFormError("该 Neon 账号没有可见的组织。请检查登录账号及组织成员权限。") }
        return options
    }

    func savedNeonGrant(_ profile: ServiceProfile) async throws -> CloudGrant {
        guard profile.kind == .neon, let stored = try access(profile.id).grant, stored.provider == .neon else {
            throw ServiceFormError("此账号需要重新授权 Neon。")
        }
        if requests[profile.id] != nil || stored.expiresAt.timeIntervalSinceNow <= 60 {
            await refresh(profile.id)
        }
        guard let current = try access(profile.id).grant, current.provider == .neon, current.expiresAt > Date() else {
            throw ServiceFormError("Neon 授权已过期，请重新登录。")
        }
        return current
    }

    private func freshBrowserGrant(_ profile: ServiceProfile, saved: ServiceAccess, grant: CloudGrant) async throws -> CloudGrant {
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
        return current
    }

    func refresh(_ id: String) async {
        guard let profile = profiles.first(where: { $0.id == id }) else { return }
        if profile.kind == .router && saving.contains(id) { return }
        if let running = requests[id] { await running.value; return }
        snapshots[id, default: ServiceSnapshot()].loading = true
        let request = Task { @MainActor in
            do {
                let saved = try access(id)
                if profile.kind == .router {
                    guard let config = saved.config.router else { throw ServiceFormError("找不到路由器配置。") }
                    let state = try await routerLoader(config, saved.apiKey, saved.controllerSecret ?? "", false)
                    try Task.checkCancellation()
                    if profile.routerVerificationPending == true && [state.rpcStatus, state.controllerStatus].allSatisfy({ [.notConfigured, .online, .partial].contains($0) }) {
                        var verified = profiles
                        guard let i = verified.firstIndex(where: { $0.id == id }) else { return }
                        verified[i].routerVerificationPending = nil
                        try AccountList.check(profiles, key: "serviceProfiles", defaults: defaults)
                        defaults.set(try JSONEncoder().encode(verified), forKey: "serviceProfiles")
                        profiles = verified
                    }
                    publishRouter(state, for: id)
                    requests[id] = nil
                    return
                }
                let token: String
                if let grant = saved.grant {
                    guard let provider = profile.kind.browserProvider, grant.provider == provider else { throw ServiceFormError("授权服务不匹配。") }
                    token = try await freshBrowserGrant(profile, saved: saved, grant: grant).accessToken
                } else { token = try await self.token(for: saved) }
                var config = saved.config
                if profile.kind == .neon && config.organizationID.isEmpty {
                    let options = try await discoverNeon(token, saved.grant != nil)
                    guard !options.isEmpty else { throw ServiceFormError("该 Neon 账号没有可见的组织。") }
                    guard options.count == 1 else { throw ServiceFormError("此连接可以访问多个 Neon 组织。请在「服务连接」编辑连接并选择组织。") }
                    config.organizationID = options[0].id
                }
                let rows = try await (saved.grant == nil ? load : loadBrowser)(profile.kind, config, token)
                guard !Task.isCancelled else { return }
                if config.organizationID != saved.config.organizationID {
                    var updated = try access(id)
                    updated.config.organizationID = config.organizationID
                    try credentials.write(id, JSONEncoder().encode(updated))
                }
                snapshots[id] = (snapshots[id] ?? ServiceSnapshot()).refreshed(with: rows)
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
        try await withGitHubRepository(for: connectionID, repository: repository,
                                       revision: githubAccessRevision(for: connectionID)) { key in
            try await githubRun(repository, key)
        }
    }

    func withGitHubRepository<T>(for connectionID: String, repository: ServiceResource, revision: Int, writing: Bool = false,
                                 perform: (String) async throws -> T) async throws -> T {
        guard profiles.contains(where: { $0.id == connectionID && $0.kind == .github }),
              snapshots[connectionID]?.resources.contains(where: { $0.id == repository.id && $0.name == repository.name }) == true else {
            throw ServiceFormError("仓库不在此连接的清单中，请刷新。")
        }
        guard githubAccessRevision(for: connectionID) == revision else { throw ServiceFormError("GitHub 连接已改变，请重新打开。") }
        if writing && !saving.insert(connectionID).inserted { throw ServiceFormError("此连接已有操作正在进行。") }
        defer { if writing { saving.remove(connectionID) } }
        let key = try await token(for: access(connectionID))
        guard githubAccessRevision(for: connectionID) == revision else { throw ServiceFormError("GitHub 连接已改变，请刷新。") }
        let result = try await perform(key)
        guard githubAccessRevision(for: connectionID) == revision else { throw ServiceFormError("GitHub 连接已改变，请刷新。") }
        return result
    }

    /// An explicit empty string selects public access. Nil and whitespace-only edits retain the saved key.
    func save(existing: ServiceProfile?, name: String, kind: ServiceKind, config: ServiceConfig,
              replacementKey: String?, browserGrant: CloudGrant? = nil, githubLogin: String? = nil) async throws {
        guard kind != .router else { throw ServiceFormError("请使用路由器连接表单。") }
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
        let saved = ServiceAccess(config: config, apiKey: githubLogin == nil ? key : "", grant: browserGrant, githubLogin: githubLogin)
        try persist(profile, saved: saved)
        snapshots[profile.id] = ServiceSnapshot().refreshed(with: resources)
    }

    private func persist(_ profile: ServiceProfile, saved: ServiceAccess) throws {
        var next = profiles.filter { $0.id != profile.id } + [profile]
        next.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let metadata = try JSONEncoder().encode(next)
        let encoded = try JSONEncoder().encode(saved)
        try AccountList.check(profiles, key: "serviceProfiles", defaults: defaults)
        try credentials.write(profile.id, encoded)
        defaults.set(metadata, forKey: "serviceProfiles")
        requests.removeValue(forKey: profile.id)?.cancel()
        pendingGrants[profile.id] = nil
        if profile.kind == .router { routerRevisions[profile.id, default: 0] += 1 }
        if profile.kind == .github { githubRevisions[profile.id, default: 0] += 1 }
        profiles = next
        select(profile)
    }

    func remove(_ profile: ServiceProfile) throws {
        try AccountList.check(profiles, key: "serviceProfiles", defaults: defaults)
        guard !saving.contains(profile.id) else { throw ServiceFormError("请等此连接完成保存后再移除。") }
        let next = profiles.filter { $0.id != profile.id }
        let metadata = try JSONEncoder().encode(next)
        try credentials.remove(profile.id)
        defaults.set(metadata, forKey: "serviceProfiles")
        requests.removeValue(forKey: profile.id)?.cancel()
        pendingGrants[profile.id] = nil
        snapshots.removeValue(forKey: profile.id)
        routerSnapshots.removeValue(forKey: profile.id)
        if profile.kind == .router { routerRevisions[profile.id, default: 0] += 1 }
        if profile.kind == .github { githubRevisions[profile.id, default: 0] += 1 }
        profiles = next
        if selection[profile.kind.rawValue] == profile.id {
            selection[profile.kind.rawValue] = next.first(where: { $0.kind == profile.kind })?.id
            defaults.set(selection, forKey: "currentServiceAccounts")
        }
    }
}

extension ExternalServices {
    func routerSnapshot(for id: String) -> RouterSnapshot? { routerSnapshots[id] }

    func activeRouterGroup(for id: String) -> String? { switchingRouters[id] }

    func routerAccessRevision(for id: String) -> Int { routerRevisions[id, default: 0] }

    private func publishRouter(_ state: RouterSnapshot, for id: String) {
        let unchanged = routerSnapshots[id].map { previous in
            var baseline = previous
            // Normal uptime growth is not an equipment change. A reset still records a reboot.
            if let old = previous.uptime, let new = state.uptime, new >= old { baseline.uptime = new }
            return baseline == state
        }
        routerSnapshots[id] = state
        snapshots[id] = ServiceSnapshot(resources: state.resources, updated: Date(),
                                       refreshResult: state.issues.isEmpty ? DashboardRefresh(sameAsPrevious: unchanged) : .partial)
    }

    /// Nil retains a saved credential only for the same endpoint, identity and network route.
    /// An explicit empty controller secret selects a controller without authentication.
    func saveRouter(existing: ServiceProfile?, name: String, config: RouterConfiguration,
                    password: String?, controllerSecret: String?, offline: Bool) async throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ServiceFormError("请输入连接名称。") }
        try config.validate()
        if let existing, existing.kind != .router || !profiles.contains(where: { $0.id == existing.id }) {
            throw ServiceFormError("此连接已改变，请重新打开编辑窗口。")
        }
        let profile = ServiceProfile(id: existing?.id ?? UUID().uuidString, name: title, kind: .router,
                                     routerVerificationPending: offline ? true : nil)
        guard saving.insert(profile.id).inserted else { throw ServiceFormError("此连接已有操作正在进行。") }
        defer { saving.remove(profile.id) }

        let needsPassword = !config.rpcURL.isEmpty && password == nil
        let needsSecret = !config.controllerURL.isEmpty && controllerSecret == nil
        let old = (needsPassword || needsSecret) ? try existing.map { try access($0.id) } : nil
        let routeMatches = old?.config.router?.forwardProxyURL == config.forwardProxyURL
        let rpcPassword: String
        if config.rpcURL.isEmpty { rpcPassword = "" }
        else if let password, !password.isEmpty { rpcPassword = password }
        else if let old, !old.apiKey.isEmpty, routeMatches, old.config.router?.rpcURL == config.rpcURL,
                old.config.router?.username == config.username { rpcPassword = old.apiKey }
        else { throw ServiceFormError("请为当前管理地址、账号和代理重新输入路由器密码。") }

        let secret: String
        if config.controllerURL.isEmpty { secret = "" }
        else if let controllerSecret { secret = controllerSecret }
        else if let old, routeMatches, old.config.router?.controllerURL == config.controllerURL,
                let stored = old.controllerSecret, !stored.isEmpty { secret = stored }
        else { throw ServiceFormError("请为当前控制器地址和代理重新输入密钥，或关闭密钥认证。") }

        guard !secret.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw ServiceFormError("控制器密钥含无效字符。")
        }
        let state = offline ? nil : try await routerLoader(config, rpcPassword, secret, true)
        try Task.checkCancellation()
        let saved = ServiceAccess(config: ServiceConfig(router: config), apiKey: rpcPassword, controllerSecret: secret)
        try persist(profile, saved: saved)
        if let state { publishRouter(state, for: profile.id) }
        else {
            routerSnapshots.removeValue(forKey: profile.id)
            snapshots[profile.id] = ServiceSnapshot()
        }
    }

    func selectRouterNode(for id: String, group: String, node: String, revision: Int) async throws {
        if let refresh = requests[id] { await refresh.value }
        guard revision == routerAccessRevision(for: id), profiles.contains(where: { $0.id == id && $0.kind == .router }), let state = routerSnapshots[id],
              snapshots[id]?.error == nil, [.online, .partial].contains(state.controllerStatus),
              let selected = state.groups.first(where: { $0.name == group }), selected.isSelectable,
              selected.nodes.contains(node) else { throw ServiceFormError("请刷新路由器并重新选择可用节点。") }
        guard saving.insert(id).inserted else { throw ServiceFormError("此连接已有操作正在进行。") }
        switchingRouters[id] = group
        defer { saving.remove(id); switchingRouters[id] = nil }
        let account = try access(id)
        guard let config = account.config.router else { throw ServiceFormError("找不到路由器配置。") }
        do {
            let confirmed = try await routerSelector(config, account.apiKey, account.controllerSecret ?? "", group, node)
            guard confirmed.name == group, confirmed.selected == node,
                  let index = state.groups.firstIndex(where: { $0.name == group }) else {
                throw ServiceFormError("控制器未确认所选节点，请刷新后查看。")
            }
            var updated = state
            updated.groups[index] = confirmed
            publishRouter(updated, for: id)
        } catch {
            snapshots[id, default: ServiceSnapshot()].error = error.localizedDescription
            throw error
        }
    }
}
