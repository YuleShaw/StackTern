import CryptoKit
import Foundation

public enum LoginProvider: String, Codable, Sendable {
    case cloudflare, neon, upstash

    var name: String {
        switch self { case .cloudflare: return "Cloudflare"; case .neon: return "Neon"; case .upstash: return "Upstash" }
    }
    var issuer: String {
        switch self {
        case .cloudflare: return "https://mcp.cloudflare.com"
        case .neon: return "https://mcp.neon.tech"
        case .upstash: return "https://clerk.upstash.com"
        }
    }
    var resource: String {
        switch self {
        case .cloudflare: return issuer + "/mcp"
        case .neon: return issuer + "/mcp?readonly=true&category=projects&secrets=none"
        case .upstash: return "https://mcp.upstash.com/mcp"
        }
    }
    var endpoints: String {
        switch self { case .cloudflare: return issuer; case .neon: return issuer + "/api"; case .upstash: return issuer + "/oauth" }
    }
}

public struct CloudGrant: Codable, Sendable {
    public let clientID: String
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date
    public var provider: LoginProvider? = nil
}

public struct CloudAuthorization: Sendable {
    public let url: URL
    fileprivate let provider: LoginProvider
    fileprivate let clientID: String
    fileprivate let redirect: URL
    fileprivate let state: String
    fileprivate let verifier: String
}

public struct CloudLogin: Sendable {
    public let provider: LoginProvider
    private let session: URLSession

    public init(provider: LoginProvider = .cloudflare, session: URLSession = CFClient.transport) {
        self.provider = provider
        self.session = session
    }

    public func begin(redirect: URL, management: Bool) async throws -> CloudAuthorization {
        guard let target = URLComponents(url: redirect, resolvingAgainstBaseURL: false),
              target.scheme == "http", target.host == "127.0.0.1", let port = target.port,
              (1...65535).contains(port), target.percentEncodedPath == "/callback", target.user == nil,
              target.password == nil, target.query == nil, target.fragment == nil else {
            throw CFError("\(provider.name) 登录需要本机回调地址。")
        }
        var scopes: [String]
        switch provider {
        case .neon: scopes = ["read"]
        case .upstash: scopes = ["openid", "email", "profile", "offline_access"]
        case .cloudflare:
            scopes = ["user:read", "account:read", "offline_access", "workers-scripts.read", "workers-ci.read", "workers-r2.read", "zone.read", "dns.read"]
            if management { scopes += ["workers-scripts.write", "workers-routes.write", "dns.write", "zone.write"] }
        }
        let registration: [String: Any] = [
            "client_name": "StackTern for macOS",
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
              !client.client_id.isEmpty else { throw CFError("\(provider.name) 未返回有效的客户端 ID。") }
        let verifier = Self.randomValue()
        let state = Self.randomValue()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var auth = URLComponents(string: provider.endpoints + "/authorize")!
        auth.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: client.client_id),
            .init(name: "redirect_uri", value: redirect.absoluteString),
            .init(name: "scope", value: scopes.joined(separator: " ")),
            .init(name: "resource", value: provider.resource),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "state", value: state)
        ]
        guard let url = auth.url else { throw CFError("无法生成 \(provider.name) 授权地址。") }
        return CloudAuthorization(url: url, provider: provider, clientID: client.client_id, redirect: redirect, state: state, verifier: verifier)
    }

    public func finish(_ pending: CloudAuthorization, callback: URL) async throws -> CloudGrant {
        guard pending.provider == provider else { throw CFError("授权服务不匹配。") }
        guard var parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.fragment == nil, let query = parts.queryItems else { throw CFError("无效的授权回调。") }
        parts.query = nil
        guard parts.url?.absoluteString == pending.redirect.absoluteString else { throw CFError("授权回调地址不匹配。") }
        func values(_ name: String) -> [String?] { query.filter { $0.name == name }.map(\.value) }
        guard values("state") == [pending.state] else { throw CFError("授权会话不匹配，请重新登录。") }
        // These providers advertise RFC 9207 issuer identification for every response.
        guard values("iss") == [provider.issuer] else { throw CFError("授权响应的签发方不符。") }
        if !values("error").isEmpty { throw CFError("\(provider.name) 未完成授权，请重新登录。") }
        let codes = values("code")
        guard codes.count == 1, let code = codes[0], !code.isEmpty else { throw CFError("\(provider.name) 未返回有效的授权码。") }
        return try await tokens([
            "grant_type": "authorization_code", "code": code, "code_verifier": pending.verifier,
            "redirect_uri": pending.redirect.absoluteString
        ], clientID: pending.clientID)
    }

    public func refresh(_ grant: CloudGrant) async throws -> CloudGrant {
        guard (grant.provider ?? .cloudflare) == provider else { throw CFError("授权服务不匹配。") }
        guard !grant.refreshToken.isEmpty else { throw CFError("登录凭据缺少续期令牌，请重新登录。") }
        return try await tokens(["grant_type": "refresh_token", "refresh_token": grant.refreshToken], clientID: grant.clientID)
    }

    private func tokens(_ fields: [String: String], clientID: String) async throws -> CloudGrant {
        var all = fields
        all["client_id"] = clientID
        all["resource"] = provider.resource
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
              reply.resource == nil || reply.resource == provider.resource else { throw CFError("\(provider.name) 返回了无效的登录凭据。") }
        // Clerk may retain the current token on refresh. Cloudflare and Neon rotate it.
        let retained = provider == .upstash && fields["grant_type"] == "refresh_token" ? fields["refresh_token"] : nil
        guard let rotated = reply.refresh_token ?? retained, !rotated.isEmpty else {
            throw CFError("\(provider.name) 未返回续期令牌，请重新登录并允许离线访问。")
        }
        return CloudGrant(clientID: clientID, accessToken: reply.access_token, refreshToken: rotated,
                          expiresAt: Date().addingTimeInterval(TimeInterval(reply.expires_in)), provider: provider)
    }

    private func post(_ path: String, body: Data, contentType: String) async throws -> Data {
        let url = URL(string: provider.endpoints + "/" + path)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
        request.httpMethod = "POST"
        request.setValue("StackTern", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, response.url == url else { throw CFError("无法确认 \(provider.name) 授权服务响应。") }
        guard (200..<300).contains(http.statusCode) else {
            struct Failure: Decodable { let error: String }
            let error = try? JSONDecoder().decode(Failure.self, from: data)
            if error?.error == "invalid_grant" { throw CFError("\(provider.name) 授权已失效，请重新登录。") }
            throw CFError("\(provider.name) 授权服务返回 HTTP \(http.statusCode)，请重试。")
        }
        return data
    }

    private static func randomValue() -> String { base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })) }
    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
