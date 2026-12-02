import Foundation
import Testing
@testable import CloudCore

private final class OrganizationFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let key = request.value(forHTTPHeaderField: "Authorization")
        let orgs = [["id": "org-b", "name": "Staging"], ["id": "org-a", "name": "Production"]]
        var status = 401
        var body: Any = [:] as [String: String]
        if url.host == "console.neon.tech", request.httpMethod == "GET" {
            switch (url.path, key) {
            case ("/api/v2/auth", "Bearer personal"):
                status = 200; body = ["auth_method": "api_key_user", "account_id": "user-one"]
            case ("/api/v2/users/me/organizations", "Bearer personal"):
                status = 200; body = ["organizations": orgs]
            case ("/api/v2/auth", "Bearer organization"), ("/api/v2/auth", "Bearer project"):
                status = 200; body = ["auth_method": "api_key_org", "account_id": "org-b"]
            case ("/api/v2/organizations/org-b", "Bearer organization"):
                status = 200; body = orgs[0]
            case ("/api/v2/organizations/org-b", "Bearer project"): status = 403
            default: break
            }
        } else if url.absoluteString == "https://mcp.neon.tech/mcp?readonly=true&category=projects&secrets=none",
                  request.value(forHTTPHeaderField: "Mcp-Name") == "list_organizations" {
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 1024)
                while true {
                    let n = stream.read(&bytes, maxLength: bytes.count)
                    if n <= 0 { break }
                    data.append(bytes, count: n)
                }
            }
            let rpc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let params = rpc["params"] as? [String: Any]
            if let id = rpc["id"], (params?["arguments"] as? [String: String]) == [:] {
                var result: [String: Any] = [:]
                switch key {
                case "Bearer structured": status = 200; result = ["structuredContent": ["data": orgs]]
                case "Bearer rendered":
                    status = 200
                    let text = String(decoding: try! JSONSerialization.data(withJSONObject: orgs), as: UTF8.self)
                    result = ["content": [["type": "text", "text": text]]]
                case "Bearer masked-secret":
                    status = 200
                    result = ["isError": true, "content": [["type": "text", "text": "permission denied for masked-secret"]]]
                default: break
                }
                body = ["jsonrpc": "2.0", "id": id, "result": result]
            }
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                            headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct NeonOrganizationTests {
    private var catalog: ServiceCatalog {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OrganizationFixture.self]
        return ServiceCatalog(session: .init(configuration: config))
    }

    @Test func restDiscoversPersonalOrganizationAndRestrictedKeys() async throws {
        let personal = try await catalog.neonOrganizations(token: "personal", browser: false)
        #expect(personal.map(\.id) == ["org-a", "org-b"])
        #expect(try await catalog.neonOrganizations(token: "organization", browser: false) == [.init(id: "org-b", name: "Staging")])
        #expect(try await catalog.neonOrganizations(token: "project", browser: false) == [.init(id: "org-b", name: "org-b")])
        await #expect(throws: CloudCore.CFError.self) { try await catalog.neonOrganizations(token: "invalid", browser: false) }
    }

    @Test func browserUsesReadOnlyToolAndPreservesSafeServiceErrors() async throws {
        let structured = try await catalog.neonOrganizations(token: "structured", browser: true)
        let rendered = try await catalog.neonOrganizations(token: "rendered", browser: true)
        #expect(structured.map(\.id) == ["org-a", "org-b"])
        #expect(structured == rendered)
        do {
            _ = try await catalog.neonOrganizations(token: "masked-secret", browser: true)
            Issue.record("Tool error was accepted")
        } catch {
            #expect(error.localizedDescription.contains("permission denied"))
            #expect(!error.localizedDescription.contains("masked-secret"))
        }
    }
}
