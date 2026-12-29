import Foundation

/// Work for a mail server, one run at a time per lane (an account), and everything that came in while a
/// run was going handed to the next run together. Deleting fifty chosen mails used to open fifty
/// connections at once; servers that allow a user only a few (a university's) dropped most of them, and
/// each failed delete put its mail back.
@MainActor
public final class ServerLane<Item> {
    private var waiting: [String: [Item]] = [:]
    private var busy: Set<String> = []

    public init() {}

    public func add(_ item: Item, lane: String, run: @escaping @MainActor ([Item]) async -> Void) {
        waiting[lane, default: []].append(item)
        guard busy.insert(lane).inserted else { return }
        Task { @MainActor in
            while let batch = waiting.removeValue(forKey: lane), !batch.isEmpty { await run(batch) }
            busy.remove(lane)
        }
    }
}
