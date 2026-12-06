import SwiftUI
import Translation
import InboxCore

/// "This mail is in Spanish · Translate", as on the Mac: Apple's translation on this iPhone (iOS may
/// first offer to download the language). HTML is translated run of text by run, so its layout stays.
/// The bar shows when the mail is in another language than the one chosen (or the iPhone's).
struct TranslateBar: View {
    let text: String
    let html: String?
    /// The translation, for the mail view to show instead of the original.
    @Binding var translated: String?
    @Binding var showing: Bool
    @AppStorage("translateTarget") private var target = ""
    @State private var working = false
    @State private var failed: String?
    @State private var request = 0

    static let choices = ["", "en", "de", "ru", "vi", "zh-Hans"]
    static func name(_ code: String) -> String {
        code.isEmpty ? "This iPhone's language".ui : (Locale.current.localizedString(forIdentifier: code) ?? code)
    }

    private var pieces: [String] {
        if let html { return HTMLText.runs(html).map { HTMLText.decode(String(html[$0])) } }
        return MailLanguage.paragraphs(text)
    }

    private func assemble(_ out: [String]) -> String {
        if let html { return HTMLText.replacing(html, HTMLText.runs(html), with: out) }
        return out.joined(separator: "\n\n")
    }

    var body: some View {
        let language = MailLanguage.detect(text)
        if let language, !ProcessInfo.processInfo.arguments.contains("-demo"),
           target.isEmpty ? MailLanguage.isForeign(language) : !MailLanguage.same(language, target) {
            let name = Locale.current.localizedString(forLanguageCode: language) ?? language
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "translate").foregroundStyle(Ink.muted)
                    Text(showing ? String(format: "Translated from %@ on this iPhone.".ui, name) : String(format: "This mail is in %@.".ui, name))
                        .font(.system(size: 13)).foregroundStyle(Ink.muted)
                    Spacer(minLength: 6)
                    if working { ProgressView().controlSize(.small) }
                    else if showing { Button("Show Original".ui) { showing = false }.font(.system(size: 13, weight: .semibold)) }
                    else {
                        Menu {
                            Picker("Translate into".ui, selection: $target) {
                                ForEach(Self.choices, id: \.self) { Text(Self.name($0)).tag($0) }
                            }
                        } label: { Image(systemName: "chevron.down.circle").foregroundStyle(Ink.muted) }
                        Button("Translate".ui) { start() }.font(.system(size: 13, weight: .semibold))
                    }
                }
                if let failed { Text(failed).font(.system(size: 12.5)).foregroundStyle(.red) }
            }
            .padding(12)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .modifier(TranslateTask(source: language, target: target, pieces: pieces, request: request) { result in
                working = false
                switch result {
                case .success(let out): translated = assemble(out); showing = true; failed = nil
                case .failure(let e):
                    failed = (e is CancellationError || "\(e)".lowercased().contains("cancel"))
                        ? "The language wasn't downloaded. Tap Translate again, or add it in Settings › General › Language & Region.".ui
                        : e.localizedDescription
                }
            })
            // Another language chosen: what was translated is in the old one.
            .onChange(of: target) { translated = nil; showing = false; failed = nil }
        }
    }

    private func start() {
        if translated != nil { showing = true; return }
        working = true
        failed = nil
        request += 1
    }
}

/// Runs a translation each time `request` goes up, piece by piece; iOS asks to download a language if needed.
private struct TranslateTask: ViewModifier {
    let source: String
    let target: String
    let pieces: [String]
    let request: Int
    let done: (Result<[String], Error>) -> Void
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                let wanted = pieces.enumerated().filter { $0.element.contains(where: \.isLetter) }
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
                if configuration?.source == fresh.source, configuration?.target == fresh.target {
                    configuration?.invalidate()
                } else {
                    configuration = fresh
                }
            }
    }
}
