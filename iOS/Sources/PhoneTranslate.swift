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
    /// Settings › Opening mail: mail not in your languages translates as it opens.
    @AppStorage("autoTranslate") private var auto = false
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
        // Automatic: only for mail not in your languages. A language you picked keeps the button, so the
        // arrow can switch back even on mail already in it (translating is greyed out then).
        let already = !target.isEmpty && MailLanguage.same(language ?? "", target)
        if let language, !ProcessInfo.processInfo.arguments.contains("-demo"),
           target.isEmpty ? MailLanguage.isForeign(language) : true {
            let name = Locale.current.localizedString(forLanguageCode: language) ?? language
            VStack(alignment: .leading, spacing: 6) {
                // A small capsule: the icon translates (or shows the original again), the arrow picks the language.
                HStack(spacing: 2) {
                    Button { if showing { showing = false } else { start() } } label: {
                        if working { ProgressView().controlSize(.small) }
                        else { Image(systemName: "translate").symbolVariant(showing ? .fill : .none) }
                    }
                    .frame(width: 34, height: 34).contentShape(Rectangle())
                    .disabled(working || (already && !showing))
                    .opacity(already && !showing ? 0.35 : 1)
                    .accessibilityLabel(showing ? "Show Original".ui : String(format: "Translate from %@".ui, name))
                    Menu {
                        Picker("Translate into".ui, selection: $target) {
                            ForEach(Self.choices, id: \.self) { Text(Self.name($0)).tag($0) }
                        }
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.muted)
                            .frame(width: 24, height: 34).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Translate into".ui)
                }
                .font(.system(size: 15, weight: .medium)).foregroundStyle(Ink.ink)
                .padding(.trailing, 6)
                .background(Ink.chip, in: Capsule())
                .buttonStyle(.plain)
                if let failed { Text(failed).font(.system(size: 12.5)).foregroundStyle(.red) }
            }
            .onAppear { if auto, !already, translated == nil, !working { start() } }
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
