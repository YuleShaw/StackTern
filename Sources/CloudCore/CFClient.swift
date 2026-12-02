import Foundation

private struct Envelope<T: Decodable, Info: Decodable>: Decodable {
    let success: Bool
    let result: T?
    let result_info: Info?
}

private struct PageInfo: Decodable {
    let total_pages: Int?
}

private struct ErrorEnvelope: Decodable {
    struct Message: Decodable {
        let code: Int?
        let message: String?
    }
    let errors: [Message]?
}

public struct CFError: LocalizedError {
    public let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct CFClient: Sendable {
    public let accountID: String
    public let allowsChanges: Bool
    private let accessToken: @Sendable () async throws -> String
    private let gateway: CloudMCP?
    private let session: URLSession

    // Ephemeral transport keeps authenticated responses out of the shared disk cache.
    public static let transport = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)

    public init(accountID: String, token: String, session: URLSession = CFClient.transport) {
        self.accountID = accountID
        self.allowsChanges = true
        self.accessToken = { token }
        self.gateway = nil
        self.session = session
    }

    public init(accountID: String, gateway: CloudMCP, allowsChanges: Bool, accessToken: @escaping @Sendable () async throws -> String) {
        self.accountID = accountID
        self.allowsChanges = allowsChanges
        self.gateway = gateway
        self.accessToken = accessToken
        self.session = Self.transport
    }

    public func get<T: Decodable>(_ path: [String], query: [URLQueryItem] = []) async throws -> T {
        let (result, _): (T, PageInfo?) = try await request("GET", path, query: query)
        return result
    }

    public func send<T: Decodable, B: Encodable>(_ method: String, _ path: [String], body: B) async throws -> T {
        guard allowsChanges else { throw CFError("当前账号为只读。请在「服务连接」中重新授权此账号，并选择「管理域名」。") }
        let (result, _): (T, PageInfo?) = try await request(method, path, body: JSONEncoder().encode(body))
        return result
    }

    public func pages<T: Decodable>(_ path: [String], query: [URLQueryItem] = [], perPage: Int = 50) async throws -> [T] {
        var all: [T] = []
        var page = 1
        while true {
            let params = query + [URLQueryItem(name: "page", value: String(page)),
                                  URLQueryItem(name: "per_page", value: String(perPage))]
            let (rows, info): ([T], PageInfo?) = try await request("GET", path, query: params)
            all.append(contentsOf: rows)
            // Some endpoints are explicitly unpaginated and omit result_info.
            guard let total = info?.total_pages, page < total, !rows.isEmpty else { return all }
            page += 1
        }
    }

    /// R2 paginates its result object with a result_info cursor, independently in each jurisdiction.
    public func r2Buckets(in jurisdiction: R2Jurisdiction = .standard) async throws -> [R2Bucket] {
        struct BucketPage: Decodable { let buckets: [R2Bucket] }
        struct CursorInfo: Decodable { let cursor: String? }
        var buckets: [R2Bucket] = []
        var cursor: String?
        var visited = Set<String>()
        repeat {
            try Task.checkCancellation()
            var query = [URLQueryItem(name: "per_page", value: "100")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let (page, info): (BucketPage, CursorInfo?) = try await request(
                "GET", ["accounts", accountID, "r2", "buckets"], query: query, r2Jurisdiction: jurisdiction
            )
            guard let info else { throw CFError("Cloudflare R2 响应缺少分页信息。") }
            buckets.append(contentsOf: page.buckets)
            cursor = info.cursor
            if let cursor, !cursor.isEmpty, !visited.insert(cursor).inserted {
                throw CFError("Cloudflare 返回了重复的 R2 分页游标，请稍后重试。")
            }
        } while cursor?.isEmpty == false
        return buckets.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func request<T: Decodable, Info: Decodable>(_ method: String, _ path: [String],
                                        query: [URLQueryItem] = [], body: Data? = nil, r2Jurisdiction: R2Jurisdiction? = nil) async throws -> (T, Info?) {
        let token = try await accessToken()
        let data: Data
        let http: HTTPURLResponse
        if let gateway {
            (data, http) = try await gateway.request(accountID: accountID, method: method, path: path,
                                                      query: query, body: body, token: token, r2Jurisdiction: r2Jurisdiction)
        } else {
            (data, http) = try await direct(method, path, query: query, body: body, token: token, r2Jurisdiction: r2Jurisdiction)
        }
        let decoder = JSONDecoder()
        let description: () -> String = {
            let errors = try? decoder.decode(ErrorEnvelope.self, from: data)
            let detail = errors?.errors?.compactMap { error in
                error.message.map { "\(error.code.map { "[\($0)] " } ?? "")\($0)" }
            }.joined(separator: " · ")
            var message = "Cloudflare HTTP \(http.statusCode)"
            if let detail, !detail.isEmpty { message += " · \(detail)" }
            if http.statusCode == 429, let retry = http.value(forHTTPHeaderField: "Retry-After") {
                message += " · Retry-After \(retry)"
            }
            return message.replacingOccurrences(of: token, with: "•••")
        }
        guard (200..<300).contains(http.statusCode) else { throw CFError(description()) }
        let envelope = try decoder.decode(Envelope<T, Info>.self, from: data)
        guard envelope.success else { throw CFError(description()) }
        guard let result = envelope.result else { throw CFError("Cloudflare 响应缺少 result。") }
        return (result, envelope.result_info)
    }

    private func direct(_ method: String, _ path: [String], query: [URLQueryItem],
                        body: Data?, token: String, r2Jurisdiction: R2Jurisdiction?) async throws -> (Data, HTTPURLResponse) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.cloudflare.com"
        var segments: [String] = []
        for part in path {
            guard !part.isEmpty, part != ".", part != "..",
                  let segment = part.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) else {
                throw CFError("Cloudflare 请求路径无效。")
            }
            segments.append(segment)
        }
        components.percentEncodedPath = "/client/v4/" + segments.joined(separator: "/")
        components.queryItems = query.isEmpty ? nil : query
        // Preserve a literal plus in opaque cursors for form-style query parsers.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw CFError("Cloudflare 请求地址无效。") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        req.httpMethod = method
        req.httpBody = body
        if let r2Jurisdiction { req.setValue(r2Jurisdiction.rawValue, forHTTPHeaderField: "cf-r2-jurisdiction") }
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw CFError("未收到 Cloudflare HTTP 响应。") }
        return (data, http)
    }
}
