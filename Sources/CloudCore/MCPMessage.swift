import Foundation

enum MCPMessage {
    private static let version = "2026-07-28"

    static func request(url: URL, tool: String, arguments: [String: Any], token: String, id: String) throws -> URLRequest {
        let meta: [String: Any] = [
            "io.modelcontextprotocol/protocolVersion": version,
            "io.modelcontextprotocol/clientInfo": ["name": "StackTern", "version": "1"],
            "io.modelcontextprotocol/clientCapabilities": [:] as [String: String]
        ]
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        request.setValue("tools/call", forHTTPHeaderField: "Mcp-Method")
        request.setValue(tool, forHTTPHeaderField: "Mcp-Name")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": id, "method": "tools/call",
            "params": ["name": tool, "arguments": arguments, "_meta": meta] as [String: Any]
        ] as [String: Any])

        return request
    }

    static func reply(_ data: Data, http: HTTPURLResponse, id: String) throws -> [String: Any] {
        let packets: [Data]
        if http.mimeType == "text/event-stream" {
            let events = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            packets = events.components(separatedBy: "\n\n").compactMap { event in
                let lines = event.components(separatedBy: "\n").compactMap { line -> String? in
                    guard line.hasPrefix("data:") else { return nil }
                    let value = line.dropFirst(5)
                    return String(value.first == " " ? value.dropFirst() : value)
                }
                return lines.isEmpty ? nil : Data(lines.joined(separator: "\n").utf8)
            }
        } else {
            packets = [data]
        }
        for packet in packets {
            if let value = (try? JSONSerialization.jsonObject(with: packet)) as? [String: Any],
               value["jsonrpc"] as? String == "2.0", value["id"] as? String == id { return value }
        }
        throw CFError("MCP 响应无法解析，或未包含本次请求的结果。")
    }
}
