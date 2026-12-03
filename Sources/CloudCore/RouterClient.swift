import Foundation
import Network
import CFNetwork

private func routerText(_ zh: String, _ en: String) -> String {
    AppLanguage.current.resolved == .english ? en : zh
}

public enum RouterClientError: LocalizedError, Sendable, Equatable {
    case invalidConfiguration(String), offline(String), permission(String), unavailable(String)
    case invalidResponse(String), selection(String), unverified(String)
    case tls(String), transportPolicy(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidConfiguration(text): return text
        case let .offline(source): return source + routerText(" 无法连接，请检查网络和代理。", " is unreachable. Check the connection and proxy.")
        case let .permission(source): return source + routerText(" 拒绝访问，请检查凭据和权限。", " denied access. Check credentials and permissions.")
        case let .unavailable(source): return source + routerText(" 不可用。", " is unavailable.")
        case let .tls(source): return source + routerText(" 的 TLS 验证失败。请检查设备或代理的证书信任、主机名和有效期。", " failed TLS validation. Check the device or proxy certificate trust, hostname, and validity.")
        case let .transportPolicy(source): return source + routerText(" 的连接被 macOS 传输安全策略拒绝。请使用受信任的 HTTPS 地址。", " was blocked by macOS App Transport Security. Use a trusted HTTPS address.")
        case let .invalidResponse(source): return source + routerText(" 返回了无法验证的响应。", " returned an invalid response.")
        case let .selection(text): return text
        case let .unverified(source): return source + routerText(" 切换结果未确认，请刷新后核对。", " selection could not be verified. Refresh to confirm the current node.")
        }
    }
}

public struct RouterConfiguration: Codable, Equatable, Sendable {
    public var rpcURL, username, controllerURL, forwardProxyURL: String
    public var plugins: [String]

    public init(rpcURL: String, username: String, controllerURL: String = "", forwardProxyURL: String = "", plugins: [String] = []) {
        self.rpcURL = rpcURL
        self.username = username
        self.controllerURL = controllerURL
        self.forwardProxyURL = forwardProxyURL
        self.plugins = plugins
    }

    public func validate() throws {
        guard !rpcURL.isEmpty || !controllerURL.isEmpty else {
            throw RouterClientError.invalidConfiguration(routerText("请填写路由器或控制器地址。", "Enter a router or controller address."))
        }
        if !rpcURL.isEmpty {
            _ = try Self.endpoint(rpcURL)
            guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw RouterClientError.invalidConfiguration(routerText("请填写路由器用户名。", "Enter the router username."))
            }
        }
        if !controllerURL.isEmpty { _ = try Self.endpoint(controllerURL) }
        if !forwardProxyURL.isEmpty { _ = try Self.endpoint(forwardProxyURL, proxy: true) }
    }

    fileprivate static func endpoint(_ text: String, proxy: Bool = false) throws -> URLComponents {
        let error = RouterClientError.invalidConfiguration(proxy
            ? routerText("转发代理需要不含凭据或路径的 HTTP、HTTPS 或 SOCKS5 地址。", "Enter an HTTP, HTTPS or SOCKS5 proxy without credentials or a path.")
            : routerText("请输入不含凭据、查询或片段的完整 HTTP(S) 地址。", "Enter a full HTTP(S) address without credentials, a query or a fragment."))
        guard !text.contains(where: { $0.isWhitespace || $0 == "\\" }),
              let value = URLComponents(string: text), let scheme = value.scheme?.lowercased(),
              (proxy ? ["http","https","socks5"] : ["http","https"]).contains(scheme),
              let host = value.host, !host.isEmpty,
              value.user == nil, value.password == nil, value.query == nil, value.fragment == nil,
              let url = value.url, url.host != nil else { throw error }
        if let port = value.port, !(1...65535).contains(port) { throw error }
        let path = value.percentEncodedPath
        guard let decoded = path.removingPercentEncoding, !decoded.contains("\\"),
              !decoded.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !decoded.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw error }
        if proxy && !["", "/"].contains(path) { throw error }
        return value
    }
}

public enum RouterEndpointStatus: String, Sendable, Equatable {
    case notConfigured, online, partial, permissionDenied, offline, unavailable
}

