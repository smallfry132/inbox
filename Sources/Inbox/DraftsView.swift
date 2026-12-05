import SwiftUI
import InboxCore

/// Mail being written: reopen to go on, or throw away. Kept on this Mac and in each
/// account's Drafts folder.
struct DraftsSheet: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Drafts").font(size: 18, weight: .semibold)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if store.drafts.isEmpty {
                Text("Nothing being written.").font(size: 13).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.drafts) { draft in row(draft) }
                }
            }
            Text("Saved as you type, here and in your account's Drafts folder, so closing the window or quitting loses nothing.".ui)
                .font(size: 11.5).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 560, height: 420)
        .background(Palette.ground)
    }

    private func row(_ draft: Draft) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                dismiss()
                store.openDraft(draft)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.title).font(size: 13, weight: .medium).lineLimit(1)
                    let to = draft.message.to.map { $0.name.isEmpty ? $0.email : $0.name }.joined(separator: ", ")
                    Text([to.isEmpty ? "No recipient yet".ui : String(format: "To %@".ui, to),
                          store.accountLabel(draft.account),
                          draft.saved.formatted(.relative(presentation: .named))].joined(separator: " · "))
                        .font(size: 11.5).foregroundStyle(Palette.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the draft to go on writing".ui)
            Button { store.discardDraft(draft.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Delete this draft".ui).accessibilityLabel(String(format: "Delete the draft %@".ui, draft.title))
        }
        .padding(12)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Shows the Drafts sheet when the store asks.
struct DraftsPresenter: View {
    @Environment(MailStore.self) private var store
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .sheet(isPresented: Binding(get: { store.showingDrafts }, set: { store.showingDrafts = $0 })) { DraftsSheet() }
    }
}
