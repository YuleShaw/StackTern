import CloudCore
import Foundation
import Security
import SwiftUI

struct Account: Codable, Hashable, Identifiable {
    let id: String
    var name: String
    var grantKey: String? = nil
    var management: Bool? = nil
}

private struct CredentialError: LocalizedError {
    let errorDescription: String?
    init(_ status: OSStatus) {
        if status == errSecItemNotFound {
            errorDescription = "钥匙串中没有此账号的凭据，请打开「服务连接」重新连接。"
        } else {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
            errorDescription = "无法访问登录钥匙串。\(detail)"
        }
    }
}

enum Tokens {
    static let cloudflare = AppIdentity.keychain("cloudflare")
    private static func query(_ account: String, service: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: account, kSecAttrSynchronizable: false]
    }

    static func data(_ account: String, service: String = cloudflare) throws -> Data {
        var q = query(account, service: service)
        q[kSecReturnData] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        guard status == errSecSuccess else { throw CredentialError(status) }
        guard let data = item as? Data else { throw CredentialError(errSecDecode) }
        return data
    }

    static func load(_ account: String) throws -> String {
        guard let text = String(data: try data(account), encoding: .utf8) else { throw CredentialError(errSecDecode) }
        return text
    }

    static func save(_ data: Data, for account: String, allowCreate: Bool = true, service: String = cloudflare) throws {
        var q = query(account, service: service)
        var status = SecItemUpdate(q as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound && allowCreate {
            q[kSecValueData] = data
            q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            q[kSecAttrLabel] = service == cloudflare ? "StackTern · Cloudflare API" : "StackTern · 服务连接"
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CredentialError(status) }
    }

    static func remove(_ account: String, service: String = cloudflare) throws {
        let status = SecItemDelete(query(account, service: service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CredentialError(status) }
    }
}

enum SectionTab: String, CaseIterable {
    case home = "首页"
    case workers = "Workers"
    case domains = "域名管理"
    case services = "服务连接"
    case activity = "通知"

    var icon: String {
        switch self {
        case .home: return "house"
        case .services: return "square.stack.3d.up"
        case .activity: return "bell"
        case .workers: return "bolt.horizontal.circle"
        case .domains: return "globe"
        }
    }
}

@MainActor
final class Desk: ObservableObject {
    @Published private(set) var profiles: [Account]
    @Published private(set) var current: Account?
    @Published private(set) var client: CFClient?
    @Published private(set) var workers = WorkersModel()
    @Published private(set) var credentialProblem: String?
    let activity = ActivityMonitor()
    let dashboard = DashboardStore()
    let services = ExternalServices()
    @Published var pullRoute: GitHubPullRoute?
    @Published var showingTrayWorkers = false
    @Published var section: SectionTab = .home
    private var modelsByAccount: [String: WorkersModel] = [:]
    private var inventories: [String: [CFInventoryKind: CFInventoryModel]] = [:]
    private var refreshLoop: Task<Void, Never>?
    private var sessions: [String: BrowserSession] = [:]

    init() {
        do { profiles = try AccountList.read([Account].self, key: "accounts", defaults: .standard) }
        catch { profiles = []; credentialProblem = error.localizedDescription }
        let saved = UserDefaults.standard.string(forKey: "selectedAccount")
        if let account = profiles.first(where: { $0.id == saved }) ?? profiles.first { select(account) }
    }

    private func connection(for account: Account) throws -> CFClient {
        if let key = account.grantKey {
            let session: BrowserSession
            if let existing = sessions[key] { session = existing }
            else {
                let grant = try JSONDecoder().decode(CloudGrant.self, from: Tokens.data(key))
                session = BrowserSession(grant: grant) { updated in
                    try Tokens.save(JSONEncoder().encode(updated), for: key, allowCreate: false)
                }
                sessions[key] = session
            }
            return CFClient(accountID: account.id, gateway: CloudMCP(), allowsChanges: account.management == true) {
                try await session.token()
            }
        } else {
            return CFClient(accountID: account.id, token: try Tokens.load(account.id))
        }
    }

    func inventory(for accountID: String, kind: CFInventoryKind) -> CFInventoryModel {
        if let model = inventories[accountID]?[kind] { return model }
        let model = CFInventoryModel()
        inventories[accountID, default: [:]][kind] = model
        return model
    }

    func refreshInventory(for accountID: String, kind: CFInventoryKind) async {
        guard let account = profiles.first(where: { $0.id == accountID }) else { return }
        await inventory(for: accountID, kind: kind).refresh {
            let connection: CFClient
            if self.current?.id == accountID, let client = self.client { connection = client }
            else { connection = try self.connection(for: account) }
            return try await kind.load(from: connection)
        }
    }

    private func clearModels(for accountID: String) {
        modelsByAccount.removeValue(forKey: accountID)
        inventories.removeValue(forKey: accountID)
    }

    func workerModel(for accountID: String) -> WorkersModel {
        if let model = modelsByAccount[accountID] { return model }
        let model = WorkersModel()
        modelsByAccount[accountID] = model
        return model
    }

    func showWorker(_ worker: WorkerScript, account: Account) {
        if current?.id != account.id { select(account) }
        guard client != nil else { section = .services; return }
        workers.selectedWorkerID = worker.id
        section = .workers
    }

    func refreshWorkers(for accountID: String) async {
        if current?.id == accountID, let client {
            await workers.reload(client: client)
            return
        }
        guard let account = profiles.first(where: { $0.id == accountID }) else { return }
        let model = workerModel(for: accountID)
        do {
            let client = try connection(for: account)
            await model.reload(client: client)
        } catch {
            model.reportCredentialError(error)
        }
    }

    func select(_ account: Account) {
        do {
            let connection = try connection(for: account)
            activate(account, connection: connection)
        }
        catch {
            clearModels(for: account.id)
            activate(account, connection: nil)
            workers.reportCredentialError(error)
            credentialProblem = error.localizedDescription
            section = .services
        }
    }

    private func activate(_ account: Account?, connection: CFClient?) {
        refreshLoop?.cancel()
        let model = account.map { workerModel(for: $0.id) } ?? WorkersModel()
        workers = model
        current = account
        credentialProblem = nil
        client = connection
        UserDefaults.standard.set(account?.id, forKey: "selectedAccount")
        guard let connection else { return }
        refreshLoop = Task {
            while !Task.isCancelled {
                await model.reload(client: connection)
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    func save(name: String, id: String, newToken: String, editing: Bool) async throws {
        let account = Account(id: id.lowercased(), name: name)
        if !editing, profiles.contains(where: { $0.id == account.id }) {
            throw NSError(domain: "StackTern", code: 1, userInfo: [NSLocalizedDescriptionKey: "这个 Account ID 已添加，可在现有账号上更新 Token。"])
        }
        let token = try newToken.isEmpty ? Tokens.load(account.id) : newToken
        let connection = CFClient(accountID: account.id, token: token)
        // Check the same account-scoped resource that will appear in the overview.
        let _: [WorkerScript] = try await connection.get(["accounts", account.id, "workers", "scripts"])
        try Task.checkCancellation()
        try AccountList.check(profiles, key: "accounts", defaults: .standard)
        if !newToken.isEmpty { try Tokens.save(Data(token.utf8), for: account.id) }
        var updated = profiles.filter { $0.id != account.id }
        updated.append(account)
        try persist(updated.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        clearModels(for: account.id)
        activate(account, connection: connection)
        section = .services
    }

    func bind(_ selected: [CloudAccount], grant: CloudGrant, management: Bool) throws {
        guard !selected.isEmpty else { return }
        try AccountList.check(profiles, key: "accounts", defaults: .standard)
        let key = "oauth-" + UUID().uuidString
        let ids = Set(selected.map(\.id))
        let replaced = profiles.filter { ids.contains($0.id) }
        let imported = selected.map { remote in
            Account(id: remote.id, name: replaced.first { $0.id == remote.id }?.name ?? remote.name,
                    grantKey: key, management: management)
        }
        let next = profiles.filter { !ids.contains($0.id) } + imported
        let encoded = try JSONEncoder().encode(grant)
        try Tokens.save(encoded, for: key)
        do { try persist(next.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
        catch { try? Tokens.remove(key); throw error }
        for id in ids { clearModels(for: id) }
        let preferred = imported.first { $0.id == current?.id } ?? imported[0]
        select(preferred)
        if client != nil { section = .services }
        for old in replaced {
            do { try releaseCredential(of: old, keeping: profiles) }
            catch { credentialProblem = "已保存新的授权，清理旧钥匙串项目时出现问题。\(error.localizedDescription)" }
        }
    }

    private func releaseCredential(of account: Account, keeping otherAccounts: [Account]) throws {
        let key = account.grantKey ?? account.id
        if otherAccounts.contains(where: { ($0.grantKey ?? $0.id) == key }) { return }
        try Tokens.remove(key)
        sessions.removeValue(forKey: key)
    }

    func remove(_ account: Account) throws {
        try AccountList.check(profiles, key: "accounts", defaults: .standard)
        let next = profiles.filter { $0.id != account.id }
        try releaseCredential(of: account, keeping: next)
        try persist(next)
        clearModels(for: account.id)
        if current?.id == account.id {
            if let first = profiles.first { select(first) } else { activate(nil, connection: nil) }
        }
    }

    private func persist(_ updated: [Account]) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(updated), forKey: "accounts")
        profiles = updated
    }
}
