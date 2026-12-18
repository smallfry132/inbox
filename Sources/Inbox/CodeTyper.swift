import AppKit
import ApplicationServices

/// Types a sign-in code into whatever field is active in the front app, as if typed by hand: the notch's
/// Fill. The notch never takes focus, so the field the person was in still has it. Typing into other apps
/// needs Accessibility permission (System Settings › Privacy & Security › Accessibility); macOS asks once.
@MainActor
enum CodeTyper {
    /// Allowed to send keystrokes to other apps.
    static var allowed: Bool { AXIsProcessTrusted() }

    /// Shows the system's request for Accessibility permission (once; afterwards Settings is the way).
    static func ask() {
        // The value of kAXTrustedCheckOptionPrompt, written out: the global isn't concurrency-safe in Swift 6.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Digits and letters only ("482 913" → "482913"), typed as text events so the keyboard layout doesn't
    /// matter. False when not allowed (nothing typed).
    @discardableResult
    static func type(_ code: String) async -> Bool {
        guard allowed else { return false }
        let plain = code.filter { $0.isLetter || $0.isNumber }
        let source = CGEventSource(stateID: .hidSystemState)
        for character in plain {
            let units = Array(String(character).utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.post(tap: .cghidEventTap)
            }
            // A little room between keys: some sites move the focus box by box as digits come in.
            try? await Task.sleep(for: .milliseconds(25))
        }
        return true
    }
}
