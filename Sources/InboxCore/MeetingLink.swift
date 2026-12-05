import Foundation

/// The video-call link in an invitation, for a Join button.
public enum MeetingLink {
    static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com",
                        "whereby.com", "facetime.apple.com", "meet.jit.si", "gotomeeting.com", "telemost.yandex.ru"]

    /// "Zoom", "Google Meet"…: for the button's help.
    public static func service(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        let names = ["zoom.us": "Zoom", "meet.google.com": "Google Meet", "teams.microsoft.com": "Microsoft Teams", "teams.live.com": "Microsoft Teams",
                     "webex.com": "Webex", "whereby.com": "Whereby", "facetime.apple.com": "FaceTime", "meet.jit.si": "Jitsi Meet",
                     "gotomeeting.com": "GoTo Meeting", "telemost.yandex.ru": "Yandex Telemost"]
        return names.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value ?? host
    }

    public static func find(in texts: String?...) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for case let text? in texts {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, url.scheme == "https", let host = url.host?.lowercased() else { continue }
                if hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
}