public struct RouterBoard: Sendable, Equatable {
    public let hostname, model, firmware: String?
    public init(hostname: String? = nil, model: String? = nil, firmware: String? = nil) {
        self.hostname = hostname; self.model = model; self.firmware = firmware
    }
}

public struct RouterInterface: Identifiable, Sendable, Equatable {
    public let name: String
    public let up: Bool?
    public let protocolName: String?
    public let addresses: [String]
    public var id: String { name }
    public init(name: String, up: Bool? = nil, protocolName: String? = nil, addresses: [String] = []) {
        self.name = name; self.up = up; self.protocolName = protocolName; self.addresses = addresses
    }
}

public struct RouterPlugin: Identifiable, Sendable, Equatable {
    public let name: String
    public let running, enabled: Bool?
    public var id: String { name }
    public init(name: String, running: Bool? = nil, enabled: Bool? = nil) { self.name = name; self.running = running; self.enabled = enabled }
}

public struct RouterProxyGroup: Identifiable, Sendable, Equatable {
    public let name, type: String
    public let selected: String?
    public let nodes: [String]
    public var id: String { name }
    public var resourceID: String { "selector:" + name }
    public var isSelectable: Bool { type == "Selector" && !nodes.isEmpty }
    public init(name: String, type: String, selected: String? = nil, nodes: [String] = []) {
        self.name = name; self.type = type; self.selected = selected; self.nodes = nodes
    }
}

public struct RouterController: Sendable, Equatable {
    public let version: String?
    public let groups: [RouterProxyGroup]
    public let issues: [String]
    public init(version: String? = nil, groups: [RouterProxyGroup] = [], issues: [String] = []) {
        self.version = version; self.groups = groups; self.issues = issues
    }
}

public struct RouterSnapshot: Sendable, Equatable {
    public var board: RouterBoard?
    public var uptime: Int?
    public var interfaces: [RouterInterface]
    public var plugins: [RouterPlugin]
    public var controllerVersion: String?
    public var groups: [RouterProxyGroup]
    public var issues: [String]
    public var rpcStatus, controllerStatus: RouterEndpointStatus
    public init(board: RouterBoard? = nil, uptime: Int? = nil, interfaces: [RouterInterface] = [], plugins: [RouterPlugin] = [],
                controllerVersion: String? = nil, groups: [RouterProxyGroup] = [], issues: [String] = [],
                rpcStatus: RouterEndpointStatus = .notConfigured, controllerStatus: RouterEndpointStatus = .notConfigured) {
        self.board = board; self.uptime = uptime; self.interfaces = interfaces; self.plugins = plugins
        self.controllerVersion = controllerVersion; self.groups = groups; self.issues = issues
        self.rpcStatus = rpcStatus; self.controllerStatus = controllerStatus
    }
    public var resources: [ServiceResource] {
        var rows: [ServiceResource] = []
        if board != nil || uptime != nil || [.online, .partial].contains(rpcStatus) {
            var details = [board?.model, board?.firmware].compactMap { $0 }
            if let uptime {
                let duration = Duration.seconds(uptime).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow).locale(L10n.locale))
                details.append(routerText("运行 ", "Uptime ") + duration)
            }
            rows.append(.init(id: "router:board", name: board?.hostname ?? routerText("路由器", "Router"), detail: details.joined(separator: " · ")))
        }
        let unknown = routerText("未知", "Unknown")
        rows += interfaces.map { item in
            let state = item.up.map { $0 ? routerText("在线", "Up") : routerText("离线", "Down") } ?? unknown
            return .init(id: "interface:" + item.name, name: item.name, detail: ([state, item.protocolName].compactMap { $0 } + item.addresses).joined(separator: " · "))
        }
        rows += plugins.map { item in
            let state = item.running.map { $0 ? routerText("运行中", "Running") : routerText("已停止", "Stopped") } ?? unknown
            let boot = item.enabled.map { $0 ? routerText("已启用自启动", "Enabled at boot") : routerText("已禁用自启动", "Disabled at boot") }
            return .init(id: "plugin:" + item.name, name: item.name, detail: [state, boot].compactMap { $0 }.joined(separator: " · "))
        }
        if controllerVersion != nil || [.online, .partial].contains(controllerStatus) {
            rows.append(.init(id: "controller:version", name: "Mihomo / Clash", detail: controllerVersion ?? routerText("版本未知", "Version unknown")))
        }
        rows += groups.map { .init(id: $0.resourceID, name: $0.name, detail: [$0.type, $0.selected].compactMap { $0 }.joined(separator: " · ")) }
        return rows
    }
}

