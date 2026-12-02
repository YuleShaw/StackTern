import Foundation

public struct DNSZone: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let status: String
    public let type: String?
    public let name_servers: [String]?
    let account: Owner
    struct Owner: Decodable, Sendable { let id: String }
}

public enum EditableDNSKind: String, CaseIterable, Sendable {
    case a = "A", aaaa = "AAAA", cname = "CNAME", txt = "TXT", mx = "MX"
    public var supportsProxy: Bool { self == .a || self == .aaaa || self == .cname }
}

public struct DNSRecord: Decodable, Identifiable, Sendable, Equatable {
    public let id: String
    public let type: String
    public let name: String
    public let content: String?
    public let ttl: Int
    public let proxied: Bool?
    public let proxiable: Bool?
    public let priority: Int?
}

public struct WorkerDomain: Decodable, Identifiable, Sendable {
    public let id: String
    public let hostname: String
    public let service: String
    public let zone_id: String
    public let environment: String?
    public let enabled: Bool?
    public let previews_enabled: Bool?
    public var canChangeService: Bool { environment == nil || environment == "production" }
}

public struct DomainInputError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

private func checkedHostname(_ input: String, zoneName: String) throws -> String {
    let zone = zoneName.lowercased()
    var hostname = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if hostname == "@" { return zone }
    if hostname.hasSuffix(".") { hostname.removeLast() }
    guard hostname == zone || hostname.hasSuffix("." + zone),
          !hostname.contains(where: { $0.isWhitespace || "/:".contains($0) }),
          !hostname.hasPrefix("."), !hostname.contains("..") else {
        throw DomainInputError("请输入属于 \(zoneName) 的完整主机名，根域名可填 @。")
    }
    return hostname
}

public struct DNSRecordChange: Encodable, Sendable {
    public let type: String
    public let name: String
    public let content: String
    public let ttl: Int
    public let proxied: Bool?
    public let priority: Int?

    public init(kind: EditableDNSKind, name: String, zoneName: String, content: String,
                ttl: Int, proxied: Bool, priority: Int?) throws {
        self.type = kind.rawValue
        self.name = try checkedHostname(name, zoneName: zoneName)
        self.content = kind == .txt ? content : content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !self.content.isEmpty else { throw DomainInputError("请填写记录值。") }
        self.proxied = kind.supportsProxy ? proxied : nil
        self.ttl = self.proxied == true ? 1 : ttl
        guard self.ttl == 1 || (30...86400).contains(self.ttl) else {
            throw DomainInputError("TTL 请填写 60–86400 秒，Enterprise 最低 30 秒，自动为 1。")
        }
        if kind == .mx {
            guard let priority, (0...65535).contains(priority) else {
                throw DomainInputError("MX 优先级应为 0–65535 的整数。")
            }
            self.priority = priority
        } else {
            self.priority = nil
        }
    }
}

public struct WorkerDomainChange: Encodable, Sendable {
    public let hostname: String
    public let service: String
    public let zone_id: String
    public let enabled: Bool?
    public let previews_enabled: Bool?

    public init(hostname: String, service: String, zone: DNSZone, existing: WorkerDomain? = nil) throws {
        if let existing, !existing.canChangeService {
            throw DomainInputError("此绑定属于旧版 Service Environment，请在 Cloudflare 控制台修改。")
        }
        self.hostname = try checkedHostname(hostname, zoneName: zone.name)
        guard !self.hostname.contains("*") else {
            throw DomainInputError("Worker 自定义域名需要精确的主机名。")
        }
        guard !service.isEmpty else { throw DomainInputError("请选择 Worker。") }
        self.service = service
        self.zone_id = zone.id
        self.enabled = existing?.enabled
        self.previews_enabled = existing?.previews_enabled
    }
}

public extension CFClient {
    func dnsZones() async throws -> [DNSZone] {
        let zones: [DNSZone] = try await pages(["zones"], query: [.init(name: "account.id", value: accountID)])
        return zones.filter { $0.account.id == accountID }.sorted { $0.name < $1.name }
    }

    func createDNSZone(name: String) async throws -> DNSZone {
        struct NewZone: Encodable {
            let account: [String: String]
            let name: String
            let type = "full"
        }
        let body = NewZone(account: ["id": accountID], name: name)
        let created: DNSZone = try await send("POST", ["zones"], body: body)
        guard created.account.id == accountID else { throw DomainInputError("Cloudflare 返回的区域所属账号不符，请刷新核对。") }
        return created
    }

    func readDNSZone(_ zone: DNSZone) async throws -> DNSZone {
        guard zone.account.id == accountID else { throw DomainInputError("区域所属账号与当前账号不符。") }
        let detail: DNSZone = try await get(["zones", zone.id])
        guard detail.id == zone.id, detail.account.id == accountID else {
            throw DomainInputError("Cloudflare 返回的区域或账号不符。")
        }
        return detail
    }

    func dnsRecords(in zone: DNSZone) async throws -> [DNSRecord] {
        let records: [DNSRecord] = try await pages(try recordsPath(zone), perPage: 100)
        return records.sorted { ($0.name, $0.type) < ($1.name, $1.type) }
    }

    func saveDNS(_ change: DNSRecordChange, in zone: DNSZone, recordID: String?) async throws -> DNSRecord {
        let path = try recordsPath(zone)
        if let recordID { return try await send("PATCH", path + [recordID], body: change) }
        return try await send("POST", path, body: change)
    }

    private func recordsPath(_ zone: DNSZone) throws -> [String] {
        guard zone.account.id == accountID else { throw DomainInputError("域名所属账号与当前账号不符。") }
        return ["zones", zone.id, "dns_records"]
    }

    func workerDomains() async throws -> [WorkerDomain] {
        let bindings: [WorkerDomain] = try await get(["accounts", accountID, "workers", "domains"])
        return bindings.sorted { $0.hostname < $1.hostname }
    }

    func saveWorkerDomain(_ change: WorkerDomainChange) async throws -> WorkerDomain {
        try await send("PUT", ["accounts", accountID, "workers", "domains"], body: change)
    }
}
