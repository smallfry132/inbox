import Foundation

/// The video-call link in an invitation or a mail, for a Join button.
public enum MeetingLink {
    /// Each service's host and the path its meeting links take: "zoom.us/j/…", not "support.zoom.us/hc" or Teams' meetingOptions.
    static let services: [(host: String, name: String, path: String)] = [
        ("zoom.us", "Zoom", #"^/(j|my|w|s|wc)/"#), ("zoom.com", "Zoom", #"^/(j|my|w|s|wc)/"#), ("zoomgov.com", "Zoom", #"^/(j|my|w|s|wc)/"#),
        ("teams.microsoft.com", "Microsoft Teams", #"^/(l/meetup-join|meet)/"#), ("teams.live.com", "Microsoft Teams", #"^/(l/meetup-join|meet)/"#),
        ("meet.google.com", "Google Meet", #"^/([a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/)"#),
        ("webex.com", "Webex", #"^/(meet/|join/|[^/]+/j\.php|wbxmjs/joinservice)"#),
        ("whereby.com", "Whereby", #"^/[^/]+"#), ("facetime.apple.com", "FaceTime", #"^/join"#), ("meet.jit.si", "Jitsi Meet", #"^/[^/]+"#),
        ("gotomeeting.com", "GoTo Meeting", #"^/join/"#), ("goto.com", "GoTo Meeting", #"^/(\d|meeting/|join/)"#),
        ("telemost.yandex.ru", "Yandex Telemost", #"^/j/"#),
    ]

    /// "Zoom", "Google Meet"…: for the button's help.
    public static func service(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        return services.first { host == $0.host || host.hasSuffix("." + $0.host) }?.name ?? host
    }

    public static func find(in texts: String?...) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for case let text? in texts {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url else { continue }
                if let join = meeting(url) ?? unwrapped(url).flatMap(meeting) { return join }
            }
        }
        return nil
    }

    /// A meeting link as such, plain http made https; nil for any other link.
    static func meeting(_ url: URL) -> URL? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased() else { return nil }
        let path = url.path
        let known = services.first { host == $0.host || host.hasSuffix("." + $0.host) }
        // shortcut: any "meet." or "jitsi." host with a room name counts as self-hosted Jitsi; narrow it if it catches other sites.
        let ok = known.map { path.range(of: $0.path, options: .regularExpression) != nil }
            ?? ((host.hasPrefix("meet.") || host.hasPrefix("jitsi.")) && path.range(of: #"^/[\w-]{3,}/?$"#, options: .regularExpression) != nil)
        guard ok else { return nil }
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        c?.scheme = "https"
        return c?.url
    }

    /// Outlook's Safe Links and Google's redirects carry the real link in "url=" or "q=".
    static func unwrapped(_ url: URL) -> URL? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "url" || $0.name == "q" }?.value.flatMap(URL.init(string:))
    }

    /// The lines to dial in by phone ("Dial-in: +49 30 …", "Meeting ID: …", "Passcode: 4711"), for an event's notes.
    public static func dialIn(in text: String) -> String? {
        let words = #"(?i)\b(dial|phone|tel|call in|einwahl|telefon|passcode|password|kennwort|kenncode|meeting id|besprechungs-id|konferenz-id|conference id|pin)\b"#
        var seen = Set<String>()
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { l in
            l.count < 120 && l.rangeOfCharacter(from: .decimalDigits) != nil && !l.contains("://")
                && (l.range(of: words, options: .regularExpression) != nil || l.range(of: #"^\+\d[\d\s().,#-]{7,}"#, options: .regularExpression) != nil)
                && seen.insert(l).inserted
        }
        return lines.isEmpty ? nil : lines.prefix(8).joined(separator: "\n")
    }
}
