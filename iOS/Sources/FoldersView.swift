import SwiftUI
import InboxCore

/// Every account's folders: Sent, Archive, Drafts, Junk and Trash first, then the person's own.
/// A folder opens with its newest mail, fetched when opened (the inbox is what's kept).
struct FoldersView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
              Group {
                ForEach(store.accounts) { a in
                    let mine = store.folderList(of: a.id)
                    if !mine.isEmpty {
                        Section(store.accounts.count > 1 ? a.email : "") {
                            ForEach(mine) { f in
                                NavigationLink {
                                    FolderView(folder: f)
                                } label: {
                                    Label(f.role?.title.ui ?? f.display, systemImage: Self.icon(f.role))
                                        .foregroundStyle(Ink.ink)
                                }
                            }
                        }
                    }
                }
                          }
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .overlay {
                if store.accounts.allSatisfy({ store.folderList(of: $0.id).isEmpty }) {
                    ContentUnavailableView("No folders yet".ui, systemImage: "folder",
                                           description: Text("They show after the next check for mail.".ui))
                }
            }
            .navigationTitle("Folders".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
            // Writing from here (a reply, a draft continued): over this sheet, not behind it.
            .sheet(item: Binding(get: { store.composing }, set: { store.composing = $0 })) { ComposeView(start: $0) }
        }
    }

    static func icon(_ role: Folder.Role?) -> String {
        switch role {
        case .inbox: "tray"
        case .sent: "paperplane"
        case .archive: "archivebox"
        case .drafts: "doc"
        case .junk: "xmark.bin"
        case .trash: "trash"
        case nil: "folder"
        }
    }
}

/// One folder's newest mail, fetched when opened.
struct FolderView: View {
    @Environment(PhoneStore.self) private var store
    let folder: Folder
    @State private var mail: [MessageSummary] = []
    @State private var loading = true
    @State private var error: String?
    @State private var emptying = false

    var body: some View {
        List {
          Group {
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            ForEach(mail) { m in
                NavigationLink {
                    MessageView(message: m)
                } label: {
                    MailRow(message: m, mark: nil, code: nil)
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .listRowSeparatorTint(Ink.hairline)
                // Swipe right: back to the inbox (from the Trash, the Archive, anywhere).
                .swipeActions(edge: .leading, allowsFullSwipe: folder.role != .inbox) {
                    if folder.role != .inbox {
                        Button { restore(m) } label: {
                            Label(folder.role == .trash ? "Restore".ui : "Move to Inbox".ui, systemImage: "arrow.uturn.backward")
                        }
                        .tint(Ink.swipe)
                    }
                }
                // Swipe left in the Trash: gone for good, red.
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if folder.role == .trash {
                        Button(role: .destructive) { store.delete(m); mail.removeAll { $0.id == m.id } } label: {
                            Label("Delete for Good".ui, systemImage: "trash")
                        }
                        .tint(.red)
                    }
                }
            }
                  }
          .listRowBackground(Ink.card)
        }
        .scrollContentBackground(.hidden)
        .background(Ink.ground)
        .listStyle(.plain)
        .overlay {
            if loading { ProgressView() }
            else if mail.isEmpty, error == nil { ContentUnavailableView("Nothing here".ui, systemImage: FoldersView.icon(folder.role)) }
        }
        .navigationTitle(folder.role?.title.ui ?? folder.display)
        .toolbar {
            if folder.role == .trash {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Empty Trash".ui, role: .destructive) { emptying = true }.tint(.red).disabled(mail.isEmpty)
                }
            }
        }
        .confirmationDialog(String(format: "Delete %lld mails for good?".ui, mail.count), isPresented: $emptying, titleVisibility: .visible) {
            Button("Empty Trash".ui, role: .destructive) {
                Task {
                    do { try await store.empty(folder); mail = [] } catch { self.error = error.localizedDescription }
                }
            }
        } message: {
            Text("They can't be brought back.".ui)
        }
        .refreshable { await load() }
        // Back from a mail (archived, deleted, read): the folder as it is now.
        .task { await load() }
    }

    private func restore(_ m: MessageSummary) {
        withAnimation { mail.removeAll { $0.id == m.id } }
        Task {
            do { try await store.restore(m) } catch {
                self.error = error.localizedDescription
                await load()
            }
        }
    }

    private func load() async {
        do {
            mail = try await store.folderMail(folder)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}
