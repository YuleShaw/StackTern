import Foundation
import Testing
@testable import EdgeDesk

@MainActor
struct DashboardStoreTests {
    @Test func mixedResourcePinsRemainScopedAcrossEditingAndRestart() throws {
        let suite = "EdgeDeskPagesTests." + UUID().uuidString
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
}
