import Testing
@testable import StackTern

@MainActor
struct CFInventoryTests {
    @Test func reopeningPickerSharesReadAfterPreviousViewIsCancelled() async {
        let model = CFInventoryModel()
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let row = CFInventoryItem(id: "bucket", name: "bucket", detail: "EU")
        var calls = 0
        let fetch: @MainActor () async throws -> [CFInventoryItem] = {
            calls += 1
            started.continuation.yield(())
            for await _ in release.stream { break }
            try Task.checkCancellation()
            return [row]
        }
        let first = Task { await model.refresh(fetch) }
        for await _ in started.stream { break }
        first.cancel()
        let unblock = Task {
            release.continuation.yield(())
            release.continuation.finish()
        }
        await model.refresh(fetch)
        await first.value
        await unblock.value
        started.continuation.finish()

        #expect(calls == 1)
        #expect(model.items == [row])
        #expect(model.updated != nil)
        #expect(model.error == nil)
        #expect(!model.loading)
    }
}
