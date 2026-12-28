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

/// One mail's translation, shared by its buttons (in the header, under Verified) and its text below.
@MainActor @Observable
final class TranslationState {
    /// The mail this is about: another one starts afresh.
    var id = ""
    var translated: String?
    var showing = false
    var working = false
    var failed: String?
    var request = 0
    /// The language pair isn't on the Mac yet: macOS asks to download it on the first Translate.
    var needsDownload = false

    func reset(for id: String) { self.id = id; translated = nil; showing = false; failed = nil; working = false }

    func start() {
        if translated != nil { showing = true; return }
        working = true
        request += 1
    }
}

/// The two small buttons in a mail's header, under Verified: Load images, and Translate with
/// its arrow for the language (Apple's translation, on the Mac; macOS may first offer to download
/// the pair). Translate shows when the mail is in another language than the one chosen, or, with
/// the Mac's language, in none of the Mac's languages; a language you picked keeps it, so the
/// arrow can switch back even on mail already in it.
struct TranslateControls: View {
    @Environment(MailStore.self) private var store
    @AppStorage("loadRemoteImages") private var alwaysLoad = false
    @AppStorage("autoTranslate") private var auto = false
    @AppStorage("translateTarget") private var target = ""
    let id: String
    let text: String
    var html: String? = nil
    let state: TranslationState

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

    private func offered(_ language: String?) -> Bool {
        // The demo shows nobody's language settings in screenshots.
        guard language != nil, !MailStore.demo else { return false }
        return target.isEmpty ? MailLanguage.isForeign(language!) : true
    }

    /// This mail's images, once.
    private func loadImages() {
        store.remoteAllowed.insert(id)
        let kept = html.map { Trackers.remove(from: $0).removed } ?? 0
        if kept > 0 { store.notice = String(format: kept == 1 ? "Images loaded. 1 tracker kept out.".ui : "Images loaded. %lld trackers kept out.".ui, kept) }
    }

    /// Already in the language picked: nothing to translate.
    private func already(_ language: String?) -> Bool { !target.isEmpty && MailLanguage.same(language ?? "", target) }

