import Foundation

public struct CloudAccount: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
}

public struct CloudMCP: Sendable {
    private let session: URLSession
    private static let direct = URL(string: "https://mcp.cloudflare.com/mcp?codemode=false")!
    private static let codeMode = URL(string: "https://mcp.cloudflare.com/mcp")!

    public init(session: URLSession = CFClient.transport) { self.session = session }

    public func request(accountID: String, method: String, path: [String], query: [URLQueryItem],
                        body: Data?, token: String, r2Jurisdiction: R2Jurisdiction? = nil) async throws -> (Data, HTTPURLResponse) {
        if path.first == "accounts", path.count > 1, path[1] != accountID {
            throw CFError("请求的资源不属于当前选择的账号。")
        }
        // Forge does not publish a direct tool for the bulk latest-builds operation.
        // Only this fixed, read-only request goes through execute. Values are JSON encoded.
        if method == "GET", path == ["accounts", accountID, "builds", "builds", "latest"] {
            guard let tags = query.first(where: { $0.name == "external_script_ids" })?.value else {
                throw CFError("批量构建查询缺少 Worker tag。")
            }
            let literal = String(decoding: try JSONEncoder().encode(tags), as: UTF8.self)
            let code = "async () => await cloudflare.request({method:'GET',path:'/accounts/'+accountId+'/builds/builds/latest',query:{external_script_ids:\(literal)}})"
            return try await call(Self.codeMode, tool: "execute",
                                  arguments: ["account_id": accountID, "code": code, "truncate": false], token: token)
        }
        for route in Self.routes where route.method == method {
            let parts = route.template.split(separator: "/")
            guard parts.count == path.count else { continue }
            guard zip(parts, path).allSatisfy({ $0.hasPrefix(":") || $0 == $1 }) else { continue }
            var args: [String: Any] = [:]
            var parameters: [String: String] = [:]
            for (key, value) in zip(parts, path) where key.hasPrefix(":") {
                parameters[String(key.dropFirst())] = value
            }
            if !parameters.isEmpty { args["path"] = parameters }
            if let r2Jurisdiction { args["headers"] = ["cf-r2-jurisdiction": r2Jurisdiction.rawValue] }
            if !query.isEmpty {
                var values: [String: Any] = [:]
                for item in query {
                    guard let value = item.value else { continue }
                    if item.name == "page" || item.name == "per_page" {
                        guard let number = Int(value), number > 0 else { throw CFError("无效的分页参数。") }
                        values[item.name] = number
                    } else {
                        values[item.name] = value
                    }
                }
                args["query"] = values
            }
            if let body { args["body"] = try JSONSerialization.jsonObject(with: body) }
            return try await call(Self.direct, tool: route.tool, arguments: args, token: token)
        }
        throw CFError("浏览器授权连接尚未支持这个 Cloudflare 操作。")
    }

    public func accounts(token: String) async throws -> [CloudAccount] {
        struct Listing: Decodable {
            struct Page: Decodable { let total_pages: Int? }
            let success: Bool
            let result: [CloudAccount]
            let result_info: Page?
        }
        var accounts: [CloudAccount] = []
        var page = 1
        while true {
            let (data, response) = try await request(accountID: "", method: "GET", path: ["accounts"],
                query: [.init(name: "page", value: String(page)), .init(name: "per_page", value: "50")],
                body: nil, token: token)
            guard (200..<300).contains(response.statusCode) else {
                let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let messages = (envelope?["errors"] as? [[String: Any]])?.compactMap { $0["message"] as? String }
                throw CFError(messages?.first ?? "无法获取 Cloudflare 账号（HTTP \(response.statusCode)）。")
            }
            guard let listing = try? JSONDecoder().decode(Listing.self, from: data), listing.success else {
                throw CFError("无法解析 Cloudflare 返回的账号列表。")
            }
            accounts.append(contentsOf: listing.result)
            guard let total = listing.result_info?.total_pages, page < total, !listing.result.isEmpty else { return accounts }
            page += 1
        }
    }

    private func call(_ url: URL, tool: String, arguments: [String: Any], token: String) async throws -> (Data, HTTPURLResponse) {
        let id = UUID().uuidString
        let request = try MCPMessage.request(url: url, tool: tool, arguments: arguments, token: token, id: id)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CFError("未收到 Cloudflare MCP HTTP 响应。") }
        guard (200..<300).contains(http.statusCode) else {
            let detail: String
            switch http.statusCode {
            case 401:
                detail = "浏览器授权已过期或已撤销，请重新连接 Cloudflare。"
            case 403:
                let challenge = http.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
                detail = "Cloudflare 拒绝访问，请检查账号角色并重新授权所需权限。" + (challenge.isEmpty ? "" : " \(challenge)")
            default:
                detail = "Cloudflare MCP 请求失败（HTTP \(http.statusCode)）。"
            }
            return (try failureData(detail, token: token), http)
        }

        let rpc = try MCPMessage.reply(data, http: http, id: id)
        if let error = rpc["error"] as? [String: Any] {
            let reason = error["message"] as? String ?? "未提供错误说明"
            throw CFError("Cloudflare MCP 协议错误 · " + safeMessage(reason, token: token))
        }
        guard let result = rpc["result"] as? [String: Any],
              let content = result["content"] as? [[String: Any]],
              let text = content.first(where: { $0["type"] as? String == "text" })?["text"] as? String else {
            throw CFError("Cloudflare MCP 未返回资源数据。")
        }
        if result["isError"] as? Bool == true {
            // An endpoint failure is returned as tool text even when the outer POST succeeded.
            let range = text.range(of: #"\bHTTP [1-5][0-9]{2}\b"#, options: .regularExpression)
            let status = range.flatMap { Int(text[$0].suffix(3)) } ?? 502
            let detail = status == 403 ? "权限不足，请检查账号角色或重新授权。\n" + text : text
            let failure = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (try failureData(detail, token: token), failure)
        }
        // The server uses structured markers when it shortens JSON, including inside arrays.
        if text.range(of: #"--- TRUNCATED ---(?: *"\s*:| [\d,]+ (?:chars|more items)"|\nResponse was)"#, options: .regularExpression) != nil {
            throw CFError("Cloudflare MCP 截断了资源数据，请重试或缩小查询范围。")
        }
        let body = Data(text.utf8)
        guard let envelope = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              envelope["success"] is Bool else {
            throw CFError("无法解析 Cloudflare MCP 返回的资源数据。")
        }
        return (body, http)
    }

    private func safeMessage(_ text: String, token: String) -> String {
        let clean = token.isEmpty ? text : text.replacingOccurrences(of: token, with: "•••")
        return String(clean.prefix(1000))
    }

    private func failureData(_ message: String, token: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["success": false, "result": NSNull(),
            "errors": [["message": safeMessage(message, token: token)]]] as [String: Any])
    }
}
