import Foundation
import CoreFoundation

public enum ServiceKind: String, Codable, CaseIterable, Sendable {
    case neon, upstash, github, custom
}

public struct ServiceConfig: Codable, Equatable, Sendable {
    public var organizationID: String
    public var email: String
    public var endpoint: String
    public var listPath: String
    public var namePath: String
    public var detailPath: String
    public var keyHeader: String

    public init(organizationID: String = "", email: String = "", endpoint: String = "",
                listPath: String = "", namePath: String = "", detailPath: String = "", keyHeader: String = "Authorization") {
        self.organizationID = organizationID
        self.email = email
        self.endpoint = endpoint
        self.listPath = listPath
        self.namePath = namePath
        self.detailPath = detailPath
        self.keyHeader = keyHeader
    }
}

public struct ServiceResource: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let url: URL?
    public let defaultBranch: String?
    public let pushedAt: Date?

    public init(id: String, name: String, detail: String, url: URL? = nil,
                defaultBranch: String? = nil, pushedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.detail = detail
        self.url = url
        self.defaultBranch = defaultBranch
        self.pushedAt = pushedAt
    }
}

public struct ServiceCatalog: Sendable {
    let session: URLSession

    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    public init() { session = Self.transport }
    init(session: URLSession) { self.session = session }

    public func resources(kind: ServiceKind, config: ServiceConfig, apiKey: String) async throws -> [ServiceResource] {
        guard !apiKey.contains(where: { $0.isNewline }) else { throw CFError("API Key 含有换行。") }
        switch kind {
        case .neon:
            guard !apiKey.isEmpty else { throw CFError("请输入 Neon API Key。") }
            return try await neonProjects(config.organizationID, apiKey: apiKey)
        case .upstash:
            guard !apiKey.isEmpty, !config.email.isEmpty, !config.email.contains(":") else {
                throw CFError("请输入 Upstash 账号邮箱和 Developer API Key。")
            }
            let login = Data("\(config.email):\(apiKey)".utf8).base64EncodedString()
            let data = try await get(URL(string: "https://api.upstash.com/v2/redis/databases")!, authorization: "Basic " + login)
            return try JSONDecoder().decode([RedisDatabase].self, from: data).map(\.resource)
        case .github:
            return try await githubRepositories(apiKey: apiKey)
        case .custom:
            let url = try Self.customURL(config.endpoint)
            guard !config.namePath.isEmpty else { throw CFError("请填写用于显示资源名称的 JSON 字段。") }
            let header = config.keyHeader.trimmingCharacters(in: .whitespaces)
            let bearer = header.lowercased() == "authorization"
            if !apiKey.isEmpty && !bearer {
                let name = header.lowercased()
                let reserved = ["host", "connection", "content-length", "transfer-encoding", "cookie",
                                "user-agent", "accept", "upgrade", "referer", "origin", "forwarded"]
                let valid = !name.isEmpty && name.utf8.allSatisfy {
                    (97...122).contains($0) || (48...57).contains($0) || "!#$%&'*+-.^_`|~".utf8.contains($0)
                }
                guard valid, !reserved.contains(name), !name.hasPrefix("proxy-"), !name.hasPrefix("x-forwarded-") else {
                    throw CFError("请使用有效的认证请求头名称，例如 Authorization 或 X-API-Key。")
                }
            }
            let credential = apiKey.isEmpty ? nil : (bearer ? "Bearer " + apiKey : apiKey)
            let data = try await get(url, authorization: credential, header: credential == nil ? "Authorization" : header)
            return try Self.customResources(data, config: config)
        }
    }

