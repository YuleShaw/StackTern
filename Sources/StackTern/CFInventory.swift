import CloudCore
import SwiftUI

enum CFInventoryKind: String, Codable, CaseIterable, Hashable {
    case r2, r2EU, r2US, r2FedRAMP, r2FedRAMPHigh, zones, domains

    var jurisdiction: R2Jurisdiction? {
        switch self {
        case .r2: return .standard
        case .r2EU: return .eu
        case .r2US: return .us
        case .r2FedRAMP: return .fedramp
        case .r2FedRAMPHigh: return .fedrampHigh
        case .zones, .domains: return nil
        }
    }

    var title: String {
        switch self {
        case .r2: return L10n.text("R2 存储桶")
        case .r2EU: return L10n.text("R2 · 欧盟")
        case .r2US: return L10n.text("R2 · 美国")
        case .r2FedRAMP: return "R2 · FedRAMP"
        case .r2FedRAMPHigh: return "R2 · FedRAMP High"
        case .zones: return L10n.text("域名区域")
        case .domains: return L10n.text("Worker 自定义域名")
        }
    }

    var symbol: String {
        switch self {
        case .zones: return "globe"
        case .domains: return "link"
        default: return "externaldrive"
        }
    }

    func load(from client: CFClient) async throws -> [CFInventoryItem] {
        switch self {
        case .zones:
            return try await client.dnsZones().map {
                CFInventoryItem(id: $0.id, name: $0.name, detail: [$0.status, $0.type].compactMap { $0 }.joined(separator: " · "))
            }
        case .domains:
            return try await client.workerDomains().map {
                var details = [$0.service]
                if let environment = $0.environment { details.append(environment) }
                return CFInventoryItem(id: $0.id, name: $0.hostname, detail: details.joined(separator: " · "), disabled: $0.enabled == false)
            }
        default:
            guard let jurisdiction else { return [] }
            return try await client.r2Buckets(in: jurisdiction).map {
                CFInventoryItem(id: $0.name, name: $0.name,
                                detail: [$0.location?.uppercased(), $0.storage_class].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }
}

struct CFInventoryItem: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    var disabled = false

    var displayDetail: String { disabled ? [detail, L10n.text("已停用")].filter { !$0.isEmpty }.joined(separator: " · ") : detail }
}

@MainActor
final class CFInventoryModel: ObservableObject {
    @Published private(set) var items: [CFInventoryItem] = []
    @Published private(set) var updated: Date?
    private(set) var refreshResult: DashboardRefresh = .pending
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private var request: Task<Void, Never>?

    func refresh(_ fetch: @escaping @MainActor () async throws -> [CFInventoryItem]) async {
        if let request { await request.value; return }
        loading = true
        // The account and resource category own this read even as picker views come and go.
        let task = Task {
            do {
                let next = try await fetch()
                refreshResult = DashboardRefresh(sameAsPrevious: updated.map { _ in sameResources(items, next) })
                items = next
                updated = Date()
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
            request = nil
        }
        request = task
        await task.value
    }
}
