import CloudCore
import Foundation
import Testing
@testable import StackTern

@MainActor
struct DashboardRefreshTests {
    @Test func serviceChangesUseResourceMetadataAndIgnoreOrdering() {
        let one = ServiceResource(id: "1", name: "logs", detail: "online")
        let two = ServiceResource(id: "2", name: "audit", detail: "online")
        let renamed = ServiceResource(id: "1", name: "events", detail: "online")
        let first = ServiceSnapshot().refreshed(with: [one, two])
        #expect(first.refreshResult == .first)
        #expect(first.refreshed(with: [two, one]).refreshResult == .unchanged)
        #expect(first.refreshed(with: [renamed, two]).refreshResult == .changed)
        #expect(first.refreshed(with: []).refreshResult == .changed)
        let empty = ServiceSnapshot().refreshed(with: [])
        #expect(empty.refreshResult == .first)
        #expect(empty.refreshed(with: []).refreshResult == .unchanged)
    }

    @Test func failedInventoryReadsKeepAnIndependentBaselineForEveryModel() async {
        let first = CFInventoryModel()
        let other = CFInventoryModel()
        let row = CFInventoryItem(id: "bucket", name: "bucket", detail: "US")
        await first.refresh { [row] }
        await first.refresh { throw ServiceFormError("offline") }
        #expect(first.refreshResult.displayed(loading: false, error: first.error) == .failed)
        #expect(first.refreshResult.displayed(loading: true, error: first.error) == .loading)
        #expect(first.items == [row])
        await other.refresh { [row] }
        #expect(other.refreshResult == .first)
        await first.refresh { [row] }
        #expect(first.refreshResult == .unchanged)
        #expect(first.error == nil)
        await first.refresh { [CFInventoryItem(id: "bucket", name: "bucket", detail: "EU")] }
        #expect(first.refreshResult == .changed)
    }
}
