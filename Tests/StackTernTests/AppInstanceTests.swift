import Foundation
import Testing
@testable import StackTern

struct AppInstanceTests {
    @Test func additionalLaunchIsRefusedAndRestartCanAcquireTheSameDirectory() throws {
        let base = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let installed = base.appending(component: "app")
        var owner = try AppInstance.acquire(directory: installed)
        #expect(owner != nil)
        #expect(try AppInstance.acquire(directory: installed) == nil)
        let fixture = try AppInstance.acquire(directory: base.appending(component: "fixture"))
        #expect(fixture != nil)
        owner = nil
        #expect(try AppInstance.acquire(directory: installed) != nil)
    }

    @Test func notificationWaitsForLaunchAndSheetDismissalThenOpensOnce() {
        var route = PendingActivityRoute()
        route.eventID = "launch"
        #expect(route.take(hasSheet: false) == nil)
        route.ready = true
        #expect(route.take(hasSheet: false) == "launch")
        #expect(route.take(hasSheet: false) == nil)
        route.eventID = "first-click"
        #expect(route.take(hasSheet: true) == nil)
        route.eventID = "latest-click"
        #expect(route.take(hasSheet: true) == nil)
        #expect(route.take(hasSheet: false) == "latest-click")
        #expect(route.take(hasSheet: false) == nil)
    }

    @Test func releaseAndFixtureUseTheirOwnKeychainNamespaces() {
        #expect(AppIdentity.keychain("cloudflare", bundleID: AppIdentity.productionID) == "local.stacktern.mac.cloudflare")
        #expect(AppIdentity.keychain("services", bundleID: AppIdentity.productionID) == "local.stacktern.mac.services")
        #expect(AppIdentity.keychain("services", bundleID: "local.stacktern.fixture") == "local.stacktern.fixture.services")
    }
}
