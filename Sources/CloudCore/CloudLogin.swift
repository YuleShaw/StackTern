import CryptoKit
import Foundation

public struct CloudGrant: Codable, Sendable {
    public let clientID: String
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date
}

public struct CloudAuthorization: Sendable {
    public let url: URL
    fileprivate let clientID: String
    fileprivate let redirect: URL
    fileprivate let state: String
    fileprivate let verifier: String
}

public struct CloudLogin: Sendable {
    private static let issuer = "https://mcp.cloudflare.com"
    private static let resource = issuer + "/mcp"
    private let session: URLSession

    public init(session: URLSession = CFClient.transport) { self.session = session }

    public func begin(redirect: URL, management: Bool) async throws -> CloudAuthorization {
        guard let target = URLComponents(url: redirect, resolvingAgainstBaseURL: false),
              target.scheme == "http", target.host == "127.0.0.1", let port = target.port,
              (1...65535).contains(port), target.percentEncodedPath == "/callback", target.user == nil,
              target.password == nil, target.query == nil, target.fragment == nil else {
            throw CFError("Cloudflare 登录需要本机回调地址。")
        }
        var scopes = ["user:read", "account:read", "offline_access", "workers-scripts.read", "workers-ci.read", "zone.read", "dns.read"]
        if management { scopes += ["workers-scripts.write", "workers-routes.write", "dns.write", "zone.write"] }
        let registration: [String: Any] = [
            "client_name": "EdgeDesk for macOS",
            "application_type": "native",
            "redirect_uris": [redirect.absoluteString],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
            "scope": scopes.joined(separator: " ")
        ]
        let data = try await post("register", body: JSONSerialization.data(withJSONObject: registration), contentType: "application/json")
        struct RegisteredClient: Decodable { let client_id: String }
        guard let client = try? JSONDecoder().decode(RegisteredClient.self, from: data),
              !client.client_id.isEmpty else { throw CFError("Cloudflare 未返回有效的客户端 ID。") }
        let verifier = Self.randomValue()
        let state = Self.randomValue()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var auth = URLComponents(string: Self.issuer + "/authorize")!
        auth.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: client.client_id),
            .init(name: "redirect_uri", value: redirect.absoluteString),
            .init(name: "scope", value: scopes.joined(separator: " ")),
            .init(name: "resource", value: Self.resource),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "state", value: state)
        ]
        guard let url = auth.url else { throw CFError("无法生成 Cloudflare 授权地址。") }
        return CloudAuthorization(url: url, clientID: client.client_id, redirect: redirect, state: state, verifier: verifier)
    }

    public func finish(_ pending: CloudAuthorization, callback: URL) async throws -> CloudGrant {
        guard var parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.fragment == nil, let query = parts.queryItems else { throw CFError("无效的授权回调。") }
        parts.query = nil
        guard parts.url?.absoluteString == pending.redirect.absoluteString else { throw CFError("授权回调地址不匹配。") }
        func values(_ name: String) -> [String?] { query.filter { $0.name == name }.map(\.value) }
        guard values("state") == [pending.state] else { throw CFError("授权会话不匹配，请重新登录。") }
        // The Cloudflare server advertises RFC 9207 issuer identification for every response.
        guard values("iss") == [Self.issuer] else { throw CFError("授权响应的签发方不符。") }
        if !values("error").isEmpty { throw CFError("Cloudflare 未完成授权，请重新登录。") }
        let codes = values("code")
        guard codes.count == 1, let code = codes[0], !code.isEmpty else { throw CFError("Cloudflare 未返回有效的授权码。") }
        return try await tokens([
            "grant_type": "authorization_code", "code": code, "code_verifier": pending.verifier,
            "redirect_uri": pending.redirect.absoluteString
        ], clientID: pending.clientID)
    }

    public func refresh(_ grant: CloudGrant) async throws -> CloudGrant {
        guard !grant.refreshToken.isEmpty else { throw CFError("登录凭据缺少续期令牌，请重新登录。") }
        return try await tokens(["grant_type": "refresh_token", "refresh_token": grant.refreshToken], clientID: grant.clientID)
    }

    private func tokens(_ fields: [String: String], clientID: String) async throws -> CloudGrant {
        var all = fields
        all["client_id"] = clientID
        all["resource"] = Self.resource
        // URL query encoders may leave '+' literal, which form decoders interpret as a space.
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let form = all.sorted { $0.key < $1.key }.map {
            "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)"
        }.joined(separator: "&")
        let data = try await post("token", body: Data(form.utf8), contentType: "application/x-www-form-urlencoded")
        struct TokenReply: Decodable {
            let token_type: String
            let access_token: String
            let refresh_token: String?
            let expires_in: Int
            let resource: String?
        }
        guard let reply = try? JSONDecoder().decode(TokenReply.self, from: data),
              reply.token_type.lowercased() == "bearer", !reply.access_token.isEmpty, reply.expires_in > 0,
              reply.resource == nil || reply.resource == Self.resource else { throw CFError("Cloudflare 返回了无效的登录凭据。") }
        // This provider rotates refresh tokens. Persisting a superseded one loses the connection.
        guard let rotated = reply.refresh_token, !rotated.isEmpty else {
            throw CFError("Cloudflare 未返回续期令牌，请重新登录并允许离线访问。")
        }
        return CloudGrant(clientID: clientID, accessToken: reply.access_token, refreshToken: rotated,
                          expiresAt: Date().addingTimeInterval(TimeInterval(reply.expires_in)))
    }

    private func post(_ path: String, body: Data, contentType: String) async throws -> Data {
        let url = URL(string: Self.issuer + "/" + path)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
        request.httpMethod = "POST"
        request.setValue("EdgeDesk/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, response.url == url else { throw CFError("无法确认 Cloudflare 授权服务响应。") }
        guard (200..<300).contains(http.statusCode) else {
            struct Failure: Decodable { let error: String }
            let error = try? JSONDecoder().decode(Failure.self, from: data)
            if error?.error == "invalid_grant" { throw CFError("Cloudflare 授权已失效，请重新登录。") }
            throw CFError("Cloudflare 授权服务返回 HTTP \(http.statusCode)，请重试。")
        }
        return data
    }

    private static func randomValue() -> String { base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })) }
    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
