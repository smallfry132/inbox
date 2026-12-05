import AppKit

/// Quitting with a sheet open (a mail being written, a PDF being signed): macOS would silently
/// refuse. Inbox asks instead, says what would be lost, and on Quit closes the sheets and quits.
@MainActor
enum QuitGuard {
    /// ⌘Q and Inbox › Quit Inbox.
    private static var confirmed = false

    static func quit() {
        guard confirm() else { return }
        confirmed = true
        closeSheets()
        // Next turn of the run loop, once the sheets are gone.
        DispatchQueue.main.async { NSApp.terminate(nil) }
        // A sheet SwiftUI still holds makes AppKit refuse even now. The person said Quit and
        // nothing more is kept at quit (the database writes as it goes), so leave anyway.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            UserDefaults.standard.synchronize()
            exit(0)
        }
    }

    /// Quit from the Dock, logging out, a script: the same question, if anything is open.
    static func shouldTerminate() -> NSApplication.TerminateReply {
        guard confirmed || confirm() else { return .terminateCancel }
        closeSheets()
        return .terminateNow
    }

    private static var sheets: [NSWindow] { NSApp.windows.compactMap(\.attachedSheet) }

    /// True to quit. Asks only when something would be lost: a mail being written, a PDF being
    /// signed. Any other sheet (Attachments, Outbox…) just closes.
    private static func confirm() -> Bool {
        guard !sheets.isEmpty else { return true }
        let store = Live.store
        let signing = store?.signing != nil || NSApp.windows.contains { $0.attachedSheet != nil && $0.title.lowercased().hasSuffix(".pdf") }
        guard store?.composing != nil || signing else { return true }
        let alert = NSAlert()
        alert.messageText = "Quit Inbox?".ui
        alert.informativeText = store?.composing != nil
            ? "The mail you're writing hasn't been sent. It will be lost.".ui
            : "The PDF you're signing will be closed without being sent.".ui
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Quit".ui).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel".ui)
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func closeSheets() {
        Live.store?.composing = nil
        Live.store?.signing = nil
        for window in NSApp.windows {
            guard let sheet = window.attachedSheet else { continue }
            window.endSheet(sheet)
            sheet.orderOut(nil)
        }
    }
}
