import SwiftUI
import Translation
import InboxCore

/// A mail's text in the reader's language, with Apple's own translation
/// (on the Mac; macOS may first offer to download the language). The bar
/// shows when the mail isn't in one of the Mac's languages; Settings ›
/// General can translate those as they're opened.
struct TranslatableBody<Original: View>: View {
    let id: String
    let text: String
    @ViewBuilder var original: Original

    @AppStorage("autoTranslate") private var auto = false
    @State private var translated: String?
    @State private var showing = false
    @State private var working = false
    @State private var failed: String?
    @State private var request: Int = 0

    var body: some View {
        let language = MailLanguage.detect(text)
        let foreign = language.map { MailLanguage.isForeign($0) } ?? false
        VStack(alignment: .leading, spacing: 12) {
            if #available(macOS 15.0, *), foreign, let language {
                bar(language)
                    .modifier(TranslateTask(source: language, text: text, request: request) { result in
                        working = false
                        switch result {
                        case .success(let t): translated = t; showing = true; failed = nil
                        case .failure(let e): failed = e.localizedDescription
                        }
                    })
            }
            if showing, let translated {
                Text(translated)
                    .font(.system(size: 14)).lineSpacing(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                original
            }
        }
        .onAppear { if auto, foreign, translated == nil { start() } }
        .onChange(of: id) { translated = nil; showing = false; failed = nil; if auto, foreign { start() } }
    }

    private func start() {
        if translated != nil { showing = true; return }
        working = true
        request += 1
    }

    private func bar(_ language: String) -> some View {
        let name = Locale.current.localizedString(forLanguageCode: language) ?? language
        return HStack(spacing: 10) {
            Image(systemName: "translate").foregroundStyle(Palette.muted).accessibilityHidden(true)
            Text(showing ? String(format: "Translated from %@ on this Mac.".ui, name) : String(format: "This mail is in %@.".ui, name))
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
            if let failed { Text(failed).font(.system(size: 11.5)).foregroundStyle(Palette.unsafe).lineLimit(1) }
            Spacer(minLength: 8)
            if working {
                ProgressView().controlSize(.small)
            } else if showing {
                Button("Show Original") { showing = false }
            } else {
                Button("Translate") { start() }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).frame(minHeight: 36)
        .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Runs a translation each time `request` goes up: paragraph by paragraph, so
/// the mail keeps its shape. macOS shows its own download prompt if needed.
@available(macOS 15.0, *)
private struct TranslateTask: ViewModifier {
    let source: String
    let text: String
    let request: Int
    let done: (Result<String, Error>) -> Void
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                let paragraphs = MailLanguage.paragraphs(text)
                // The session and requests live only in this task: nothing else touches them.
                nonisolated(unsafe) let requests = paragraphs.enumerated().map { i, p in
                    TranslationSession.Request(sourceText: p.isEmpty ? " " : p, clientIdentifier: String(i))
                }
                nonisolated(unsafe) let session = session
                do {
                    let responses = try await session.translations(from: requests)
                    var out = paragraphs
                    for r in responses { if let i = r.clientIdentifier.flatMap(Int.init), i < out.count { out[i] = r.targetText } }
                    done(.success(out.joined(separator: "\n\n")))
                } catch {
                    done(.failure(error))
                }
            }
            .onChange(of: request) {
                if configuration == nil {
                    configuration = TranslationSession.Configuration(source: Locale.Language(identifier: source))
                } else {
                    configuration?.invalidate()
                }
            }
    }
}
