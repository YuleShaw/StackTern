import CloudCore
import Foundation
import Testing
@testable import StackTern

@MainActor
struct DashboardStoreTests {
    @Test func mixedResourcePinsRemainScopedAcrossEditingAndRestart() throws {
        let suite = "StackTernPagesTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let pages = DashboardStore(defaults: defaults)
        let sharedWorkerName = "api"
        let pins = [
            DashboardPin(source: .cloudflare("team-a"), resourceID: sharedWorkerName),
            DashboardPin(source: .service("redis-profile"), resourceID: "redis-fixture"),
            DashboardPin(source: .cloudflare("team-b"), resourceID: sharedWorkerName),
            DashboardPin(source: .service("neon-profile"), resourceID: nil),
            DashboardPin(source: .service("custom-profile"), resourceID: "queue"),
        ]
        var page = DashboardPage(name: "  生产环境  ", pins: pins)
        try pages.save(page)
        #expect(pages.selectedPageID == page.id)
        #expect(pages.selected?.name == "生产环境")
        #expect(pages.selected?.sources == [.cloudflare("team-a"), .service("redis-profile"), .cloudflare("team-b"),
                                             .service("neon-profile"), .service("custom-profile")])
        #expect(throws: (any Error).self) { try pages.save(DashboardPage(name: "生产环境")) }
        #expect(throws: (any Error).self) { try pages.save(DashboardPage(name: "首页")) }

        page.name = "应用组"
        page.pins.remove(at: 0)
        try pages.save(page)
        let reopened = DashboardStore(defaults: defaults)
        #expect(reopened.selectedPageID == nil)
        #expect(reopened.pages == [page])
        reopened.select(page.id)
        #expect(reopened.selected?.pins.contains(pins[2]) == true)
        try reopened.remove(page.id)
        #expect(reopened.selectedPageID == nil)
        #expect(DashboardStore(defaults: defaults).pages.isEmpty)
    }

    @Test func homeSelectionMigratesAndPreservesEmptyOrMixedResourcePins() throws {
        let name = "PagesMigrationTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let legacy = #"[{"id":"4D57A23C-85E3-4318-AF68-2D07CA512B30","name":"Production","pins":[{"source":{"cloudflare":{"_0":"demo"}},"resourceID":"api"}]}]"#
        defaults.set(Data(legacy.utf8), forKey: "stacktern.dashboardPages.v1")
        let store = DashboardStore(defaults: defaults)
        #expect(store.homePins == nil)
        #expect(store.pages.first?.pins == [.init(source: .cloudflare("demo"), resourceID: "api")])
        let pins = [DashboardPin(source: .inventory("demo", .r2), resourceID: "archive"),
                    .init(source: .inventory("demo", .r2EU), resourceID: "archive"),
                    .init(source: .inventory("demo", .zones), resourceID: "zone"),
                    .init(source: .inventory("demo", .domains), resourceID: "binding"),
                    .init(source: .service("redis"), resourceID: "cache"),
                    .init(source: .service("github-personal"), resourceID: "71"),
                    .init(source: .service("github-team"), resourceID: "71")]
        try store.updateHome(pins)
        try store.save(DashboardPage(name: "NeedToken", pins: pins))
        let restored = DashboardStore(defaults: defaults)
        #expect(restored.homePins == pins)
        #expect(restored.pages.map(\.name) == ["Production", "NeedToken"])
        #expect(restored.selectedPageID == nil)
        try restored.updateHome([])
        #expect(DashboardStore(defaults: defaults).homePins == [])
        try restored.updateHome(nil)
        #expect(DashboardStore(defaults: defaults).homePins == nil)
        #expect(restored.pages.last?.pins == pins)
    }

    @Test func buildRowSummaryShowsAvailableSourceMetadataAndTimestamp() throws {
        let full = #"{"build_uuid":"one","status":"stopped","created_on":"2026-11-02T05:04:03.012Z","build_trigger_metadata":{"branch":"main","commit_hash":"abcdef0123456789"}}"#
        let unknown = #"{"build_uuid":"two","status":"queued"}"#
        let row = try JSONDecoder().decode(WorkerBuild.self, from: Data(full.utf8))
        let parts = row.summaryLine.components(separatedBy: "  ·  ")
        #expect(parts.count == 3)
        #expect(parts.prefix(2) == ["main", "abcdef0"])
        #expect(parts.last?.isEmpty == false)
        #expect(try JSONDecoder().decode(WorkerBuild.self, from: Data(unknown.utf8)).summaryLine.isEmpty)
    }

    @Test func githubRunDisplaysConclusionOrLiveStatusWithCommitDetails() {
        func run(status: String, conclusion: String?, branch: String? = "main", sha: String = "abc1234def") -> GitHubWorkflowRun {
            GitHubWorkflowRun(name: "Checks", status: status, conclusion: conclusion, branch: branch,
                              sha: sha, updatedAt: Date(timeIntervalSince1970: 0),
                              url: URL(string: "https://github.com/example/project/actions/runs/1")!)
        }
        let failed = run(status: "completed", conclusion: "failure")
        #expect(failed.displayState.label == "失败")
        #expect(failed.summaryLine.components(separatedBy: "  ·  ").prefix(2) == ["main", "abc1234"])
        let queued = run(status: "queued", conclusion: nil, branch: nil, sha: "")
        #expect(queued.displayState.label == "等待中")
        #expect(!queued.summaryLine.isEmpty && !queued.summaryLine.contains("·"))
        #expect(run(status: "new_status", conclusion: nil).displayState.label == "new_status")
    }
}