public final class RouterClient: Sendable {
    private let config: RouterConfiguration
    private let password, secret: String
    private let session: URLSession
    private let rpcEndpoint, controllerBase: URL?
    private static let anonymous = String(repeating: "0", count: 32)

    public init(configuration: RouterConfiguration, password: String, controllerSecret: String = "", session: URLSession? = nil) throws {
        try configuration.validate()
        guard !controllerSecret.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw RouterClientError.invalidConfiguration(routerText("控制器密钥含无效字符。", "The controller secret contains invalid characters."))
        }
        self.config = configuration; self.password = password; secret = controllerSecret
        if configuration.rpcURL.isEmpty { rpcEndpoint = nil } else {
            let endpoint = try RouterConfiguration.endpoint(configuration.rpcURL).url!
            rpcEndpoint = endpoint.lastPathComponent == "ubus" ? endpoint : endpoint.appending(component: "ubus")
        }
        controllerBase = configuration.controllerURL.isEmpty ? nil : try RouterConfiguration.endpoint(configuration.controllerURL).url
        let network = session?.configuration ?? URLSessionConfiguration.ephemeral
        network.httpAdditionalHeaders = nil; network.httpCookieStorage = nil; network.httpShouldSetCookies = false
        network.urlCredentialStorage = nil; network.urlCache = nil
        network.timeoutIntervalForRequest = 8; network.timeoutIntervalForResource = 12
        network.waitsForConnectivity = false
        if !configuration.forwardProxyURL.isEmpty {
            let proxy = try RouterConfiguration.endpoint(configuration.forwardProxyURL, proxy: true)
            let secure = proxy.scheme?.lowercased() == "https"
            let socks = proxy.scheme?.lowercased() == "socks5"
            let port = NWEndpoint.Port(rawValue: UInt16(proxy.port ?? (secure ? 443 : socks ? 1080 : 80)))!
            let host = proxy.host!.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let endpoint = NWEndpoint.hostPort(host: .init(host), port: port)
            var connection = socks ? ProxyConfiguration(socksv5Proxy: endpoint)
                : ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: secure ? NWProtocolTLS.Options() : nil)
            connection.allowFailover = false
            network.proxyConfigurations = [connection]
        } else {
            network.proxyConfigurations = []
            network.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: false, kCFNetworkProxiesHTTPSEnable as String: false,
                kCFNetworkProxiesSOCKSEnable as String: false, kCFNetworkProxiesProxyAutoConfigEnable as String: false,
                kCFNetworkProxiesProxyAutoDiscoveryEnable as String: false
            ]
        }
        self.session = URLSession(configuration: network, delegate: NoRedirect(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    private func receive(_ request: URLRequest, source: String) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch {
            try Task.checkCancellation()
            if let networkError = error as? URLError {
                switch networkError.code {
                case .appTransportSecurityRequiresSecureConnection: throw RouterClientError.transportPolicy(source)
                case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                     .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRequired,
                     .clientCertificateRejected: throw RouterClientError.tls(source)
                case .userAuthenticationRequired: throw RouterClientError.permission(source)
                default: break
                }
            }
            throw RouterClientError.offline(source)
        }
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw RouterClientError.invalidResponse(source) }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403, 407: throw RouterClientError.permission(source)
        default: throw RouterClientError.unavailable(source + " (HTTP " + String(http.statusCode) + ")")
        }
    }

    private typealias Object = [String: Any]

    private func rpc(_ token: String, _ object: String, _ method: String, _ args: Object = [:]) async throws -> Object {
        let source = object + "." + method
        guard let rpcEndpoint else { throw RouterClientError.unavailable("OpenWrt") }
        var request = URLRequest(url: rpcEndpoint, timeoutInterval: 8)
        let id = Int.random(in: 1...Int(Int32.max))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": "call",
                                                                     "params": [token, object, method, args]] as Object)
        let data = try await receive(request, source: source)
        guard let reply = (try? JSONSerialization.jsonObject(with: data)) as? Object,
              reply["jsonrpc"] as? String == "2.0", reply["id"] as? Int == id else { throw RouterClientError.invalidResponse(source) }
        if let error = reply["error"] as? Object, let code = error["code"] as? Int {
            if [-32001, -32002].contains(code) { throw RouterClientError.permission(source) }
            throw RouterClientError.unavailable(source + " (RPC " + String(code) + ")")
        }
        guard let result = reply["result"] as? [Any], let code = result.first as? Int else { throw RouterClientError.invalidResponse(source) }
        if code == 6 { throw RouterClientError.permission(source) }
        if code != 0 { throw RouterClientError.unavailable(source + " (ubus " + String(code) + ")") }
        guard result.count == 2, let payload = result[1] as? Object else { throw RouterClientError.invalidResponse(source) }
        return payload
    }

    private func routerSnapshot() async throws -> RouterSnapshot {
        let login = try await rpc(Self.anonymous, "session", "login", ["username": config.username, "password": password])
        guard let token = login["ubus_rpc_session"] as? String, token != Self.anonymous, token.count == 32,
              token.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw RouterClientError.invalidResponse("session.login")
        }
        var result = RouterSnapshot(rpcStatus: .online)
        func optional(_ object: String, _ method: String) async throws -> Object? {
            do { return try await rpc(token, object, method) }
            catch let error as RouterClientError { result.issues.append(error.localizedDescription); return nil }
        }
        if let raw = try await optional("system", "board") {
            let release = raw["release"] as? Object
            let version = release?["description"] as? String ?? [release?["distribution"], release?["version"]].compactMap { $0 as? String }.joined(separator: " ")
            result.board = .init(hostname: raw["hostname"] as? String, model: raw["model"] as? String ?? raw["board_name"] as? String,
                                 firmware: version.isEmpty ? nil : version)
        }
        if let info = try await optional("system", "info") {
            if let uptime = info["uptime"] as? Int, uptime >= 0 { result.uptime = uptime }
            else { result.issues.append(RouterClientError.invalidResponse("system.info").localizedDescription) }
        }
        if let dump = try await optional("network.interface", "dump") {
            if let rows = dump["interface"] as? [Object] {
                for row in rows {
                    guard let name = row["interface"] as? String, !name.isEmpty else {
                        result.issues.append(RouterClientError.invalidResponse("network.interface.dump").localizedDescription)
                        continue
                    }
                    let detail = row["up"] == nil ? (try await optional("network.interface." + name, "status") ?? row) : row
                    result.interfaces.append(Self.interface(name, detail))
                }
            } else { result.issues.append(RouterClientError.invalidResponse("network.interface.dump").localizedDescription) }
        }
        let services = try await optional("service", "list")
        let rc = try await optional("rc", "list")
        let names = config.plugins.isEmpty ? Set((services ?? [:]).keys).union((rc ?? [:]).keys) : Set(config.plugins)
        for name in names.sorted() {
            let instances = (services?[name] as? Object)?["instances"] as? [String: Object]
            let flags = instances?.values.compactMap { $0["running"] as? Bool } ?? []
            let run = flags.contains(true) ? true : (flags.count == instances?.count && !flags.isEmpty ? false : nil)
            let script = rc?[name] as? Object
            result.plugins.append(.init(name: name, running: run ?? script?["running"] as? Bool, enabled: script?["enabled"] as? Bool))
        }
        if !result.issues.isEmpty { result.rpcStatus = .partial }
        return result
    }

    private static func interface(_ name: String, _ row: Object) -> RouterInterface {
        let addresses = ["ipv4-address", "ipv6-address"].flatMap { key in
            (row[key] as? [Object] ?? []).compactMap { address -> String? in
                guard let ip = address["address"] as? String else { return nil }
                return ip + ((address["mask"] as? Int).map { "/" + String($0) } ?? "")
            }
        }
        return .init(name: name, up: row["up"] as? Bool, protocolName: row["proto"] as? String, addresses: addresses)
    }

    private func control(_ endpoint: String, group: String? = nil, node: String? = nil) async throws -> Data {
        guard let base = controllerBase, var url = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw RouterClientError.unavailable("Mihomo")
        }
        var path = url.percentEncodedPath
        if !path.hasSuffix("/") { path += "/" }
        path += endpoint
        if let group {
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            guard !group.isEmpty, !group.contains("\\"), !group.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  !group.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
                  let encoded = group.addingPercentEncoding(withAllowedCharacters: allowed) else {
                throw RouterClientError.selection(routerText("策略组名称无效。", "Invalid proxy group name."))
            }
            path += "/" + encoded
        }
        url.percentEncodedPath = path
        guard let target = url.url else { throw RouterClientError.invalidResponse("Mihomo") }
        var request = URLRequest(url: target, timeoutInterval: 8)
        if !secret.isEmpty { request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization") }
        if let node {
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["name": node])
        }
        return try await receive(request, source: "Mihomo /" + endpoint)
    }

    private struct Proxy: Decodable {
        let type: String
        let name, now: String?
        let all: [String]?
    }

    private func groups() async throws -> [RouterProxyGroup] {
        struct List: Decodable { let proxies: [String: Proxy] }
        let data = try await control("proxies")
        guard let list = try? JSONDecoder().decode(List.self, from: data) else { throw RouterClientError.invalidResponse("Mihomo /proxies") }
        return try list.proxies.compactMap { key, proxy in
            guard let nodes = proxy.all else {
                if proxy.type == "Selector" { throw RouterClientError.invalidResponse("Mihomo /proxies") }
                return nil
            }
            return RouterProxyGroup(name: key, type: proxy.type, selected: proxy.now, nodes: nodes)
        }.sorted { $0.name < $1.name }
    }

    public func controller() async throws -> RouterController {
        struct Version: Decodable { let version: String }
        let groups = try await groups()
        do {
            let data = try await control("version")
            guard let version = try? JSONDecoder().decode(Version.self, from: data) else { throw RouterClientError.invalidResponse("Mihomo /version") }
            return RouterController(version: version.version, groups: groups)
        } catch let error as RouterClientError { return RouterController(groups: groups, issues: [error.localizedDescription]) }
    }

    public func select(group: String, node: String) async throws -> RouterProxyGroup {
        guard let choice = try await groups().first(where: { $0.name == group }), choice.isSelectable, choice.nodes.contains(node) else {
            throw RouterClientError.selection(routerText("请选择 Selector 组内当前存在的节点。", "Choose a current node in a Selector group."))
        }
        try Task.checkCancellation()
        do { _ = try await control("proxies", group: group, node: node) }
        catch RouterClientError.offline { throw RouterClientError.unverified("Mihomo") }
        do {
            let data = try await control("proxies", group: group)
            let value = try JSONDecoder().decode(Proxy.self, from: data)
            guard value.name == group, value.type == "Selector", value.now == node, let nodes = value.all, nodes.contains(node) else {
                throw RouterClientError.unverified("Mihomo")
            }
            return RouterProxyGroup(name: group, type: value.type, selected: value.now, nodes: nodes)
        } catch { throw RouterClientError.unverified("Mihomo") }
    }

    public func snapshot(requireAllEndpoints: Bool = false) async throws -> RouterSnapshot {
        var result = RouterSnapshot()
        var firstFailure: RouterClientError?
        if rpcEndpoint != nil {
            do { result = try await routerSnapshot() }
            catch let error as RouterClientError {
                if requireAllEndpoints { throw error }
                result.rpcStatus = Self.status(error)
                firstFailure = error
                result.issues.append(error.localizedDescription)
            }
        }
        if controllerBase != nil {
            do {
                let value = try await controller()
                result.controllerVersion = value.version; result.groups = value.groups
                result.controllerStatus = value.issues.isEmpty ? .online : .partial
                result.issues += value.issues
            } catch let error as RouterClientError {
                if requireAllEndpoints { throw error }
                result.controllerStatus = Self.status(error)
                firstFailure = firstFailure ?? error
                result.issues.append(error.localizedDescription)
            }
        }
        if let firstFailure, ![result.rpcStatus, result.controllerStatus].contains(where: { $0 == .online || $0 == .partial }) {
            throw firstFailure
        }
        return result
    }

    private static func status(_ error: RouterClientError) -> RouterEndpointStatus {
        switch error { case .offline: return .offline; case .permission: return .permissionDenied; default: return .unavailable }
    }
}
