import CloudCore
import Foundation
import Testing
@testable import StackTern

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

    @Test func legacyNeonConnectionDiscoversSingleOrgAndRetainsSelectionAcrossLaunch() async throws {
        let suite = "StackTernTests.neon.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        var lookups = 0
        var organizations = [NeonOrganization(id: "eu", name: "Europe"), .init(id: "us", name: "America")]
        var lastProjectOrg: String?
        func service() -> ExternalServices {
            ExternalServices(defaults: defaults, credentials: vault.credentials, discoverNeon: { key, browser in
                #expect(key == "local-test-key" && !browser)
                lookups += 1
                return organizations
            }, load: { _, config, _ in lastProjectOrg = config.organizationID; return [] })
        }
        let old = service()
        try await old.save(existing: nil, name: "DB", kind: .neon, config: .init(), replacementKey: "local-test-key")
        let profile = try #require(old.current(.neon))
        await old.refresh(profile.id)
        #expect(old.snapshots[profile.id]?.error?.contains("多个 Neon 组织") == true)
        #expect(try old.editingConfig(profile).config.organizationID == "")
        #expect(try await old.neonOrganizations(existing: profile, replacementKey: nil, grant: nil) == organizations)
        organizations = [.init(id: "eu", name: "Europe")]
        await old.refresh(profile.id)
        #expect(lastProjectOrg == "eu")
        #expect(try old.editingConfig(profile).config.organizationID == "eu")
        let restored = service()
        let before = lookups
        await restored.refresh(profile.id)
        #expect(lookups == before)
        #expect(restored.snapshots[profile.id]?.error == nil)
    }

    @Test func staleOrUndecodableProfilesCannotOverwriteSavedConnections() async throws {
        let suite = "StackTernTests.persistence.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        let loader: ExternalServices.Loader = { _, _, _ in [] }
        let first = ExternalServices(defaults: defaults, credentials: vault.credentials, load: loader)
        let stale = ExternalServices(defaults: defaults, credentials: vault.credentials, load: loader)
        try await first.save(existing: nil, name: "One", kind: .custom, config: .init(), replacementKey: "fixture")
        let valid = defaults.data(forKey: "serviceProfiles")
        await #expect(throws: (any Error).self) {
            try await stale.save(existing: nil, name: "Two", kind: .custom, config: .init(), replacementKey: "fixture")
        }
        #expect(defaults.data(forKey: "serviceProfiles") == valid)
        #expect(vault.items.count == 1)
        let incompatible = Data(#"[{"kind":"future-service","name":"keep-me"}]"#.utf8)
        defaults.set(incompatible, forKey: "serviceProfiles")
        let damaged = ExternalServices(defaults: defaults, credentials: vault.credentials, load: loader)
        await #expect(throws: (any Error).self) {
            try await damaged.save(existing: nil, name: "Two", kind: .custom, config: .init(), replacementKey: "fixture")
        }
        #expect(defaults.data(forKey: "serviceProfiles") == incompatible)
        #expect(vault.items.count == 1)
    }

    @Test func githubCLIUsesSelectedIdentityAndResolvesTokenAgainForActions() async throws {
        let suite = "StackTernTests.services.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        var tokens = ["alpha": "alpha-key", "beta": "beta-key"]
        let row = ServiceResource(id: "1", name: "team/main", detail: "")
        var usedForRuns: [String] = []
        let service = ExternalServices(defaults: defaults, credentials: vault.credentials,
            githubToken: { try #require(tokens[$0]) }, githubRun: { _, token in
                usedForRuns.append(token)
                return nil
            }, githubIdentity: { String($0.split(separator: "-")[0]) },
            load: { _, _, _ in [row] })
        for login in ["alpha", "beta"] {
            try await service.save(existing: nil, name: login, kind: .github, config: .init(),
                                   replacementKey: nil, githubLogin: login)
        }
        let alpha = try #require(service.profiles.first { $0.name == "alpha" })
        let beta = try #require(service.profiles.first { $0.name == "beta" })
        #expect(service.current(.github) == beta)
        let stored = String(decoding: try #require(vault.items[alpha.id]), as: UTF8.self)
        #expect(!stored.contains("alpha-key"))
        #expect(try service.editingConfig(alpha).githubLogin == "alpha")
        tokens["alpha"] = "alpha-rotated"
        _ = try await service.latestGitHubRun(for: alpha.id, repository: row)
        _ = try await service.latestGitHubRun(for: beta.id, repository: row)
        #expect(usedForRuns == ["alpha-rotated", "beta-key"])
        let revision = service.githubAccessRevision(for: alpha.id)
        tokens["alpha"] = "other-key"
        await #expect(throws: ServiceFormError.self) { try await service.latestGitHubRun(for: alpha.id, repository: row) }
        #expect(usedForRuns.count == 2)
        await #expect(throws: ServiceFormError.self) {
            try await service.save(existing: alpha, name: "alpha", kind: .github, config: .init(),
                                   replacementKey: nil, githubLogin: "alpha")
        }
        #expect(service.githubAccessRevision(for: alpha.id) == revision)
        try await service.save(existing: alpha, name: "alpha", kind: .github, config: .init(), replacementKey: "fine-grained-key")
        #expect(service.githubAccessRevision(for: alpha.id) != revision)
        #expect(try service.editingConfig(alpha).githubLogin == nil)
        _ = try await service.latestGitHubRun(for: alpha.id, repository: row)
        #expect(usedForRuns.last == "fine-grained-key")
        try service.remove(alpha)
        await #expect(throws: ServiceFormError.self) { try await service.latestGitHubRun(for: alpha.id, repository: row) }
    }

    @Test func selectionAndResourcesStayWithEachAccountAcrossRelaunch() async throws {
        let suite = "StackTernTests.services.\(UUID().uuidString)"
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

    @Test func browserGrantRotatesInKeychainAndAccountKeepsItsIDAcrossReauthorization() async throws {
        let suite = "StackTernTests.services.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = Vault()
        func grant(_ value: String, expired: Bool = false) throws -> CloudGrant {
            let object: [String: Any] = ["provider": "neon", "clientID": "fixture-client", "accessToken": value,
                                         "refreshToken": "renew-" + value,
                                         "expiresAt": Date().addingTimeInterval(expired ? -10 : 3600).timeIntervalSinceReferenceDate]
            return try JSONDecoder().decode(CloudGrant.self, from: JSONSerialization.data(withJSONObject: object))
        }
        var issued: [String] = []
        let service = ExternalServices(defaults: defaults, credentials: vault.credentials, loadBrowser: { kind, config, token in
            #expect(kind == .neon)
            #expect(config.organizationID == "org-fixture")
            if token == "revoked" { throw ServiceFormError("revoked") }
            return [ServiceResource(id: "project", name: token, detail: "")]
        }, renew: { old in
            issued.append(old.refreshToken)
            return try grant("renewed")
        }, load: { _, _, key in [ServiceResource(id: "key", name: key, detail: "")] })
        let config = ServiceConfig(organizationID: "org-fixture")
        try await service.save(existing: nil, name: "DB", kind: .neon, config: config,
                               replacementKey: nil, browserGrant: try grant("initial", expired: true))
        let profile = try #require(service.current(.neon))
        let stored = try #require(defaults.data(forKey: "serviceProfiles"))
        #expect(profile.browserAuthorized == true)
        #expect(!String(decoding: stored, as: UTF8.self).contains("initial"))
        await service.refresh(profile.id)
        await service.refresh(profile.id)
        #expect(issued == ["renew-initial"])
        #expect(service.snapshots[profile.id]?.resources.first?.name == "renewed")
        await #expect(throws: ServiceFormError.self) {
            try await service.save(existing: profile, name: "DB", kind: .neon, config: config,
                                   replacementKey: nil, browserGrant: try grant("revoked"))
        }
        await service.refresh(profile.id)
        #expect(service.snapshots[profile.id]?.resources.first?.name == "renewed")
        try await service.save(existing: profile, name: "DB", kind: .neon, config: config, replacementKey: "rotated-key")
        #expect(service.current(.neon)?.browserAuthorized == nil)
        #expect(service.current(.neon)?.id == profile.id)
        #expect(service.snapshots[profile.id]?.resources.first?.name == "rotated-key")
    }

    @Test func whitespaceRetainsCustomKeyAndOnlyExplicitPublicModeClearsIt() async throws {
        let suite = "StackTernTests.services.\(UUID().uuidString)"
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
        let suite = "StackTernTests.services.\(UUID().uuidString)"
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
