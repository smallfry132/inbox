import AppKit
import Observation

/// Whether ⌘ alone is being held, so the account squares can show their ⌘1…⌘9 numbers, as Search does with its tabs.
@Observable @MainActor
final class CommandKey {
    static let shared = CommandKey()
    private(set) var held = false
    @ObservationIgnored private var pending: DispatchWorkItem?

    private init() {
        NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            self?.update(event)
            return event
        }
    }

    private func update(_ event: NSEvent) {
        pending?.cancel()
        let onlyCommand = event.type == .flagsChanged
            && event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command
        guard onlyCommand else { held = false; return }
        // A short wait, so a quick ⌘C or ⌘K doesn't flash the numbers.
        let work = DispatchWorkItem { [weak self] in self?.held = true }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
}
