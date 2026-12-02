import CryptoKit
import Foundation
import os
import Testing
@testable import CloudCore

private final class LoginFixture: URLProtocol {
    static let sessionRefreshCount = OSAllocatedUnfairLock(initialState: 0)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let neon = url.host == "mcp.neon.tech"
        let upstash = url.host == "clerk.upstash.com"
        let resource = upstash ? "https://mcp.upstash.com/mcp" : neon ? "https://mcp.neon.tech/mcp?readonly=true&category=projects&secrets=none" : "https://mcp.cloudflare.com/mcp"
        let prefix = upstash ? "/oauth" : neon ? "/api" : ""
        var headers: [String: String] = ["Content-Type": "application/json"]
        var status = 400
        var response: [String: Any] = ["error": "invalid_grant"]
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1024)
            while true {
                let size = stream.read(&bytes, maxLength: bytes.count)
                if size <= 0 { break }
                data.append(bytes, count: size)
            }
        }
        if (upstash || neon || url.host == "mcp.cloudflare.com"), url.scheme == "https", request.httpMethod == "POST",
           request.value(forHTTPHeaderField: "User-Agent") == "StackTern" {
            if url.path == prefix + "/register", let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               object["token_endpoint_auth_method"] as? String == "none", object["client_secret"] == nil,
               object["redirect_uris"] as? [String] == ["http://127.0.0.1:23456/callback"] {
                status = 201
                response = ["client_id": "desktop-client"]
            }
            if url.path == prefix + "/token", let posted = String(data: data, encoding: .utf8) {
                var parts = URLComponents()
                parts.percentEncodedQuery = posted.replacingOccurrences(of: "+", with: "%20")
                func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
                if value("client_id") == "desktop-client", value("resource") == resource {
                    let verifier = value("code_verifier") ?? ""
                    let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
                        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: "=", with: "")
                    if value("grant_type") == "authorization_code", verifier.count == 43,
                       value("redirect_uri") == "http://127.0.0.1:23456/callback", value("code") == "+&" + challenge {
                        status = 200
                        response = ["access_token":"access", "refresh_token":"refresh+&", "token_type":"bearer",
                                    "expires_in":3600, "resource":resource]
                    } else if value("grant_type") == "refresh_token", ["refresh+&", "session-refresh"].contains(value("refresh_token") ?? "") {
                        if value("refresh_token") == "session-refresh" {
                            Self.sessionRefreshCount.withLock { $0 += 1 }
                            Thread.sleep(forTimeInterval: 0.02)
                        }
                        status = 200
                        response = ["access_token":"new-access", "refresh_token":"rotated", "token_type":"bearer",
                                    "expires_in":3600, "resource":resource]
                    } else if value("grant_type") == "refresh_token", value("refresh_token") == "missing" {
                        status = 200
                        response = ["access_token":"new-access", "token_type":"bearer", "expires_in":3600, "resource":resource]
                    }
                }
            }
        }
        if neon, url.absoluteString == resource, request.value(forHTTPHeaderField: "Authorization") == "Bearer new-access",
           request.value(forHTTPHeaderField: "Mcp-Name") == "list_projects",
           let rpc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let id = rpc["id"] as? String, let params = rpc["params"] as? [String: Any],
           let args = params["arguments"] as? [String: Any], rpc["method"] as? String == "tools/call",
           params["name"] as? String == "list_projects", args["org_id"] as? String == "org-fixture",
           Set(args.keys) == ["org_id"] {
            let rows = (1...125).map { ["id": "p\($0)", "name": "project \($0)"] }
            status = 200
            response = ["id": id, "jsonrpc": "2.0", "result": ["structuredContent": ["data": rows]]]
        }
        if url.absoluteString == "https://mcp.upstash.com/mcp?features=redis",
           request.value(forHTTPHeaderField: "Authorization") == "Bearer new-access",
           let rpc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let method = rpc["method"] as? String, let params = rpc["params"] as? [String: Any] {
            let id = rpc["id"] as? String ?? ""
            if method == "initialize", params["protocolVersion"] as? String == "2025-11-25" {
                headers["Mcp-Session-Id"] = "fixture-session"
                response = ["id": id, "jsonrpc": "2.0", "result": ["protocolVersion": "2025-06-18"]]
                status = 200
            } else if request.value(forHTTPHeaderField: "Mcp-Session-Id") == "fixture-session",
                      request.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2025-06-18" {
                if method == "notifications/initialized", rpc["id"] == nil { status = 202 }
                if method == "tools/call", params["name"] as? String == "redis_list_databases",
                   (params["arguments"] as? [String: Any])?.isEmpty == true {
                    let row = #"[{"database_id":"redis-1","database_name":"Trial","region":"us-east-1","state":"active"}]"#
                    status = 200
                    response = ["id": id, "jsonrpc": "2.0", "result": ["content": [["type": "text", "text": row]]]]
                }
            }
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: response))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct CloudLoginTests {
    private let callback = URL(string: "http://127.0.0.1:23456/callback")!
    private func login() -> CloudLogin {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LoginFixture.self]
        return CloudLogin(session: URLSession(configuration: configuration))
    }

    @Test func requestsOnlySelectedScopesAndRotatesRefreshToken() async throws {
        let login = login()
        let pending = try await login.begin(redirect: callback, management: false)
        let items = try #require(URLComponents(url: pending.url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(pending.url.host == "mcp.cloudflare.com")
        #expect(pending.url.path == "/authorize")
        #expect(value("code_challenge_method") == "S256")
        #expect(value("resource") == "https://mcp.cloudflare.com/mcp")
        let scopes = Set((value("scope") ?? "").split(separator: " ").map(String.init))
        #expect(scopes == ["user:read","account:read","offline_access","workers-ci.read","workers-scripts.read","workers-r2.read","dns.read","zone.read"])
        let state = try #require(value("state"))
        let challenge = try #require(value("code_challenge"))
        let grant = try await login.finish(pending, callback: callback.appending(queryItems: [
            .init(name: "state", value: state), .init(name: "code", value: "+&" + challenge),
            .init(name: "iss", value: "https://mcp.cloudflare.com")
        ]))
        #expect(grant.accessToken == "access")
        #expect(grant.expiresAt > Date())
        let renewed = try await login.refresh(grant)
        #expect(renewed.accessToken == "new-access")
        #expect(renewed.refreshToken == "rotated")
        let editor = try await login.begin(redirect: callback, management: true)
        let second = try #require(URLComponents(url: editor.url, resolvingAgainstBaseURL: false)?.queryItems)
        let editScopes = Set((second.first { $0.name == "scope" }?.value ?? "").split(separator: " ").map(String.init))
        #expect(editScopes.subtracting(scopes) == ["workers-scripts.write","workers-routes.write","dns.write","zone.write"])
        #expect(second.first { $0.name == "state" }?.value != state)
        #expect(second.first { $0.name == "code_challenge" }?.value != challenge)
    }

    @Test func neonBrowserGrantOnlyListsProjectsAtItsReadOnlyResource() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LoginFixture.self]
        let session = URLSession(configuration: configuration)
        let login = CloudLogin(provider: .neon, session: session)
        let pending = try await login.begin(redirect: callback, management: false)
        #expect(pending.url.host == "mcp.neon.tech")
        #expect(pending.url.path == "/api/authorize")
        let items = try #require(URLComponents(url: pending.url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(value("resource") == "https://mcp.neon.tech/mcp?readonly=true&category=projects&secrets=none")
        #expect(value("scope") == "read")
        #expect(value("code_challenge_method") == "S256")
        let challenge = try #require(value("code_challenge"))
        let grant = try await login.finish(pending, callback: callback.appending(queryItems: [
            .init(name: "state", value: value("state")), .init(name: "code", value: "+&" + challenge),
            .init(name: "iss", value: "https://mcp.neon.tech")
        ]))
        #expect(grant.provider == .neon)
        let renewed = try await login.refresh(grant)
        #expect(renewed.refreshToken == "rotated")
        await #expect(throws: CloudCore.CFError.self) { try await CloudLogin(session: session).refresh(grant) }
        let catalog = ServiceCatalog(session: session)
        let resources = try await catalog.neonBrowserProjects(organizationID: "org-fixture", token: renewed.accessToken)
        #expect(resources.count == 125)
        #expect(resources.last?.id == "p125")
        await #expect(throws: CloudCore.CFError.self) {
            try await catalog.neonBrowserProjects(organizationID: "org-fixture", token: "revoked")
        }
    }

    @Test func upstashBrowserRegistersWithClerkThenListsRedisOnTheMCPHost() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LoginFixture.self]
        let session = URLSession(configuration: configuration)
        let login = CloudLogin(provider: .upstash, session: session)
        let pending = try await login.begin(redirect: callback, management: false)
        #expect(pending.url.host == "clerk.upstash.com")
        #expect(pending.url.path == "/oauth/authorize")
        let items = try #require(URLComponents(url: pending.url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(value("resource") == "https://mcp.upstash.com/mcp")
        #expect(value("scope") == "openid email profile offline_access")
        let challenge = try #require(value("code_challenge"))
        let grant = try await login.finish(pending, callback: callback.appending(queryItems: [
            .init(name: "state", value: value("state")), .init(name: "code", value: "+&" + challenge),
            .init(name: "iss", value: "https://clerk.upstash.com")
        ]))
        #expect(grant.provider == .upstash)
        let renewed = try await login.refresh(grant)
        let retained = CloudGrant(clientID: "desktop-client", accessToken: "expired", refreshToken: "missing",
                                  expiresAt: .distantPast, provider: .upstash)
        #expect(try await login.refresh(retained).refreshToken == "missing")
        let catalog = ServiceCatalog(session: session)
        let resources = try await catalog.upstashBrowserDatabases(token: renewed.accessToken)
        #expect(resources.map(\.name) == ["Trial"])
        #expect(resources.first?.detail == "active · us-east-1")
        await #expect(throws: CloudCore.CFError.self) { try await catalog.upstashBrowserDatabases(token: "revoked") }
    }

    @Test func rejectsMismatchedOrDeniedCallbackBeforeExchange() async throws {
        let client = login()
        let pending = try await client.begin(redirect: callback, management: false)
        let state = try #require(URLComponents(url: pending.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value)
        let withoutIssuer: [URLQueryItem] = [.init(name: "state", value: state), .init(name: "code", value: "a")]
        let ok = withoutIssuer + [URLQueryItem(name: "iss", value: "https://mcp.cloudflare.com")]
        let cases: [(URL,String)] = [
            (URL(string: "http://127.0.0.1:23457/callback")!.appending(queryItems: ok), "回调地址不匹配"),
            (callback.appending(queryItems: ok + [.init(name: "state", value: "extra")]), "会话不匹配"),
            (callback.appending(queryItems: [.init(name: "state", value: "wrong")]), "会话不匹配"),
            (callback.appending(queryItems: withoutIssuer), "签发方不符"),
            (callback.appending(queryItems: withoutIssuer + [.init(name: "iss", value: "https://other.example")]), "签发方不符"),
            (callback.appending(queryItems: ok + [.init(name: "error", value: "access_denied")]), "未完成授权"),
            (callback.appending(queryItems: ok + [.init(name: "code", value: "extra")]), "有效的授权码")
        ]
        for (url, message) in cases {
            do {
                _ = try await client.finish(pending, callback: url)
                Issue.record("Unexpectedly accepted invalid callback")
            } catch { #expect(error.localizedDescription.contains(message)) }
        }
    }

    @Test func concurrentAccountsRefreshAndPersistSharedGrantOnce() async throws {
        let expired = CloudGrant(clientID: "desktop-client", accessToken: "expired", refreshToken: "session-refresh", expiresAt: .distantPast)
        let saved = OSAllocatedUnfairLock(initialState: [CloudGrant]())
        LoginFixture.sessionRefreshCount.withLock { $0 = 0 }
        let session = BrowserSession(grant: expired, login: login()) { grant in saved.withLock { $0.append(grant) } }
        let tokens = try await withThrowingTaskGroup(of: String.self, returning: [String].self) { tasks in
            for _ in 0..<12 { tasks.addTask { try await session.token() } }
            var values: [String] = []
            for try await token in tasks { values.append(token) }
            return values
        }
        #expect(tokens == Array(repeating: "new-access", count: 12))
        #expect(LoginFixture.sessionRefreshCount.withLock { $0 } == 1)
        #expect(saved.withLock { $0.map(\.refreshToken) } == ["rotated"])
        #expect(try await session.token() == "new-access")
    }

    @Test func persistsRotatedTokenAfterStorageRetry() async throws {
        let expired = CloudGrant(clientID: "desktop-client", accessToken: "expired", refreshToken: "refresh+&", expiresAt: .distantPast)
        let attempts = OSAllocatedUnfairLock(initialState: [String]())
        let session = BrowserSession(grant: expired, login: login()) { grant in
            let count = attempts.withLock { $0.append(grant.refreshToken); return $0.count }
            if count == 1 { throw CloudCore.CFError("Fixture storage error") }
        }
        await #expect(throws: CloudCore.CFError.self) { try await session.token() }
        #expect(try await session.token() == "new-access")
        #expect(attempts.withLock { $0 } == ["rotated", "rotated"])
    }

    @Test func reportsMissingRefreshGrant() async throws {
        let incomplete = CloudGrant(clientID: "desktop-client", accessToken: "access", refreshToken: "missing", expiresAt: Date())
        do {
            _ = try await login().refresh(incomplete)
            Issue.record("Unexpectedly accepted an incomplete grant")
        } catch { #expect(error.localizedDescription.contains("续期令牌")) }
    }
}
