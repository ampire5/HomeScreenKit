@testable import HomeScreenWeb
import Testing

@MainActor struct BrowserGridPatchesTests {
    @MainActor private final class Harness {
        var ready = true
        var resident: Set<Int> = [0, 1, 2]
        var scheduled: [@MainActor @Sendable () -> Void] = []
        var sent: [Set<Int>] = []
        var completions: [() -> Void] = []
        lazy var queue = BrowserGridPatches(isReady: { [unowned self] in ready },
                                            isResident: { [unowned self] in resident.contains($0) },
                                            send: { [unowned self] batch, completion in
            sent.append(batch)
            completions.append(completion)
        }, afterDelay: { [unowned self] in scheduled.append($0) })

        func flush() { scheduled.removeFirst()() }
    }

    @Test func coalescesAndSerializesBatches() {
        let grid = Harness()
        grid.queue.mark(0)
        grid.queue.mark(contentsOf: [1, 1, 4])
        #expect(grid.scheduled.count == 1)
        grid.flush()
        #expect(grid.sent == [[0, 1]])
        grid.queue.mark(2)
        #expect(grid.scheduled.isEmpty)
        grid.completions[0]()
        #expect(grid.scheduled.count == 1)
        grid.flush()
        #expect(grid.sent == [[0, 1], [2]])
    }

    @Test func dropsRetiredSlotsAndResumesWhenReady() {
        let grid = Harness()
        grid.queue.mark(contentsOf: [0, 1, 2])
        grid.resident.remove(0)
        grid.queue.trimToResident()
        grid.resident.remove(1)
        grid.ready = false
        grid.flush()
        #expect(grid.sent.isEmpty)
        grid.ready = true
        grid.queue.schedule()
        grid.flush()
        #expect(grid.sent == [[2]])
    }

    @Test func resetInvalidatesScheduledWorkAndCompletions() {
        let grid = Harness()
        grid.queue.mark(0)
        grid.queue.reset()
        grid.queue.mark(1)
        grid.flush()
        #expect(grid.sent.isEmpty)
        grid.flush()
        #expect(grid.sent == [[1]])

        grid.queue.reset()
        grid.queue.mark(2)
        grid.flush()
        grid.queue.mark(0)
        grid.completions[0]()
        #expect(grid.scheduled.isEmpty)
        grid.completions[1]()
        #expect(grid.scheduled.count == 1)
        grid.flush()
        #expect(grid.sent == [[1], [2], [0]])
    }
}
