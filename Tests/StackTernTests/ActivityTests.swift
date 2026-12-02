import CloudCore
import Foundation
import Testing
import UserNotifications
@testable import StackTern

@MainActor
struct ActivityTests {
    @Test func buildSuccessBaselineTransitionsDedupAcrossRestartAndAccounts() throws {
        var ledger = ActivityLedger()
        let now = Date()
        func sample(_ id: String?, _ success: Bool, _ time: TimeInterval = 0) -> ActivityBuildSample {
            .init(resourceID: "same-tag", name: "internal-worker", buildID: id, created: now.addingTimeInterval(time), succeeded: success)
        }
        #expect(ledger.observeBuilds([sample("old", true)], account: "A").isEmpty)
        #expect(ledger.observeBuilds([sample(nil, false)], account: "B").isEmpty)
        #expect(ledger.observeBuilds([sample("build-2", false, 1)], account: "A").isEmpty)
        #expect(ledger.observeBuilds([sample("build-2", true, 1)], account: "A").count == 1)
        #expect(ledger.observeBuilds([sample("build-2", true, 1)], account: "A").isEmpty)
        #expect(ledger.observeBuilds([sample("old", true)], account: "A").isEmpty)
        #expect(ledger.observeBuilds([sample("build-2", true, 1)], account: "B").count == 1)
        var relaunched = try JSONDecoder().decode(ActivityLedger.self, from: JSONEncoder().encode(ledger))
        #expect(relaunched.observeBuilds([sample("build-2", true, 1)], account: "B").isEmpty)
        #expect(relaunched.observeBuilds([sample("build-3", true, 2)], account: "B").count == 1)
        relaunched.reconcile(cloudAccounts: ["B"], serviceIDs: [], watchedRepos: [:])
        #expect(Set(relaunched.events.map(\.accountID)) == ["B"])
    }

    @Test func pendingPullsAppearOnFirstReadAndReopeningUpdatesTheSameEvent() throws {
        var ledger = ActivityLedger()
        func observe(_ open: Set<Int>, _ account: String = "A") -> [ActivityEvent] {
            ledger.observePulls(open, account: account, repoID: "9", name: "private/repo")
        }
        #expect(observe([1,2]).isEmpty)
        #expect(ledger.currentPulls.map(\.reference) == ["1","2"] && ledger.events.isEmpty)
        let added = try #require(observe([2,3]).first)
        #expect(added.reference == "3" && added.pending)
        #expect(observe([2,3]).isEmpty)
        #expect(observe([2]).isEmpty && !ledger.events[0].pending)
        let reopened = try #require(observe([2,3]).first)
        #expect(reopened.id == added.id && ledger.events.count == 1)
        #expect(observe([2,3], "B").isEmpty)
        #expect(ledger.currentPulls.count == 4)
        ledger.reconcile(cloudAccounts: [], serviceIDs: ["B"], watchedRepos: ["B":["9"]])
        #expect(ledger.events.isEmpty && ledger.currentPulls.allSatisfy { $0.accountID == "B" })
    }

    @Test func permissionSoundAndOpaqueClickTargetAreIndependentOfRecording() async throws {
        let suite = "StackTernTest.activity." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var status = UNAuthorizationStatus.denied
        var sent: [ActivityEvent] = []
        var prompts = 0
        let delivery = ActivityDelivery(status: { status }, authorize: { prompts += 1; return status == .authorized }, send: { sent.append($0) })
        let repo = ServiceResource(id:"901", name:"sensitiveorg/privateproject", detail:"")
        let monitor = ActivityMonitor(defaults: defaults, delivery: delivery)
        #expect(!monitor.enabled && prompts == 0)
        await monitor.setEnabled(true)
        #expect(prompts == 1)
        await monitor.recordPulls([1], account: "private-account", repository: repo)?.value
        await monitor.recordPulls([1,2], account: "private-account", repository: repo)?.value
        #expect(monitor.ledger.events.count == 1 && sent.isEmpty)
        status = .authorized
        await monitor.recordPulls([1,2,3], account: "private-account", repository: repo)?.value
        let event = try #require(sent.first)
        let request = ActivityDelivery.request(for: event)
        #expect(request.content.sound == .default)
        #expect(request.content.userInfo as? [String:String] == ["stackternEventID":event.id])
        #expect(!request.content.body.contains(repo.name) && !request.content.title.contains(event.accountID))
        let restarted = ActivityMonitor(defaults: defaults, delivery: delivery)
        restarted.selectNotification(request.identifier)
        #expect(restarted.selectedID == event.id)
        await restarted.recordPulls([1,2,3], account: "private-account", repository: repo)?.value
        #expect(sent.count == 1 && prompts == 1)
        await restarted.setEnabled(false)
        await restarted.recordPulls([4], account: "private-account", repository: repo)?.value
        #expect(sent.count == 1)
        await restarted.setEnabled(true)
        await restarted.recordPulls([1,2,3,4], account: "private-account", repository: repo)?.value
        #expect(sent.count == 1 && restarted.ledger.currentPulls.count == 4)
    }

    @Test func pollsOnlyIndividualPinsAndPreservesLastKnownStateOnError() async throws {
        let suite = "StackTernTest.pinned." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var credentials: [String:Data] = [:]
        let vault = ServiceCredentials(read: { try #require(credentials[$0]) }, write: { credentials[$0] = $1 }, remove: { credentials[$0] = nil })
        let repos = ["1","2","3"].map { ServiceResource(id:$0, name:"fixture/repo-"+$0, detail:"") }
        let services = ExternalServices(defaults: defaults, credentials: vault, load: { _,_,_ in repos })
        try await services.save(existing:nil, name:"Lab", kind:.github, config:.init(), replacementKey:"fixture-token")
        let account = try #require(services.current(.github)).id
        let pages = DashboardStore(defaults: defaults)
        try pages.updateHome([.init(source:.service(account),resourceID:nil), .init(source:.service(account),resourceID:"1")])
        try pages.save(.init(name:"Project",pins:[.init(source:.service(account),resourceID:"1"),.init(source:.service(account),resourceID:"2")]))
        var reads: [String] = [], failing = false
        let monitor = ActivityMonitor(defaults: defaults, delivery: .init(status:{.denied},authorize:{false},send:{ _ in }), loadPending: { repo, key in
            #expect(key == "fixture-token")
            reads.append(repo.id)
            if failing && repo.id == "2" { throw ServiceFormError("offline") }
            return failing ? [1,2] : [1]
        })
        await monitor.setEnabled(true)
        await monitor.pollGitHub(pages: pages, services: services)
        #expect(reads.sorted() == ["1","2"] && monitor.ledger.currentPulls.count == 2 && monitor.ledger.events.isEmpty)
        reads = []; failing = true
        await monitor.pollGitHub(pages: pages, services: services)
        #expect(reads.sorted() == ["1","2"] && monitor.errors.count == 1)
        #expect(monitor.ledger.currentPulls.count == 3 && monitor.ledger.events.map(\.resourceID) == ["1"])
    }
}
