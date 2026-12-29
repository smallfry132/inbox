import SwiftUI
import QuickLook
import InboxCore

/// Every attachment in the mail kept on this iPhone, in any folder, newest first; a tap previews it.
/// The Mac's Attachments, from the side menu's bottom corner.
struct AttachmentsView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    /// Logos and icons a mail's own layout brings along: out of the list unless asked for.
    @AppStorage("attachmentsInline") private var showInline = false
    @State private var all: [PhoneStore.Attached] = []
    @State private var previewing: URL?
    @State private var loading: String?
    @State private var failed: String?

    private var shown: [PhoneStore.Attached] {
        let t = typed.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { (showInline || !$0.inline) && (t.isEmpty || $0.name.lowercased().contains(t) || $0.message.from.display.lowercased().contains(t)) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let failed { Text(failed).font(.footnote).foregroundStyle(.red) }
                ForEach(shown) { e in
                    Button { Task { await open(e) } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: ComposeView.icon(URL(fileURLWithPath: e.name))).font(.ui(size: 17)).foregroundStyle(Ink.muted).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.name).font(.ui(size: 16)).foregroundStyle(Ink.ink).lineLimit(1)
                                Text(([e.bytes.map { Int64($0).formatted(.byteCount(style: .file)) }, e.message.from.display, e.message.subject] as [String?])
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.ui(size: 13)).foregroundStyle(Ink.muted).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if loading == e.id { ProgressView().controlSize(.small) }
                        }
                    }
                    .listRowBackground(Ink.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .overlay {
                if shown.isEmpty {
                    Text(typed.isEmpty ? "Attachments of mails you've opened show here.".ui : "Nothing matches.".ui)
                        .font(.ui(size: 15)).foregroundStyle(Ink.muted).multilineTextAlignment(.center).padding(40)
                }
            }
            .searchable(text: $typed, prompt: "Name or sender".ui)
            .navigationTitle("Attachments".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Toggle("Pictures inside mails".ui, isOn: $showInline)
                    } label: { Image(systemName: showInline ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
                    .accessibilityLabel("Filter".ui)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } }
            }
            .quickLookPreview($previewing)
            .onAppear { all = store.allAttachments() }
        }
    }

    private func open(_ e: PhoneStore.Attached) async {
        loading = e.id; failed = nil
        defer { loading = nil }
        do { previewing = try await store.attachment(e.name, of: e.message) } catch {
            failed = String(format: "Couldn't open %@: %@".ui, e.name, error.localizedDescription)
        }
    }
}
