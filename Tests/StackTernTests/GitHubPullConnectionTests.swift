import CloudCore
import Foundation
import Testing
@testable import StackTern

@MainActor
struct GitHubPullConnectionTests {
    @Test func confirmedOperationKeepsItsRepositoryCredentialAndRejectsStaleRevision() async throws {
        let suite = "StackTernPullTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var items: [String: Data] = [:]
        let store = ServiceCredentials(read: { try #require(items[$0]) }, write: { items[$0] = $1 }, remove: { items[$0] = nil })
        let row = ServiceResource(id: "9", name: "team/app", detail: "")
        let services = ExternalServices(defaults: defaults, credentials: store, load: { _, _, _ in [row] })
        try await services.save(existing: nil, name: "A", kind: .github, config: .init(), replacementKey: "fixture-A")
        let a = try #require(services.current(.github))
        let revision = services.githubAccessRevision(for: a.id)
        try await services.save(existing: nil, name: "B", kind: .github, config: .init(), replacementKey: "fixture-B")
        let b = try #require(services.current(.github))
        #expect(a.id != b.id)
        try await services.withGitHubRepository(for: a.id, repository: row, revision: revision, writing: true) { key in
            #expect(key == "fixture-A")
            #expect(throws: ServiceFormError.self) { try services.remove(a) }
            await #expect(throws: ServiceFormError.self) {
                try await services.save(existing: a, name: "A", kind: .github, config: .init(), replacementKey: "changed")
            }
            try await services.withGitHubRepository(for: b.id, repository: row, revision: services.githubAccessRevision(for: b.id)) {
                #expect($0 == "fixture-B")
            }
        }
        try await services.save(existing: a, name: "A", kind: .github, config: .init(), replacementKey: "changed")
        await #expect(throws: ServiceFormError.self) {
            try await services.withGitHubRepository(for: a.id, repository: row, revision: revision, writing: true) { _ in
                Issue.record("A stale confirmation reached the operation")
            }
        }
    }
}
