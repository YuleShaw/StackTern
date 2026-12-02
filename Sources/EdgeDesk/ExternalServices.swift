import CloudCore
import Foundation
import SwiftUI

extension ServiceKind {
    var title: String {
        switch self {
        case .neon: return "Neon"
        case .upstash: return "Upstash Redis"
        case .custom: return "自定义 API"
        }
    }

    var symbol: String {
        switch self {
        case .neon: return "cylinder.split.1x2"
        case .upstash: return "square.3.layers.3d"
        case .custom: return "curlybraces"
        }
    }

    var resourceTitle: String {
        switch self {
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
    private let load: Loader
    private var requests: [String: Task<Void, Never>] = [:]
    private var saving = Set<String>()

    init(defaults: UserDefaults = .standard, credentials: ServiceCredentials = .keychain,
         load: @escaping Loader = { try await ServiceCatalog().resources(kind: $0, config: $1, apiKey: $2) }) {
        self.defaults = defaults
        self.credentials = credentials
        self.load = load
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

    func editingConfig(_ profile: ServiceProfile) throws -> (config: ServiceConfig, hasKey: Bool) {
        let access = try access(profile.id)
        return (access.config, !access.apiKey.isEmpty)
    }

    func refresh(_ id: String) async {
        guard let profile = profiles.first(where: { $0.id == id }) else { return }
        if let running = requests[id] { await running.value; return }
        snapshots[id, default: ServiceSnapshot()].loading = true
        let request = Task { @MainActor in
            do {
                let saved = try access(id)
                let rows = try await load(profile.kind, saved.config, saved.apiKey)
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

    /// An explicit empty string selects public access. Nil and whitespace-only edits retain the saved key.
    func save(existing: ServiceProfile?, name: String, kind: ServiceKind, config: ServiceConfig,
              replacementKey: String?) async throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ServiceFormError("请输入连接名称。") }
        if let existing, existing.kind != kind || !profiles.contains(where: { $0.id == existing.id }) {
            throw ServiceFormError("此连接已改变，请重新打开编辑窗口。")
        }
        let profile = ServiceProfile(id: existing?.id ?? UUID().uuidString, name: title, kind: kind)
        guard saving.insert(profile.id).inserted else { throw ServiceFormError("正在保存此连接。") }
        defer { saving.remove(profile.id) }
        let key: String
        if replacementKey == "", kind == .custom {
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
        let resources = try await load(kind, config, key)
        try Task.checkCancellation()
        var next = profiles.filter { $0.id != profile.id } + [profile]
        next.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let metadata = try JSONEncoder().encode(next)
        let encoded = try JSONEncoder().encode(ServiceAccess(config: config, apiKey: key))
        try credentials.write(profile.id, encoded)
        defaults.set(metadata, forKey: "serviceProfiles")
        requests.removeValue(forKey: profile.id)?.cancel()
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
        snapshots.removeValue(forKey: profile.id)
        profiles = next
        if selection[profile.kind.rawValue] == profile.id {
            selection[profile.kind.rawValue] = next.first(where: { $0.kind == profile.kind })?.id
            defaults.set(selection, forKey: "currentServiceAccounts")
        }
    }
}
