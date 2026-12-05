import SwiftUI
import Translation
import InboxCore

/// Languages Inbox offers to translate into: "" is the Mac's own language.
enum TranslateTarget {
    static let choices = ["", "en", "de", "ru", "vi", "zh-Hans"]

    static func name(_ code: String) -> String {
        code.isEmpty ? "Your Mac's language".ui : (Locale.current.localizedString(forIdentifier: code) ?? code)
    }
}

/// A mail's text in the chosen language, with Apple's own translation (on
/// the Mac; macOS may first offer to download the language pair). The bar
/// shows when the mail is in another language than the one chosen, or, with
/// the Mac's language, in none of the Mac's languages.
struct TranslatableBody<Original: View>: View {
    let id: String
    let text: String
    /// An HTML mail is translated in place, run of text by run, so its layout stays.
    var html: String? = nil
    @ViewBuilder var original: Original

    /// What goes to the translator: the HTML's text runs, or the text's paragraphs.
    private var pieces: [String] {
        if let html { return HTMLText.runs(html).map { HTMLText.decode(String(html[$0])) } }
        return MailLanguage.paragraphs(text)
    }

    /// The translated pieces back together: HTML with the runs replaced, or paragraphs.
    private func assemble(_ translated: [String]) -> String {
        if let html { return HTMLText.replacing(html, HTMLText.runs(html), with: translated) }
        return translated.joined(separator: "\n\n")
    }

    @AppStorage("autoTranslate") private var auto = false
    @AppStorage("translateTarget") private var target = ""
    @State private var translated: String?
    @State private var showing = false
    @State private var working = false
    @State private var failed: String?
    @State private var request: Int = 0
    /// The language pair isn't on the Mac yet: macOS asks to download it on the first Translate.
    @State private var needsDownload = false

    private func offered(_ language: String?) -> Bool {
        // The demo shows nobody's language settings in screenshots.
        guard let language, !MailStore.demo else { return false }
        return target.isEmpty ? MailLanguage.isForeign(language) : !MailLanguage.same(language, target)
    }

    var body: some View {
        let language = MailLanguage.detect(text)
        let offer = offered(language)
        VStack(alignment: .leading, spacing: 12) {
            if #available(macOS 15.0, *), offer, let language {
                bar(language)
                    .modifier(TranslateTask(source: language, target: target, pieces: pieces, request: request) { result in
                        working = false
                        switch result {
                        case .success(let t): translated = assemble(t); showing = true; failed = nil; needsDownload = false
                        case .failure(let e):
                            // Cancelled is what macOS reports when its language download didn't happen.
                            failed = (e is CancellationError || "\(e)".lowercased().contains("cancel"))
                                ? "The language wasn't downloaded. Click Translate with Inbox in front, or add it in System Settings.".ui
                                : e.localizedDescription
                        }
                    })
                    .task(id: language + "→" + target) {
                        let to = target.isEmpty ? Locale.current.language : Locale.Language(identifier: target)
                        let status = await LanguageAvailability().status(from: Locale.Language(identifier: language), to: to)
                        needsDownload = status == .supported
                    }
            }
            if showing, let translated, html != nil {
                MailHTMLBody(id: id, html: translated)
            } else if showing, let translated {
                Text(translated)
                    .font(size: 14).lineSpacing(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                original
            }
        }
        .onAppear { if auto, offer, translated == nil { start() } }
        .onChange(of: id) { reset(); if auto, offered(MailLanguage.detect(text)) { start() } }
        // Another language chosen: what was translated is in the old one.
        .onChange(of: target) { reset() }
    }

    private func reset() { translated = nil; showing = false; failed = nil; working = false }

    private func start() {
        if translated != nil { showing = true; return }
        working = true
        request += 1
    }

    private func bar(_ language: String) -> some View {
        let name = Locale.current.localizedString(forLanguageCode: language) ?? language
        return HStack(spacing: 10) {
            Image(systemName: "translate").foregroundStyle(Palette.muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(showing ? String(format: "Translated from %@ on this Mac.".ui, name) : String(format: "This mail is in %@.".ui, name))
                    .font(size: 12).foregroundStyle(Palette.muted)
                if let failed {
                    Text(failed).font(size: 11.5).foregroundStyle(Palette.unsafe).fixedSize(horizontal: false, vertical: true)
                } else if needsDownload, !showing {
                    Text(String(format: "macOS downloads %@ once, then it works offline.".ui, name))
                        .font(size: 11.5).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 8)
            if failed != nil {
                Button("Languages…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension?translation")!)
                }
            }
            Menu {
                Picker("Translate into", selection: $target) {
                    ForEach(TranslateTarget.choices, id: \.self) { Text(TranslateTarget.name($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(String(format: "Into %@".ui, TranslateTarget.name(target)))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Translate into")
            if working {
                ProgressView().controlSize(.small)
            } else if showing {
                Button("Show Original") { showing = false }
            } else {
                Button("Translate") { start() }
            }
        }
        .font(size: 12)
        .padding(.horizontal, 12).frame(minHeight: 36)
        .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Runs a translation each time `request` goes up: paragraph by paragraph, so
/// the mail keeps its shape. macOS shows its own download prompt if needed.
@available(macOS 15.0, *)
private struct TranslateTask: ViewModifier {
    let source: String
    /// "" for the Mac's own language.
    let target: String
    let pieces: [String]
    let request: Int
    let done: (Result<[String], Error>) -> Void
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                // Only pieces with words go to the translator; the rest stay as they are.
                let wanted = pieces.enumerated().filter { $0.element.contains(where: \.isLetter) }
                // The session and requests live only in this task: nothing else touches them.
                nonisolated(unsafe) let requests = wanted.map { i, p in
                    TranslationSession.Request(sourceText: p.trimmingCharacters(in: .whitespacesAndNewlines), clientIdentifier: String(i))
                }
                nonisolated(unsafe) let session = session
                do {
                    let responses = try await session.translations(from: requests)
                    var out = pieces
                    for r in responses { if let i = r.clientIdentifier.flatMap(Int.init), i < out.count { out[i] = r.targetText } }
                    done(.success(out))
                } catch {
                    done(.failure(error))
                }
            }
            .onChange(of: request) {
                let fresh = TranslationSession.Configuration(source: Locale.Language(identifier: source),
                                                            target: target.isEmpty ? nil : Locale.Language(identifier: target))
                // Same pair again: invalidate, which runs it again; another pair: a new configuration.
                if configuration?.source == fresh.source, configuration?.target == fresh.target {
                    configuration?.invalidate()
                } else {
                    configuration = fresh
                }
            }
    }
}
