import CloudCore
import Foundation
import Testing
@testable import EdgeDesk

@MainActor
struct ExternalServicesTests {
    private final class Vault {
        var items: [String: Data] = [:]
        var edits = 0
        var credentials: ServiceCredentials {
            ServiceCredentials(read: { id in
                guard let item = self.items[id] else { throw ServiceFormError("Missing test credential") }
                return item
            }, write: { self.items[$0] = $1; self.edits += 1 }, remove: { self.items[$0] = nil })
        }
    }

    @Test func selectionAndResourcesStayWithEachAccountAcrossRelaunch() async throws {
        let suite = "EdgeDeskTests.services.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        let loader: ExternalServices.Loader = { _, _, key in
            [ServiceResource(id: "row", name: "rows-for-\(key)", detail: "")]
        }
        let service = ExternalServices(defaults: defaults, credentials: vault.credentials, load: loader)
        let config = ServiceConfig(organizationID: "org-fixture")
        try await service.save(existing: nil, name: "Lab", kind: .neon, config: config, replacementKey: "secret-A")
        let lab = try #require(service.current(.neon))
        try await service.save(existing: nil, name: "Office", kind: .neon, config: config, replacementKey: "secret-B")
        let office = try #require(service.current(.neon))
        try await service.save(existing: nil, name: "Cache", kind: .upstash, config: .init(email: "test@example.com"), replacementKey: "secret-C")
        let cache = try #require(service.current(.upstash))
        service.select(lab)
        let persisted = try #require(defaults.data(forKey: "serviceProfiles"))
        let records = try #require(try JSONSerialization.jsonObject(with: persisted) as? [[String: String]])
        #expect(records.count == 3)
        #expect(records.allSatisfy { Set($0.keys) == ["id", "name", "kind"] })
        let restored = ExternalServices(defaults: defaults, credentials: vault.credentials, load: loader)
        #expect(restored.current(.neon) == lab)
        #expect(restored.current(.upstash) == cache)
        await restored.refresh(office.id)
        #expect(restored.snapshots[office.id]?.resources.first?.name == "rows-for-secret-B")
        #expect(restored.snapshots[lab.id] == nil)
        try restored.remove(lab)
        #expect(restored.current(.neon) == office)
        #expect(vault.items[lab.id] == nil)
        #expect(vault.items.count == 2)
    }

    @Test func whitespaceRetainsCustomKeyAndOnlyExplicitPublicModeClearsIt() async throws {
        let suite = "EdgeDeskTests.services.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        var requestedKeys: [String] = []
        let service = ExternalServices(defaults: defaults, credentials: vault.credentials) { _, _, key in
            requestedKeys.append(key)
            return []
        }
        let config = ServiceConfig(endpoint: "https://status.example/list", namePath: "name")
        try await service.save(existing: nil, name: "Status", kind: .custom, config: config, replacementKey: "fixture-key")
        let profile = try #require(service.current(.custom))
        try await service.save(existing: profile, name: "Status", kind: .custom, config: config, replacementKey: "  \t\n ")
        #expect(requestedKeys == ["fixture-key", "fixture-key"])
        #expect(try service.editingConfig(profile).hasKey)
        try await service.save(existing: profile, name: "Status", kind: .custom, config: config, replacementKey: "")
        #expect(requestedKeys.last == "")
        #expect(try service.editingConfig(profile).hasKey == false)
        await #expect(throws: ServiceFormError.self) {
            try await service.save(existing: profile, name: "Status", kind: .custom, config: config, replacementKey: "  ")
        }
        #expect(requestedKeys.count == 3)
    }

    @Test func customDestinationRequiresFreshConsentAndFailedVerificationPreservesAccess() async throws {
        let suite = "EdgeDeskTests.services.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        var calls: [(String, String)] = []
        let service = ExternalServices(defaults: defaults, credentials: vault.credentials) { _, config, key in
            calls.append((config.endpoint, key))
            if key == "revoked" { throw ServiceFormError("unauthorized") }
            return []
        }
        let config = ServiceConfig(endpoint: "https://old.example/api", namePath: "name")
        try await service.save(existing: nil, name: "Status", kind: .custom, config: config, replacementKey: "test-old")
        let profile = try #require(service.current(.custom))
        var other = config
        other.endpoint = "https://new.example/api"
        await #expect(throws: ServiceFormError.self) {
            try await service.save(existing: profile, name: "New", kind: .custom, config: other, replacementKey: nil)
        }
        #expect(calls.count == 1)
        await #expect(throws: ServiceFormError.self) {
            try await service.save(existing: profile, name: "New", kind: .custom, config: other, replacementKey: "revoked")
        }
        #expect(vault.edits == 1)
        await service.refresh(profile.id)
        #expect(calls.last?.0 == config.endpoint)
        #expect(calls.last?.1 == "test-old")
        try await service.save(existing: profile, name: "Public", kind: .custom, config: other, replacementKey: "")
        #expect(calls.last?.1 == "")
        #expect(try service.editingConfig(profile).hasKey == false)
        #expect(service.current(.custom)?.id == profile.id)
    }
}
