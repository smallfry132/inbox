import AppKit

/// An experiment: a sign-in code that arrives on this Mac goes to your iPhone at once, as an iMessage to
/// yourself. Inbox has no server and no push of its own; Messages does, end to end encrypted by Apple, and
/// iOS offers codes from Messages above the keyboard. Off unless turned on in Settings › Codes.
/// Needs the Mac awake with Inbox running, and macOS's permission for Inbox to control Messages (asked once).
@MainActor
enum CodeForwarder {
    static var on: Bool { UserDefaults.standard.bool(forKey: "forwardCodes") }
    /// Your own iMessage address: the phone number or Apple Account mail your iPhone receives iMessages at.
    static var address: String { (UserDefaults.standard.string(forKey: "forwardCodesTo") ?? "").trimmingCharacters(in: .whitespaces) }

    /// "Your GitHub code is 482913", then Apple's line for a code that belongs to a site, "@github.com #482913":
    /// iOS reads the code from that line and offers it on that site (and apps tied to it).
    /// `site`: the sender's domain; without one, only the sentence.
    static func text(code: String, sender: String, site: String = "") -> String {
        let plain = code.filter { $0.isLetter || $0.isNumber }
        let sentence = sender.isEmpty ? "Your code is \(plain)" : "Your \(sender) code is \(plain)"
        let domain = site.lowercased()
        // A real domain only: letters, digits, dots and hyphens, with a dot in it.
        guard domain.contains("."), domain.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return sentence }
        return "\(sentence)\n\n@\(domain) #\(plain)"
    }

    /// nil when Messages took it; otherwise what went wrong, to show.
    @discardableResult
    static func send(_ text: String) -> String? {
        let to = address
        guard !to.isEmpty else { return "Enter your iMessage address first." }
        // Quotes and backslashes can't end the AppleScript string early.
        func quoted(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        let source = """
        tell application "Messages"
            set theService to 1st account whose service type = iMessage
            send \(quoted(text)) to participant \(quoted(to)) of theService
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return nil }
        // -1743: the person said no to "Inbox wants to control Messages" (System Settings › Privacy & Security › Automation).
        if (error[NSAppleScript.errorNumber] as? Int) == -1743 {
            return "Inbox isn't allowed to control Messages. Turn it on in System Settings › Privacy & Security › Automation."
        }
        return (error[NSAppleScript.errorMessage] as? String) ?? "Messages didn't take it."
    }
}
