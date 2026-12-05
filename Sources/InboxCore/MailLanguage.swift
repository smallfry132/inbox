import Foundation
import NaturalLanguage

/// Which language a mail is in, read on the Mac (NaturalLanguage), and
/// whether that's one the reader has set their Mac to.
public enum MailLanguage {
    /// "de", "ru", "vi", "zh-Hans"… or nil when the text is too short or mixed to tell.
    public static func detect(_ text: String) -> String? {
        let sample = String(text.prefix(2000))
        guard sample.split(whereSeparator: \.isWhitespace).count >= 4 || sample.count >= 12 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.6,
              language != .undetermined else { return nil }
        return language.rawValue
    }

    /// Not one of the Mac's languages ("en-US", "vi-VN", "zh-Hans-CN"…), compared by language only.
    public static func isForeign(_ code: String, preferred: [String] = Locale.preferredLanguages) -> Bool {
        let base = Self.base(code)
        return !preferred.contains { Self.base($0) == base }
    }

    /// The same language, region and script aside: "zh-Hans" and "zh", "en-US" and "en".
    public static func same(_ a: String, _ b: String) -> Bool { base(a) == base(b) }

    /// "zh-Hans-CN" → "zh", "en-US" → "en".
    static func base(_ code: String) -> String {
        String(code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
    }

    /// Paragraphs to translate one by one (keeps the layout), and how to put them back.
    public static func paragraphs(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
    }
}
