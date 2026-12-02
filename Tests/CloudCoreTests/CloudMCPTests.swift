@testable import CloudCore
import Foundation
import Testing

private func toolName(_ method: String, _ template: String) -> String? {
    CloudMCP.routes.first { $0.method == method && $0.template == template }?.tool
}

private final class MCPFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func readBody() -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 4096)
        var data = Data()
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            if count <= 0 { return data }
            data.append(bytes, count: count)
        }
    }

    override func startLoading() {
        let url = request.url!
        let rpc = (try? JSONSerialization.jsonObject(with: readBody())) as? [String: Any] ?? [:]
        let params = rpc["params"] as? [String: Any] ?? [:]
        let args = params["arguments"] as? [String: Any] ?? [:]
        let tool = params["name"] as? String ?? ""
        let id = rpc["id"] as? String ?? ""
        let token = request.value(forHTTPHeaderField: "Authorization")
        var status = 200
        var headers = ["Content-Type": "application/json"]
        var payload: [String: Any] = ["success": true, "result": ["name": tool, "args": args]]
        var asError = false
        let meta = params["_meta"] as? [String: Any] ?? [:]
        if url.host != "mcp.cloudflare.com" || url.path != "/mcp" ||
            (tool == "execute" ? url.query != nil : url.query != "codemode=false") ||
            request.httpMethod != "POST" || id.isEmpty || rpc["method"] as? String != "tools/call" ||
            request.value(forHTTPHeaderField: "Mcp-Name") != tool ||
            request.value(forHTTPHeaderField: "Mcp-Method") != "tools/call" ||
            request.value(forHTTPHeaderField: "MCP-Protocol-Version") != "2026-07-28" ||
            meta["io.modelcontextprotocol/protocolVersion"] as? String != "2026-07-28" ||
            request.value(forHTTPHeaderField: "Accept") != "application/json, text/event-stream" {
            status = 400
        } else if token == "Bearer expired" {
            status = 401
        } else if token == "Bearer scope-challenge" {
            status = 403
            headers["WWW-Authenticate"] = #"Bearer error="insufficient_scope", scope="workers-ci.read""#
        } else if token == "Bearer refusal" {
            asError = true
        } else if token == "Bearer clipped" {
            payload["result"] = ["--- TRUNCATED --- 12,345 more items"]
        } else if tool == "r2_buckets_list" {
            let query = args["query"] as? [String: Any]
            guard (args["path"] as? [String: String])?["account_id"] == "alpha",
                  (args["headers"] as? [String: String])?["cf-r2-jurisdiction"] == "eu",
                  query?["per_page"] as? Int == 100 else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            let first = query?["cursor"] == nil
            payload["result_info"] = first ? ["total_count": 2, "cursor": "next"] as [String: Any] : ["total_count": 2]
            payload["result"] = ["buckets": [["name": first ? "alpha-bucket" : "beta-bucket"]]]
        } else if tool == toolName("GET", "accounts") {
            let page = (args["query"] as? [String: Int])?["page"]
            payload["result_info"] = ["total_pages": 2]
            payload["result"] = [["id": page == 1 ? "first" : "next", "name": page == 1 ? "One" : "Two"]]
            headers["Content-Type"] = "text/event-stream"
        } else if tool == toolName("GET", "accounts/:account_id/workers/scripts") && token == "Bearer large" {
            payload["result"] = (0..<1500).map { ["id": "example-worker-\($0)", "tag": "tag-\($0)"] }
        }
        let innerText = asError ? "Cloudflare API error: GET /zones returned HTTP 403.\n\nInsufficient scope"
            : String(decoding: try! JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        var responseBody = try! JSONSerialization.data(withJSONObject: [
            "id": id, "jsonrpc": "2.0",
            "result": ["content": [["type": "text", "text": innerText]], "isError": asError] as [String: Any]
        ] as [String: Any])
        if headers["Content-Type"] == "text/event-stream" {
            let packet = String(decoding: responseBody, as: UTF8.self)
            responseBody = Data(": heartbeat\r\n\r\nevent: message\r\ndata: \(packet)\r\n\r\n".utf8)
        }
        if token == "Bearer malformed" { responseBody = Data("{}".utf8) }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct CloudMCPTests {
    private let mcp: CloudMCP = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MCPFixture.self]
        return CloudMCP(session: URLSession(configuration: config))
    }()

    @Test func accountDiscoveryReadsAllPagesAndLargeResultsStayWhole() async throws {
        #expect(try await mcp.accounts(token: "fixture").map(\.id) == ["first", "next"])
        let client = CFClient(accountID: "alpha", gateway: mcp, allowsChanges: false) { "large" }
        let records: [WorkerScript] = try await client.get(["accounts", "alpha", "workers", "scripts"])
        #expect(records.count == 1500)
        #expect(records.last?.name == "example-worker-1499")
    }

    @Test func readOnlyGrantPointsToAccountPermissionSettingsBeforeRequestingCredentials() async {
        let client = CFClient(accountID: "alpha", gateway: mcp, allowsChanges: false) {
            Issue.record("Read-only domain changes should be rejected locally.")
            return "fixture"
        }
        do {
            let _: DNSZone = try await client.send("POST", ["zones"], body: ["name": "example.test"])
            Issue.record("Read-only grant accepted a domain change.")
        } catch {
            #expect(error.localizedDescription.contains("服务连接"))
            #expect(error.localizedDescription.contains("管理域名"))
        }
    }

    @Test func operationsUseTypedForgeArgumentsAndExactToolNames() async throws {
        let examples = [
            ("GET", "accounts/alpha/workers/scripts", "accounts/:account_id/workers/scripts"),
            ("GET", "accounts/alpha/workers/scripts/my-worker/deployments", "accounts/:account_id/workers/scripts/:script_name/deployments"),
            ("GET", "accounts/alpha/builds/workers/immutable/builds", "accounts/:account_id/builds/workers/:external_script_id/builds"),
            ("GET", "accounts/alpha/workers/domains", "accounts/:account_id/workers/domains"),
            ("PUT", "accounts/alpha/workers/domains", "accounts/:account_id/workers/domains"),
            ("GET", "zones", "zones"),
            ("POST", "zones", "zones"),
            ("GET", "zones/z", "zones/:zone_id"),
            ("GET", "zones/z/dns_records", "zones/:zone_id/dns_records"),
            ("POST", "zones/z/dns_records", "zones/:zone_id/dns_records"),
            ("PATCH", "zones/z/dns_records/record", "zones/:zone_id/dns_records/:dns_record_id")
        ]
        for (method, path, template) in examples {
            let name = try #require(toolName(method, template))
            let query: [URLQueryItem] = method == "GET" && path == "zones" ? [.init(name: "page", value: "2"), .init(name: "account.id", value: "alpha")] : []
            let body: Data? = method == "GET" ? nil : Data(#"{"name":"sample.example"}"#.utf8)
            let (data, http) = try await mcp.request(accountID: "alpha", method: method,
                path: path.split(separator: "/").map(String.init), query: query, body: body, token: "fixture")
            #expect(http.statusCode == 200)
            let output = try #require((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["result"] as? [String: Any])
            #expect(output["name"] as? String == name)
            let args = try #require(output["args"] as? [String: Any])
            if !query.isEmpty {
                let q = try #require(args["query"] as? [String: Any])
                #expect(q["page"] as? Int == 2)
                #expect(q["account.id"] as? String == "alpha")
            }
            if body != nil { #expect((args["body"] as? [String: String])?["name"] == "sample.example") }
            if method == "PATCH" {
                #expect(args["path"] as? [String: String] == ["zone_id":"z", "dns_record_id":"record"])
            }
        }
    }

    @Test func r2OAuthUsesAccountJurisdictionAndCursor() async throws {
        let client = CFClient(accountID: "alpha", gateway: mcp, allowsChanges: false) { "fixture" }
        let buckets = try await client.r2Buckets(in: .eu)
        #expect(buckets.map(\.name) == ["alpha-bucket", "beta-bucket"])
    }

    @Test func latestBuildsUsesAnUntruncatedReadOnlyCall() async throws {
        let (result, _) = try await mcp.request(accountID: "alpha", method: "GET",
            path: ["accounts","alpha","builds","builds","latest"], query: [.init(name: "external_script_ids", value: "tag1,tag2")],
            body: nil, token: "fixture")
        let output = try #require((try JSONSerialization.jsonObject(with: result) as? [String: Any])?["result"] as? [String: Any])
        #expect(output["name"] as? String == "execute")
        let args = try #require(output["args"] as? [String: Any])
        #expect(args["account_id"] as? String == "alpha")
        #expect(args["truncate"] as? Bool == false)
        let code = try #require(args["code"] as? String)
        #expect(code.contains("method:'GET'") && code.contains("tag1,tag2"))
    }

    @Test func refusesPartialDataAndReportsScopeOrExpiredGrant() async throws {
        for (token, status) in [("expired",401), ("scope-challenge",403), ("refusal",403)] {
            let (data, http) = try await mcp.request(accountID: "alpha", method: "GET", path: ["zones"], query: [], body: nil, token: token)
            #expect(http.statusCode == status)
            #expect((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["success"] as? Bool == false)
            if token == "scope-challenge" { #expect(String(decoding: data, as: UTF8.self).contains("workers-ci.read")) }
        }
        for token in ["malformed", "clipped"] {
            await #expect(throws: (any Error).self) {
                _ = try await mcp.request(accountID: "alpha", method: "GET", path: ["zones"], query: [], body: nil, token: token)
            }
        }
        await #expect(throws: (any Error).self) {
            _ = try await mcp.request(accountID: "alpha", method: "GET", path: ["accounts","other","workers","scripts"], query: [], body: nil, token: "fixture")
        }
    }
}
