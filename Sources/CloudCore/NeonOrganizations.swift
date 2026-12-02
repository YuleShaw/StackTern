import Foundation

public struct NeonOrganization: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

extension ServiceCatalog {
    public func neonOrganizations(token: String, browser: Bool) async throws -> [NeonOrganization] {
        let rows: [NeonOrganization]
        if browser {
            rows = try await neonList(tool: "list_organizations", arguments: [:], token: token)
        } else {
            guard !token.isEmpty, !token.contains(where: { $0.isNewline }) else { throw CFError("请输入有效的 Neon API Key。") }
            let base = URL(string: "https://console.neon.tech/api/v2")!
            let auth = "Bearer " + token
            struct Identity: Decodable { let auth_method, account_id: String }
            let identity = try JSONDecoder().decode(Identity.self, from: await get(base.appending(component: "auth"), authorization: auth))
            if identity.auth_method == "api_key_org" {
                let url = base.appending(path: "organizations").appending(component: identity.account_id)
                var request = URLRequest(url: url)
                request.setValue(auth, forHTTPHeaderField: "Authorization")
                let (data, response) = try await session.data(for: request, delegate: NoRedirect())
                guard let http = response as? HTTPURLResponse, http.url == url else { throw CFError("Neon 组织响应无效。") }
                switch http.statusCode {
                case 200: rows = [try JSONDecoder().decode(NeonOrganization.self, from: data)]
                // A project-scoped org key can identify its owner but cannot read org-level metadata.
                case 403, 404: rows = [NeonOrganization(id: identity.account_id, name: identity.account_id)]
                default: throw CFError("Neon 读取组织名称时返回 HTTP \(http.statusCode)。")
                }
            } else {
                struct Organizations: Decodable { let organizations: [NeonOrganization] }
                let data = try await get(base.appending(path: "users/me/organizations"), authorization: auth)
                rows = try JSONDecoder().decode(Organizations.self, from: data).organizations
            }
        }
        return rows.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    func neonList<Row: Decodable>(tool: String, arguments: [String: String], token: String) async throws -> [Row] {
        let url = URL(string: LoginProvider.neon.resource)!
        let id = UUID().uuidString
        let request = try MCPMessage.request(url: url, tool: tool, arguments: arguments, token: token, id: id)
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, http.url == url else { throw CFError("Neon MCP 响应无效。") }
        let label = tool == "list_organizations" ? "组织" : "项目"
        guard (200..<300).contains(http.statusCode) else { throw CFError("Neon 读取\(label)时返回 HTTP \(http.statusCode)，请检查连接和授权范围。") }
        let rpc = try MCPMessage.reply(data, http: http, id: id)
        let result = rpc["result"] as? [String: Any]
        let block = (result?["content"] as? [[String: Any]])?.first { $0["type"] as? String == "text" }
        let text = block?["text"] as? String
        if rpc["error"] != nil || result?["isError"] as? Bool == true {
            let description = (rpc["error"] as? [String: Any])?["message"] as? String ?? text ?? "服务未返回错误详情。"
            throw CFError("Neon 无法读取\(label) · " + String(description.replacingOccurrences(of: token, with: "•••").prefix(300)))
        }
        let structured = (result?["structuredContent"] as? [String: Any])?["data"]
        let rendered = text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
        let rows = (structured as? [Any]) ?? (rendered as? [Any]) ?? ((rendered as? [String: Any])?["data"] as? [Any])
        guard let rows else { throw CFError("Neon 返回的\(label)清单格式无法识别。请刷新后重试。") }
        return try JSONDecoder().decode([Row].self, from: JSONSerialization.data(withJSONObject: rows))
    }
}