    private func get(_ url: URL, authorization: String?, header: String = "Authorization") async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(authorization, forHTTPHeaderField: header)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CFError("未收到有效的 HTTP 响应。") }
        switch http.statusCode {
        case 200..<300: return data
        case 300..<400: throw CFError("HTTP \(http.statusCode) · 地址发生重定向，请使用最终的 HTTPS 地址。")
        case 401, 403: throw CFError("HTTP \(http.statusCode) · 请检查账号、API Key 和资源读取权限。")
        default: throw CFError("服务返回 HTTP \(http.statusCode)。")
        }
    }

    public func neonBrowserProjects(organizationID: String, token: String) async throws -> [ServiceResource] {
        // The hosted MCP tool collects all pages unless a total limit is specified.
        let arguments = organizationID.isEmpty ? [:] : ["org_id": organizationID]
        let url = URL(string: LoginProvider.neon.resource)!
        let id = UUID().uuidString
        let request = try MCPMessage.request(url: url, tool: "list_projects", arguments: arguments, token: token, id: id)
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, http.url == url else { throw CFError("Neon MCP 响应无效。") }
        guard (200..<300).contains(http.statusCode) else {
            throw CFError("Neon MCP 返回 HTTP \(http.statusCode)，请检查授权范围或重新连接。")
        }
        let rpc = try MCPMessage.reply(data, http: http, id: id)
        guard rpc["error"] == nil, let reply = rpc["result"] as? [String: Any], reply["isError"] as? Bool != true,
              let content = reply["structuredContent"] as? [String: Any], let rows = content["data"] as? [[String: Any]] else {
            throw CFError("无法读取 Neon 项目。若账号属于多个组织，请填写目标组织 ID 并重新验证。")
        }
        return try JSONDecoder().decode([NeonProject].self, from: JSONSerialization.data(withJSONObject: rows)).map(\.resource)
    }

    private func neonProjects(_ organizationID: String, apiKey: String) async throws -> [ServiceResource] {
        var result: [ServiceResource] = []
        var cursor: String?
        var seenCursors = Set<String>()
        repeat {
            var url = URLComponents(string: "https://console.neon.tech/api/v2/projects")!
            var query = [URLQueryItem(name: "limit", value: "100")]
            if !organizationID.isEmpty { query.append(URLQueryItem(name: "org_id", value: organizationID)) }
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            url.queryItems = query
            let data = try await get(url.url!, authorization: "Bearer " + apiKey)
            let page = try JSONDecoder().decode(NeonPage.self, from: data)
            guard page.unavailable_project_ids?.isEmpty != false else {
                throw CFError("Neon 未返回全部项目，请稍后刷新。")
            }
            result.append(contentsOf: page.projects.map(\.resource))
            cursor = page.pagination?.cursor
            if let cursor, !cursor.isEmpty, !seenCursors.insert(cursor).inserted {
                throw CFError("Neon 返回了重复的分页游标，请稍后刷新。")
            }
        } while cursor?.isEmpty == false
        return result
    }

    static func customURL(_ address: String) throws -> URL {
        guard let parts = URLComponents(string: address), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.fragment == nil, let url = parts.url else {
            throw CFError("请填写完整的 HTTPS 接口地址，凭据单独填在 API Key 中。")
        }
        let credentialNames = ["key", "apikey", "token", "accesstoken", "refreshtoken", "password",
                               "secret", "clientsecret", "authorization", "signature", "xamzsignature"]
        if parts.queryItems?.contains(where: { credentialNames.contains($0.name.lowercased().filter(\.isLetter)) }) == true {
            throw CFError("请从接口地址移除凭据，并使用独立的 API Key 字段。")
        }
        return url
    }

    private static func customResources(_ data: Data, config: ServiceConfig) throws -> [ServiceResource] {
        let root = try JSONSerialization.jsonObject(with: data)
        let selection = value(in: root, path: config.listPath)
        let rows: [Any]
        if let array = selection as? [Any] { rows = array }
        else if let object = selection as? [String: Any] { rows = [object] }
        else { throw CFError("JSON 列表路径需要指向数组或对象。") }
        var ids = Set<String>()
        return try rows.enumerated().map { index, row in
            guard let name = scalar(value(in: row, path: config.namePath)), !name.isEmpty else {
                throw CFError("第 \(index + 1) 项没有可显示的名称，请检查名称字段路径。")
            }
            let id = scalar((row as? [String: Any])?["id"]) ?? name
            guard ids.insert(id).inserted else { throw CFError("资源 ID 重复，请提供唯一的 id 或名称。") }
            let detail = config.detailPath.isEmpty ? "" : scalar(value(in: row, path: config.detailPath)) ?? ""
            return ServiceResource(id: id, name: name, detail: detail)
        }
    }

    private static func value(in object: Any, path: String) -> Any? {
        path.split(separator: ".").reduce(Optional(object)) { ($0 as? [String: Any])?[String($1)] }
    }

    private static func scalar(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
        return number.stringValue
    }
}

private struct NeonPage: Decodable {
    struct Pagination: Decodable { let cursor: String? }
    let projects: [NeonProject]
    let pagination: Pagination?
    let unavailable_project_ids: [String]?
}

private struct NeonProject: Decodable {
    let id, name: String
    let region_id: String?
    let pg_version: Int?

    var resource: ServiceResource {
        let detail = [pg_version.map { "Postgres \($0)" }, region_id].compactMap { $0 }.joined(separator: " · ")
        return ServiceResource(id: id, name: name, detail: detail,
                               url: URL(string: "https://console.neon.tech/app/projects")!.appending(component: id))
    }
}

// Only decode display metadata. The platform's response can also include database credentials.
struct RedisDatabase: Decodable {
    let database_id, database_name: String
    let state, primary_region, region, database_type: String?

    var resource: ServiceResource {
        let detail = [state, primary_region ?? region, database_type].compactMap { $0 }.joined(separator: " · ")
        return ServiceResource(id: database_id, name: database_name, detail: detail,
                               url: URL(string: "https://console.upstash.com/redis")!.appending(component: database_id))
    }
}
