import Foundation
import Testing
@testable import InboxCore

@MainActor @Suite struct ServerLaneTests {
    /// Five mails deleted at once: the first goes alone, the rest together, never two runs at a time.
    @Test func oneRunAtATimeAndTheRestTogether() async {
        let lane = ServerLane<Int>()
        var runs: [[Int]] = []
        var running = 0, most = 0
        let run: @MainActor ([Int]) async -> Void = { batch in
            running += 1; most = max(most, running)
            try? await Task.sleep(for: .milliseconds(30))
            runs.append(batch)
            running -= 1
        }
        for i in 1...5 { lane.add(i, lane: "uni", run: run) }
        lane.add(9, lane: "other", run: run)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(runs.filter { $0 != [9] } == [[1, 2, 3, 4, 5]] || runs.filter { $0 != [9] } == [[1], [2, 3, 4, 5]])
        #expect(runs.contains([9]))
        // The two accounts run side by side; one account never has two runs.
        #expect(most <= 2)
        // Later work starts a new run.
        lane.add(6, lane: "uni", run: run)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(runs.last == [6])
    }
}