    var body: some View {
        let language = store.scan("language", id, text, html, empty: String?.none) { [text] in MailLanguage.detect(text) }
        let offer = offered(language)
        let hasRemote = store.scan("remote", id, text, html, empty: false) { [html] in html.map(MailHTML.hasRemoteContent) ?? false }
        let message = store.message(id)
        let sender = message.map { store.realSender($0) }
        let bySender = message.map(store.imagesFrom) ?? false
        let remote = hasRemote && !alwaysLoad && !store.imagesAllowed(id)
        HStack(spacing: 8) {
            if remote {
                HStack(spacing: 0) {
                    Button { loadImages() } label: {
                        Image(systemName: "photo").font(size: 13).frame(width: 30, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Load images. They're off, so the sender can't see that you opened this. Tracking pixels stay out even then.".ui)
                    .accessibilityLabel("Load images")
                    if let sender {
                        Menu {
                            Button("Load Once".ui) { loadImages() }
                            Button("Always Load from This Sender".ui) {
                                if let message { store.loadImages(from: message) }
                                store.notice = String(format: "Images from %@ load by themselves now. Tracking pixels stay out.".ui, sender)
                            }
                        } label: {
                            Image(systemName: "chevron.down").font(size: 9, weight: .bold).foregroundStyle(Palette.muted)
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .frame(width: 22, height: 28)
                        .help("Load images once, or always from this sender".ui)
                    }
                }
                .background(Palette.wash, in: Capsule())
            } else if hasRemote, bySender, !alwaysLoad, let sender {
                // Loaded because the sender is always allowed: the way back.
                Menu {
                    Button("Stop Loading from This Sender".ui) { if let message { store.loadImages(from: message, false) } }
                } label: {
                    Image(systemName: "photo.fill").font(size: 13)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .frame(width: 30, height: 28)
                .background(Palette.wash, in: Capsule())
                .help(String(format: "Images from %@ load by themselves".ui, sender))
                .accessibilityLabel(String(format: "Images from %@ load by themselves".ui, sender))
            }
            if #available(macOS 15.0, *), offer, let language { translateButton(language) }
        }
        .onAppear {
            if state.id != id { state.reset(for: id) }
            if auto, offer, state.translated == nil, !already(language) { state.start() }
        }
        .onChange(of: id) {
            state.reset(for: id)
            if auto, offered(MailLanguage.detect(text)), !already(MailLanguage.detect(text)) { state.start() }
        }
        // Another language chosen: what was translated is in the old one.
        .onChange(of: target) { state.reset(for: id) }
    }

    /// The small capsule: the icon translates (or shows the original again), the arrow picks the language.
    @available(macOS 15.0, *)
    private func translateButton(_ language: String) -> some View {
        let name = Locale.current.localizedString(forLanguageCode: language) ?? language
        let same = already(language)
        let showing = state.showing && state.id == id
        return HStack(spacing: 0) {
            Button { if showing { state.showing = false } else { state.start() } } label: {
                Group {
                    if state.working { ProgressView().controlSize(.small) }
                    else { Image(systemName: "translate").symbolVariant(showing ? .fill : .none) }
                }
                .font(size: 13).frame(width: 30, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state.working || (same && !showing))
            .opacity(same && !showing ? 0.35 : 1)
            .help(showing ? "Show Original".ui
                  : state.needsDownload ? String(format: "Translate from %@. macOS downloads %@ once, then it works offline.".ui, name, name)
                  : String(format: "Translate from %@".ui, name))
            .accessibilityLabel(showing ? "Show Original".ui : String(format: "Translate from %@".ui, name))
            Menu {
                Picker("Translate into", selection: $target) {
                    ForEach(TranslateTarget.choices, id: \.self) { Text(TranslateTarget.name($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "chevron.down").font(size: 9, weight: .bold).foregroundStyle(Palette.muted)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: 22, height: 28)
            .help(String(format: "Into %@".ui, TranslateTarget.name(target)))
        }
        .padding(.trailing, 4)
        .background(Palette.wash, in: Capsule())
        .modifier(TranslateTask(source: language, target: target, pieces: pieces, request: state.request) { result in
            state.working = false
            switch result {
            case .success(let t): state.translated = assemble(t); state.showing = true; state.failed = nil; state.needsDownload = false
            case .failure(let e):
                // Cancelled is what macOS reports when its language download didn't happen.
                state.failed = (e is CancellationError || "\(e)".lowercased().contains("cancel"))
                    ? "The language wasn't downloaded. Click Translate with Inbox in front, or add it in System Settings.".ui
                    : e.localizedDescription
            }
        })
        .task(id: language + "→" + target) {
            let to = target.isEmpty ? Locale.current.language : Locale.Language(identifier: target)
            let status = await LanguageAvailability().status(from: Locale.Language(identifier: language), to: to)
            state.needsDownload = status == .supported
        }
    }
}

/// A mail's text, or its translation once Translate (in the header) has one.
struct TranslatableBody<Original: View>: View {
    let id: String
    var html: String? = nil
    let state: TranslationState
    @ViewBuilder var original: Original

    var body: some View {
        let mine = state.id == id
        VStack(alignment: .leading, spacing: 12) {
            if mine, let failed = state.failed {
                HStack(spacing: 8) {
                    Text(failed).font(size: 11.5).foregroundStyle(Palette.unsafe).fixedSize(horizontal: false, vertical: true)
                    Button("Languages…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension?translation")!)
                    }
                    .font(size: 11.5)
                }
            }
            if mine, state.showing, let translated = state.translated, html != nil {
                MailHTMLBody(id: id, html: translated)
            } else if mine, state.showing, let translated = state.translated {
                Text(translated)
                    .font(size: 14).lineSpacing(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                original
            }
        }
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
