import Foundation
import Testing
@testable import CloudCore

private final class RouterFixture: URLProtocol {
    struct Exchange {
        let host, method, path: String
        let body: Data
        let authorization: String?
    }
    static let lock = NSLock()
    static var exchanges: [Exchange] = []
    static let sessionID = String(repeating: "b", count: 32)
    static let group = "自动 / HK ?#%"
    static let primary = "Node 1"
    static let secondary = "节点 二"
    static func calls(_ host: String) -> [Exchange] { lock.withLock { exchanges.filter { $0.host == host } } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    private func read() -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 512)
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            guard count > 0 else { return data }; data.append(bytes, count: count)
        }
    }

    override func startLoading() {
        let url = request.url!, method = request.httpMethod!, host = url.host!
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)!.percentEncodedPath
        let data = read()
        let auth = request.value(forHTTPHeaderField: "Authorization")
        Self.lock.withLock { Self.exchanges.append(.init(host: host, method: method, path: path, body: data, authorization: auth)) }
        var status = 200
        var result: Any = [:]
        var headers = ["Content-Type": "application/json"]
        let errors: [String: URLError.Code] = ["down.test": .notConnectedToInternet, "tls.test": .serverCertificateUntrusted,
                                               "policy.test": .appTransportSecurityRequiresSecureConnection]
        if let error = errors[host] {
            client?.urlProtocol(self, didFailWithError: URLError(error))
            return
        }
        if host.hasPrefix("redirect") {
            status = 302; headers["Location"] = "https://elsewhere.test/admin"
        } else if path == "/ubus" || path == "/admin/ubus" {
            guard method == "POST", auth == nil,
                  let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  msg["method"] as? String == "call", let id = msg["id"] as? Int,
                  let args = msg["params"] as? [Any], args.count == 4,
                  let name = args[1] as? String, let function = args[2] as? String else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
            }
            var code = 0
            var payload: [String: Any] = [:]
            if name == "session", function == "login" {
                guard args[0] as? String == String(repeating: "0", count: 32),
                      args[3] as? [String: String] == ["username":"readuser","password":"fixture-luci"] else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
                }
                if host.hasPrefix("badlogin") { code = 6 }
                payload = ["ubus_rpc_session":Self.sessionID]
            } else {
                guard args[0] as? String == Self.sessionID else { client?.urlProtocol(self,didFailWithError:URLError(.userAuthenticationRequired)); return }
                switch (name, function) {
                case ("system", "board"): payload = ["hostname":"lab","model":"Fixture","release":["description":"ImmortalWrt Test"]]
                case ("system", "info"): payload = ["uptime":5232]
                case ("network.interface", "dump"):
                    payload = ["interface":[["interface":"wan"],["interface":"lan","proto":"static","up":true,"ipv4-address":[["address":"192.0.2.1","mask":24] as [String:Any]]] as [String:Any]]]
                case ("network.interface.wan", "status"):
                    payload = ["up":false,"proto":"dhcp","ipv6-address":[["address":"2001:db8::1","mask":64] as [String:Any]]]
                case ("service", "list"): payload = ["openclash":["instances":["watchdog":["running":false],"engine":["running":true]]]]
                case ("rc", "list"):
                    payload = ["openclash":["enabled":true],"idle":["enabled":false,"running":false],"legacy":["enabled":true]]
                    if host.hasPrefix("partial") { code = 6 }
                default: code = 3
                }
            }
            result = ["jsonrpc":"2.0","id":host.hasPrefix("wrongid") ? id + 1 : id,"result":[code,payload] as [Any]] as [String:Any]
        } else if auth == "Bearer fixture-controller" {
            let selector = ["type":"Selector","all":[Self.primary,Self.secondary],"now":Self.primary,"name":Self.group] as [String:Any]
            if host.hasPrefix("denied") { status = 403 }
            else if method == "GET" && path.hasSuffix("/version") { result = ["version":"v-fixture"] }
            else if method == "GET" && path.hasSuffix("/proxies") {
                result = ["proxies":[Self.group:selector,"AUTO":["type":"URLTest","now":Self.secondary,"all":[Self.primary,Self.secondary]],
                                     Self.primary:["type":"Direct"]]]
            } else if path.contains("/proxies/"), method == "PUT" {
                status = 204
            } else if path.contains("/proxies/"), method == "GET" {
                var readback = selector
                if !host.hasPrefix("stale") { readback["now"] = Self.secondary }
                result = readback
            } else { status = 404 }
        } else { status = 401 }
        let response = HTTPURLResponse(url: url,statusCode: status,httpVersion: nil,headerFields: headers)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        if status != 204 { client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject: result)) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct RouterClientTests {
    private func api(_ rpc: String = "", _ controller: String = "", plugins: [String] = []) throws -> RouterClient {
        let transport = URLSessionConfiguration.ephemeral
        transport.protocolClasses = [RouterFixture.self]
        return try RouterClient(configuration:.init(rpcURL:rpc,username:"readuser",controllerURL:controller,plugins:plugins),
                                password:"fixture-luci",controllerSecret:"fixture-controller",session:URLSession(configuration:transport))
    }

    @Test func twoExplicitSourcesHaveIndependentCredentialsAndReportOnlyAvailablePluginState() async throws {
        let result = try await api("http://stats.test/admin/ubus","https://controller.test/panel",plugins:["unknown","openclash","idle","legacy"]).snapshot(requireAllEndpoints:true)
        #expect(result.rpcStatus == .online && result.controllerStatus == .online && result.issues.isEmpty)
        #expect(result.board?.firmware == "ImmortalWrt Test" && result.uptime == 5232)
        #expect(result.interfaces.first { $0.name == "lan" }?.addresses == ["192.0.2.1/24"])
        #expect(result.interfaces.first { $0.name == "wan" }?.up == false)
        #expect(result.plugins.first { $0.name == "openclash" }?.running == true)
        #expect(result.plugins.first { $0.name == "idle" }?.running == false)
        #expect(result.plugins.first { $0.name == "unknown" }?.running == nil)
        #expect(result.plugins.first { $0.name == "legacy" }?.running == nil)
        #expect(result.resources.map(\.id).contains("selector:" + RouterFixture.group))
        #expect(result.groups.map(\.name).contains("AUTO") && result.controllerVersion == "v-fixture")
        #expect(RouterFixture.calls("controller.test").allSatisfy { $0.authorization == "Bearer fixture-controller" && !$0.body.contains(Data("fixture-luci".utf8)) })
        #expect(RouterFixture.calls("stats.test").allSatisfy { $0.authorization == nil && !$0.body.contains(Data("fixture-controller".utf8)) })
    }

    @Test func permissionFailuresRemainSeparateFromOfflineAndUnknownOptionalData() async throws {
        let bad = try api("https://badlogin.test","https://separate.test")
        let partial = try await bad.snapshot()
        #expect(partial.rpcStatus == .permissionDenied && partial.board == nil && partial.controllerStatus == .online)
        await #expect(throws: RouterClientError.permission("session.login")) { try await bad.snapshot(requireAllEndpoints:true) }
        let up = try await api("https://partial.test", "https://denied.test",plugins:["openclash","missing"]).snapshot()
        #expect(up.rpcStatus == .partial && up.controllerStatus == .permissionDenied && up.issues.count == 2)
        #expect(up.plugins.first { $0.name == "openclash" }?.enabled == nil && up.plugins.first { $0.name == "openclash" }?.running == true)
        await #expect(throws: RouterClientError.offline("session.login")) { try await api("https://down.test").snapshot() }
        await #expect(throws: RouterClientError.tls("session.login")) { try await api("https://tls.test").snapshot() }
        await #expect(throws: RouterClientError.transportPolicy("session.login")) { try await api("https://policy.test").snapshot() }
        await #expect(throws: RouterClientError.invalidResponse("session.login")) { try await api("https://wrongid.test").snapshot() }
        await #expect(throws: RouterClientError.self) { try await api("https://redirect.test").snapshot() }
        #expect(RouterFixture.calls("elsewhere.test").isEmpty)
    }

    @Test func selectionChecksMembershipEncodesOnePathComponentAndVerifiesRealGroup() async throws {
        let client = try api("", "https://choose.test/panel")
        let row = try await client.select(group:RouterFixture.group,node:RouterFixture.secondary)
        #expect(row.selected == RouterFixture.secondary)
        let calls = RouterFixture.calls("choose.test")
        #expect(calls.map(\.method) == ["GET","PUT","GET"])
        #expect(calls[1].path.contains("%2F") && calls[1].path.contains("%23") && calls[1].path.contains("%3F") && calls[1].path == calls[2].path)
        #expect(try JSONDecoder().decode([String:String].self,from:calls[1].body) == ["name":RouterFixture.secondary])
        await #expect(throws: RouterClientError.self) { try await client.select(group:"AUTO",node:RouterFixture.primary) }
        await #expect(throws: RouterClientError.self) { try await client.select(group:RouterFixture.group,node:"removed") }
        #expect(RouterFixture.calls("choose.test").filter { $0.method == "PUT" }.count == 1)
        await #expect(throws: RouterClientError.unverified("Mihomo")) { try await api("", "https://stale.test").select(group:RouterFixture.group,node:RouterFixture.secondary) }
    }

    @Test func rejectsAmbiguousCredentialsOrProxySchemesWithoutMakingRequests() throws {
        for value in ["file:///etc/passwd","https://me:private@router.test","https://router.test/ubus?secret=x","http://router.test/a/%2E%2E/ubus","https://router.test/#fragment"] {
            #expect(throws: RouterClientError.self) { try RouterConfiguration(rpcURL:value,username:"root").validate() }
        }
        for proxy in ["https://a:b@proxy.test","socks4://proxy.test:1080","https://proxy.test/path","http://proxy.test:99999"] {
            #expect(throws: RouterClientError.self) { try RouterConfiguration(rpcURL:"http://router.test",username:"root",forwardProxyURL:proxy).validate() }
        }
        for proxy in ["http://proxy.test:8080","https://proxy.test:443","socks5://[::1]:1080"] {
            try RouterConfiguration(rpcURL:"http://router.test",username:"root",forwardProxyURL:proxy).validate()
        }
    }
}
