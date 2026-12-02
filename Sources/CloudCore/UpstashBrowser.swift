import Foundation

extension ServiceCatalog {
    public func upstashBrowserDatabases(token: String) async throws -> [ServiceResource] {
        let url = URL(string: LoginProvider.upstash.resource + "?features=redis")!
        let version = "2025-11-25"
        var sessionID: String?
        var protocolVersion: String?

        // Upstash uses the session-based Streamable HTTP protocol.
        func post(_ method: String, id: String? = nil, params: [String: Any] = [:]) async throws -> (Data, HTTPURLResponse) {
            var message: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
            message["id"] = id
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
            request.httpMethod = "POST"
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
            request.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
            request.httpBody = try JSONSerialization.data(withJSONObject: message)
            let (data, response) = try await session.data(for: request, delegate: NoRedirect())
            guard let http = response as? HTTPURLResponse, http.url == url else { throw CFError("Upstash MCP 响应无效。") }
            guard (200..<300).contains(http.statusCode) else {
                throw CFError("Upstash MCP 返回 HTTP \(http.statusCode)，请检查授权范围或重新连接。")
            }
            return (data, http)
        }
        let id = UUID().uuidString
        let (data, http) = try await post("initialize", id: id, params: [
            "protocolVersion": version, "capabilities": [:] as [String: Any],
            "clientInfo": ["name": "StackTern", "version": "1"]
        ])
        let handshake = try MCPMessage.reply(data, http: http, id: id)
        guard let negotiated = (handshake["result"] as? [String: Any])?["protocolVersion"] as? String,
              [version, "2025-06-18", "2025-03-26"].contains(negotiated) else {
            throw CFError("Upstash 未返回可用的 MCP 会话。")
        }
        sessionID = http.value(forHTTPHeaderField: "Mcp-Session-Id")
        protocolVersion = negotiated
        _ = try await post("notifications/initialized")
        let callID = UUID().uuidString
        let (body, reply) = try await post("tools/call", id: callID, params: [
            "name": "redis_list_databases", "arguments": [:] as [String: Any]
        ])
        let rpc = try MCPMessage.reply(body, http: reply, id: callID)
        guard rpc["error"] == nil, let result = rpc["result"] as? [String: Any], result["isError"] as? Bool != true,
              let blocks = result["content"] as? [[String: Any]],
              let text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String else {
            throw CFError("无法读取 Upstash Redis 数据库，请检查授权账号及读取权限。")
        }
        return try JSONDecoder().decode([RedisDatabase].self, from: Data(text.utf8)).map(\.resource)
    }
}
