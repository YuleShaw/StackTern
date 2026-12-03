import CloudCore
import Foundation
import Testing
@testable import StackTern

@MainActor
struct RouterConnectionTests {
    private final class Vault {
        var items = [String: Data]()
        var credentials: ServiceCredentials {
            ServiceCredentials(read: { id in
                guard let value = self.items[id] else { throw ServiceFormError("Missing test credential") }
                return value
            }, write: { self.items[$0] = $1 }, remove: { self.items.removeValue(forKey: $0) })
        }
    }

    @Test func preRouterAccountDecodesWithNoRouterFields() throws {
        let json = #"{"organizationID":"org-1","email":"","endpoint":"","listPath":"","namePath":"","detailPath":"","keyHeader":"Authorization"}"#
        let config = try JSONDecoder().decode(ServiceConfig.self, from: Data(json.utf8))
        #expect(config.router == nil)
        #expect(config.organizationID == "org-1")
        let profile = try JSONDecoder().decode(ServiceProfile.self, from: Data(#"{"id":"one","name":"DB","kind":"neon"}"#.utf8))
        #expect(profile.routerVerificationPending == nil)
    }

    @Test func offlineSaveSurvivesRestartAndOnlyCompleteAuthClearsPending() async throws {
        let suite = "RouterProfile." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        let config = RouterConfiguration(rpcURL: "http://192.168.1.1", username: "router-user",
                                         controllerURL: "http://192.168.1.2:9090")
        var reads = 0
        var denied = true
        let loader: ExternalServices.RouterLoader = { received, password, secret, strict in
            reads += 1
            #expect(config == received)
            #expect(password == " rpc fixture " && secret == "controller fixture")
            if denied && strict { throw RouterClientError.permission("Fixture denial") }
            return RouterSnapshot(issues: denied ? ["Fixture denial"] : [], rpcStatus: .online,
                                  controllerStatus: denied ? .permissionDenied : .online)
        }
        func openModel() -> ExternalServices {
            ExternalServices(defaults: defaults, credentials: vault.credentials, routerLoader: loader)
        }
        let original = openModel()
        await #expect(throws: RouterClientError.self) {
            try await original.saveRouter(existing: nil, name: "Home", config: config, password: " rpc fixture ",
                                          controllerSecret: "controller fixture", offline: false)
        }
        #expect(original.profiles.isEmpty && vault.items.isEmpty)
        try await original.saveRouter(existing: nil, name: "Home", config: config, password: " rpc fixture ",
                                      controllerSecret: "controller fixture", offline: true)
        #expect(reads == 1)
        let data = try #require(defaults.data(forKey: "serviceProfiles"))
        let publicState = String(decoding: data, as: UTF8.self)
        for privateField in ["fixture", "router-user", "192.168.1", "rpcURL", "controllerURL"] {
            #expect(!publicState.contains(privateField))
        }
        let model = openModel()
        let saved = try #require(model.current(.router))
        #expect(saved.routerVerificationPending == true)
        await model.refresh(saved.id)
        #expect(model.current(.router)?.routerVerificationPending == true)
        #expect(model.snapshots[saved.id]?.refreshResult == .partial)
        denied = false
        await model.refresh(saved.id)
        #expect(model.current(.router)?.routerVerificationPending == nil)
        #expect(openModel().current(.router)?.routerVerificationPending == nil)
    }

    @Test func uptimeGrowthDoesNotMarkResourceChangesButRebootDoes() async throws {
        let suite = "RouterUptime." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        var seconds = 180
        let model = ExternalServices(defaults: defaults, credentials: vault.credentials, routerLoader: { _, _, _, _ in
            RouterSnapshot(board: RouterBoard(hostname: "Fixture"), uptime: seconds, rpcStatus: .online)
        })
        let config = RouterConfiguration(rpcURL: "http://192.168.1.1", username: "operator")
        try await model.saveRouter(existing: nil, name: "Home", config: config, password: "fixture", controllerSecret: nil, offline: false)
        let profile = try #require(model.current(.router))
        seconds = 240
        await model.refresh(profile.id)
        #expect(model.snapshots[profile.id]?.refreshResult == .unchanged)
        seconds = 2
        await model.refresh(profile.id)
        #expect(model.snapshots[profile.id]?.refreshResult == .changed)
    }

    @Test func editsBindEachCredentialToItsOriginAndProxy() async throws {
        let suite = "RouterOrigin." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        var attempts = 0
        let model = ExternalServices(defaults: defaults, credentials: vault.credentials, routerLoader: { _, _, _, _ in
            attempts += 1
            return RouterSnapshot(rpcStatus: .online, controllerStatus: .online)
        })
        let config = RouterConfiguration(rpcURL: "http://192.168.1.1", username: "operator", controllerURL: "http://192.168.1.2:9090")
        try await model.saveRouter(existing: nil, name: "A", config: config, password: "old-rpc", controllerSecret: "old-secret", offline: false)
        let selected = try #require(model.current(.router))
        var other = config
        other.controllerURL = "http://192.168.1.3:9090"
        await #expect(throws: ServiceFormError.self) {
            try await model.saveRouter(existing: selected, name: "A", config: other, password: nil, controllerSecret: nil, offline: false)
        }
        other = config
        other.username = "admin2"
        await #expect(throws: ServiceFormError.self) {
            try await model.saveRouter(existing: selected, name: "A", config: other, password: nil, controllerSecret: nil, offline: true)
        }
        other = config
        other.forwardProxyURL = "socks5://127.0.0.1:1080"
        await #expect(throws: ServiceFormError.self) {
            try await model.saveRouter(existing: selected, name: "A", config: other, password: "new-rpc", controllerSecret: nil, offline: false)
        }
        #expect(attempts == 1)
        #expect(try model.editingConfig(selected).config.router == config)
        try await model.saveRouter(existing: selected, name: "Routed", config: other, password: "new-rpc", controllerSecret: "", offline: true)
        #expect(try !model.editingConfig(selected).hasControllerSecret)
        #expect(try model.editingConfig(selected).config.router == other)
    }

    @Test func switchUsesSelectedDeviceReadbackAndRejectsChangedOrStaleState() async throws {
        let suite = "RouterSwitch." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        var writeSecrets: [String] = []
        var switchFails = false
        let selected = RouterProxyGroup(name: "Group", type: "Selector", selected: "One", nodes: ["One", "Two"])
        let model = ExternalServices(defaults: defaults, credentials: vault.credentials, routerLoader: { _, _, _, _ in
            RouterSnapshot(groups: [selected], controllerStatus: .online)
        }, routerSelector: { _, _, secret, group, node in
            writeSecrets.append(secret)
            if switchFails { throw RouterClientError.unverified("Fixture readback failed") }
            return RouterProxyGroup(name: group, type: "Selector", selected: node, nodes: ["One", "Two"])
        })
        let config = RouterConfiguration(rpcURL: "", username: "", controllerURL: "http://192.168.1.2:9090")
        try await model.saveRouter(existing: nil, name: "A", config: config, password: nil, controllerSecret: "fixture-a", offline: false)
        let a = try #require(model.current(.router))
        try await model.saveRouter(existing: nil, name: "B", config: config, password: nil, controllerSecret: "fixture-b", offline: false)
        let b = try #require(model.current(.router))
        let revision = model.routerAccessRevision(for: a.id)
        try await model.selectRouterNode(for: a.id, group: "Group", node: "Two", revision: revision)
        #expect(model.routerSnapshot(for: a.id)?.groups.first?.selected == "Two")
        #expect(model.routerSnapshot(for: b.id)?.groups.first?.selected == "One")
        switchFails = true
        await #expect(throws: RouterClientError.self) {
            try await model.selectRouterNode(for: a.id, group: "Group", node: "One", revision: revision)
        }
        #expect(model.snapshots[a.id]?.error != nil)
        await #expect(throws: ServiceFormError.self) {
            try await model.selectRouterNode(for: a.id, group: "Group", node: "Two", revision: revision)
        }
        #expect(model.routerSnapshot(for: a.id)?.groups.first?.selected == "Two")
        try await model.saveRouter(existing: a, name: "A", config: config, password: nil, controllerSecret: "replaced", offline: false)
        await #expect(throws: ServiceFormError.self) {
            try await model.selectRouterNode(for: a.id, group: "Group", node: "Two", revision: revision)
        }
        #expect(writeSecrets == ["fixture-a", "fixture-a"])
        try model.remove(a)
        #expect(model.routerSnapshot(for: a.id) == nil)
        #expect(model.profiles.map(\.id) == [b.id])
    }
}
