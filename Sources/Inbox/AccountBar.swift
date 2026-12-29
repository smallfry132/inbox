import SwiftUI
import AppKit
import UniformTypeIdentifiers
import InboxCore

/// The accounts in one line across the top of the window, as a browser's bookmarks: a picture and a name
/// each, the chosen one tinted. A right click gives an account a picture of your own.
struct AccountBar: View {
    @Environment(MailStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var commandKey = CommandKey.shared
    /// The pictures chosen, read from disk once and after a change.
    @State private var icons: [String: NSImage] = [:]
    /// The account being renamed, and what's typed for it.
    @State private var renaming: String?
    @State private var typed = ""
    init() {}

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                item(id: nil, mark: nil, name: "All inboxes".ui)
                ForEach(store.pinnedAccounts) { a in
                    item(id: a.id, mark: a.provider.mark, name: store.accountLabel(a.id))
                        .contextMenu {
                            Button("Rename…") { typed = store.accountNames[a.id] ?? ""; renaming = a.id }
                            Button("Choose Icon…") { choose(for: a.id) }
                            if let picture = icons[a.id] {
                                // For the iPhone: its Settings › the account › Paste from Clipboard.
                                Button("Copy Icon") {
                                    // As PNG and TIFF, spelled out: the iPhone reads either from the shared clipboard.
                                    let board = NSPasteboard.general
                                    board.declareTypes([.png, .tiff], owner: nil)
                                    if let png = AccountIcons.data(a.id) { board.setData(png, forType: .png) }
                                    if let tiff = picture.tiffRepresentation { board.setData(tiff, forType: .tiff) }
                                }
                                Button("Remove Icon") { try? AccountIcons.set(nil, for: a.id); load() }
                            }
                        }
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 30)
        .alert("Rename Account", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Personal, Work…", text: $typed)
            Button("Rename") { if let id = renaming { store.setAccountName(id, typed) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your own name for this account. Empty, it's called by its provider.")
        }
        .onAppear(perform: load)
        .onChange(of: store.accounts.map(\.id)) { load() }
    }

    private func item(id: String?, mark: String?, name: String) -> some View {
        let live = store.selectedAccount == id && !store.calendarOpen
        // Holding ⌘ shows each one's number, as Search does with its tabs: ⌘1 All, ⌘2 the first account…
        let number = id == nil ? 1 : (store.pinnedAccounts.firstIndex { $0.id == id }).map { $0 + 2 }
        // Not in the calendar, where ⌘1–⌘3 are its views.
        let showNumber = commandKey.held && !store.calendarOpen && (number ?? 10) <= 9
        let color: Color? = id.flatMap { store.accounts.count > 1 ? store.accountColor($0) : nil }
        let failing = id.map { store.errors[$0] != nil } ?? false
        // From the calendar, an account is also the way back to its mail.
        return Button { store.calendarOpen = false; store.selectedAccount = id } label: {
            HStack(spacing: 6) {
                Group {
                    if showNumber {
                        Text("\(number ?? 0)").font(size: 10.5, weight: .bold)
                    } else if let id, let picture = icons[id] {
                        Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else if let mark {
                        Text(mark).font(size: 9.5, weight: .bold)
                            .frame(width: 16, height: 16)
                            .background((color ?? Palette.hairline).opacity(0.45), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Image(systemName: "tray.2").font(size: 11)
                    }
                }
                .frame(width: 16, height: 16)
                .animation(Motion.quick(reduce), value: showNumber)
                Text(name).font(size: 12.5, weight: live ? .semibold : .regular).lineLimit(1)
                if failing { Circle().fill(Palette.unsafe).frame(width: 6, height: 6).accessibilityHidden(true) }
            }
            .foregroundStyle(live ? Palette.ink : Palette.muted)
            .padding(.horizontal, 9).frame(height: 26)
            .background(live ? Palette.hairline : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(id.flatMap { store.account($0)?.email } ?? name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(live ? .isSelected : [])
        .accessibilityValue(failing ? "Needs attention".ui : "")
    }

    private func load() {
        icons = Dictionary(uniqueKeysWithValues: store.accounts.compactMap { a in
            AccountIcons.data(a.id).flatMap(NSImage.init(data:)).map { (a.id, $0) }
        })
    }

    private func choose(for id: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let picture = NSImage(contentsOf: url) else { return }
        try? AccountIcons.set(Self.small(picture), for: id)
        load()
    }

    /// The picture's middle square at 64 points, as PNG: all the bar ever shows.
    static func small(_ picture: NSImage, side: CGFloat = 64) -> Data? {
        let from = picture.size
        guard from.width > 0, from.height > 0 else { return nil }
        let crop = min(from.width, from.height)
        let out = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            picture.draw(in: rect, from: NSRect(x: (from.width - crop) / 2, y: (from.height - crop) / 2, width: crop, height: crop),
                         operation: .copy, fraction: 1)
            return true
        }
        return out.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
    }
}

/// Mail or Calendar, at the end of the top bar over both pages: one click there and back, as the iPhone's switch.
struct PlaceSwitch: View {
    @Environment(MailStore.self) private var store
    @AppStorage("showCalendar") private var showCalendar = true

    var body: some View {
        if showCalendar {
            HStack(spacing: 2) {
                side("Mail", icon: "tray", on: !store.calendarOpen) { store.calendarOpen = false }
                side("Calendar", icon: "calendar", on: store.calendarOpen) { store.calendarOpen = true }
            }
            .padding(2)
            .background(Palette.wash, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func side(_ name: String, icon: String, on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Image(systemName: icon).font(size: 12)
                .foregroundStyle(on ? Palette.ink : Palette.muted)
                .frame(width: 30, height: 22)
                .background(on ? Palette.hairline : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name.ui)
        .accessibilityLabel(name.ui)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
