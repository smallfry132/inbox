import SwiftUI
import PhotosUI
import Contacts
import ContactsUI
import InboxCore

/// i1 · All inboxes, or one account's: account chips on top, search at the bottom, swipe to
/// archive or mark read, codes copied right from the list.
struct MailList: View {
    @Environment(PhoneStore.self) private var store
    /// iPad: the mail chosen here opens beside the list; on iPhone a tap pushes it.
    var selection: Binding<String?>? = nil
    @AppStorage("swipeLeft") private var left = SwipeAction.archive
    @AppStorage("swipeLeft2") private var left2 = SwipeAction.delete
    @AppStorage("swipeRight") private var right = SwipeAction.snooze
    @AppStorage("swipeRight2") private var right2 = SwipeAction.read
    @State private var snoozing: MessageSummary?
    /// iPhone: a long press starts choosing mails; the top right then acts on all of them.
    private var selecting: Bool { store.selecting }
    @State private var picked: Set<String> = []
    @State private var showingFolders = false
    /// `-settings` opens it at launch, for screenshots.
    @State private var showingSettings = ProcessInfo.processInfo.arguments.contains("-settings")
    /// Pinch to change it (in: denser), or Settings › Mail list.
    @AppStorage("listDensity") private var density = ListDensity.comfortable
    /// The pinch's scale at the last step, so one long pinch can go through all three.
    @State private var pinchBase: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Settings › Accounts row: off, the bar's swipe (and the menu) switch accounts and the list starts higher.
    @AppStorage("accountChips") private var accountChips = true
    /// The large title (the first row) has scrolled under the bar: the small one shows.
    @State private var titleScrolled = false
    /// How many mails the list holds: more as it's scrolled. Every change to the list (and another account's
    /// list sliding in) walks all its mails; with a whole inbox that showed as stutter on a real iPhone.
    @State private var shown = 200

    var body: some View {
        // Fetched texts arriving redraw the list with their previews.
        let _ = store.previewRevision
        // Once per draw: it filters and sorts the whole inbox.
        let all = store.visible
        let visible = all.prefix(shown)
        // A selection only while choosing: with one, a tap picks the row instead of opening it.
        List {
          Group {
            // On iPad the sidebar picks the account.
            // iPhone: the large title and its line drawn as the list's first row, so they slide with the list to
            // another account (the system's large title only swapped its text); see TitleRow.
            if selection == nil {
                TitleRow(title: heading, subtitle: selecting ? " " : subtitle, unread: store.unread)
                    .listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 6, trailing: 16))
            }
            if selection == nil, store.accounts.count > 1, accountChips {
                AccountChips().listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
            }
            if !store.waiting.isEmpty {
                ScreenerRow().listRowSeparatorTint(Ink.hairline)
            }
            if !store.feed.isEmpty {
                FeedRow().listRowSeparatorTint(Ink.hairline)
            }
            if !store.snoozedMail.isEmpty {
                SnoozedRow().listRowSeparatorTint(Ink.hairline)
            }
            if !store.scheduled.isEmpty {
                ScheduledRow().listRowSeparatorTint(Ink.hairline)
            }
            ForEach(Array(store.errors.keys.sorted()), id: \.self) { id in
                AccountErrorCard(id: id).listRowSeparator(.hidden)
            }
            ForEach(visible) { m in
                let row = MailRow(message: m, mark: store.accounts.count > 1 && store.selectedAccount == nil ? store.account(m.accountID)?.provider.mark : nil,
                                  markColor: store.accountColor(m.accountID),
                                  code: store.code(for: m), preview: store.preview(m), copy: { store.copyCode($0, from: m) },
                                  star: selecting ? nil : { store.toggleFlagged(m) }, checked: selecting ? picked.contains(m.id) : nil,
                                  // The picture, as in Gmail: a tap starts choosing, with this mail picked.
                                  pick: selecting ? nil : { withAnimation(Motion.or(Motion.quick)) { store.selecting = true; picked = [m.id] } })
                Group {
                    if selecting, selection != nil {
                        // iPad, choosing: a tap ticks it; the picture turns into the tick, nothing moves aside.
                        Button {
                            if picked.contains(m.id) { picked.remove(m.id) } else { picked.insert(m.id) }
                        } label: { row.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked.contains(m.id) ? .isSelected : [])
                    } else if let selection {
                        // The chosen mail on a light grey with its text as it is, as on the Mac
                        // (the list's own selection turns the text white on the tint).
                        Button { selection.wrappedValue = m.id } label: { row.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selection.wrappedValue == m.id ? .isSelected : [])
                            .listRowBackground(selection.wrappedValue == m.id
                                ? RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.chip).padding(.horizontal, 6) : nil)
                    } else {
                        // iPhone: the same row in and out of choosing. Swapping it for a button rebuilt every row,
                        // and a scrolled list jumped back to the top on Select. Choosing lays a tap area over it.
                        NavigationLink(value: m.id) { row }.navigationLinkIndicatorVisibility(.hidden)
                            .accessibilityHidden(selecting)
                            .overlay {
                                if selecting {
                                    Button {
                                        if picked.contains(m.id) { picked.remove(m.id) } else { picked.insert(m.id) }
                                    } label: { Color.clear.contentShape(Rectangle()) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(m.from.display), \(m.subject)")
                                    .accessibilityAddTraits(picked.contains(m.id) ? .isSelected : [])
                                }
                            }
                    }
                }
                .listRowSeparatorTint(Ink.hairline)
                // Hold a mail: a preview of it and what to do, as in Mail. Not while choosing.
                .contextMenu {
                    if !selecting { menu(m) }
                } preview: {
                    // Only the mail and the store: its text and HTML are read when the preview shows,
                    // not for every row each time the list redraws (that made opening a mail slow).
                    MailPeek(message: m, store: store)
                }
                // i12 · Settings › Swipe actions: a long swipe does the first at once, a short one shows both.
                .swipeActions(edge: .trailing, allowsFullSwipe: left != .none) {
                    if !selecting {
                        swipe(left, m)
                        if left2 != left { swipe(left2, m) }
                    }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: right != .none) {
                    if !selecting {
                        swipe(right, m)
                        if right2 != right { swipe(right2, m) }
                    }
                }
            }
            if all.count > shown {
                Color.clear.frame(height: 1).listRowSeparator(.hidden).accessibilityHidden(true).onAppear { shown += 200 }
            }
            if all.isEmpty {
                // As on Codes: the system's empty state, a picture and a word.
                Group {
                    if store.refreshing { ProgressView("Checking for mail…".ui).frame(maxWidth: .infinity).padding(.top, 40) }
                    else if !store.query.isEmpty { ContentUnavailableView.search(text: store.query) }
                    else { ContentUnavailableView(store.unreadOnly ? "No unread mail.".ui : "No mail.".ui, systemImage: "tray") }
                }
                .foregroundStyle(Ink.muted).listRowSeparator(.hidden)
            }
          }
          // The theme's ground under every row (a chosen one, on the iPad, keeps its own).
          .listRowBackground(Ink.ground)
        }
        .listStyle(.plain)
        // Another account's inbox slides in from the side it lies on, the old one out the other way (iPhone;
        // on the iPad the sidebar picks). With Reduce Motion it cross-fades.
        // One list for all accounts: a mail that is in both inboxes stays where it is, only the others leave or come.
        // Room after the last mail, as after a mail's end: it scrolls up clear of the bar.
        .contentMargins(.bottom, 120, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(Ink.ground)
        // Scrolling puts the search's keyboard away (a tap anywhere does too: KeyboardDismisser).
        .scrollDismissesKeyboard(.immediately)
        .sensoryFeedback(.selection, trigger: selecting) { _, now in now }
        // Kept for VoiceOver, the back button and UI tests; on iPhone it shows only as the small title (phoneToolbar).
        .navigationTitle(heading)
        .navigationSubtitle(selection == nil ? "" : subtitle)
        .navigationBarTitleDisplayMode(selection == nil ? .inline : .automatic)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 44 } action: { _, now in titleScrolled = now }
        .navigationDestination(for: String.self) { id in
            if let m = store.messages.first(where: { $0.id == id }) { MessagePager(current: m) }
        }
        .refreshable { await store.refresh(); store.buzz(.impact(weight: .light)) }
        // A mail leaving (swipe, menu, Undo back) springs the rows together; a fade with Reduce Motion.
        .animation(reduceMotion ? Motion.fade : Motion.nav, value: visible.map(\.id))
        .onChange(of: store.selectedAccount) { shown = 200 }
        // UIKit's pinch: SwiftUI's own never reaches the list's rows.
        // A modest pinch is enough: 0.9× in, 1.12× out as UIKit counts it (from where it recognised the pinch,
        // so about a finger's 0.85× and 1.2×); a quick small one counts by where it was heading.
        .gesture(ListPinch { scale in
            densityStep(scale < pinchBase * 0.9 ? 1 : scale > pinchBase * 1.12 ? -1 : 0, at: scale)
        } ended: { scale, velocity in
            // Nothing changed yet: where the fingers were heading (0.15 s on) decides.
            if pinchBase == 1 {
                let ahead = scale + velocity * 0.15
                densityStep(ahead < 0.9 ? 1 : ahead > 1.12 ? -1 : 0, at: scale)
            }
            pinchBase = 1
        })
        .sensoryFeedback(.selection, trigger: density)
        // Not at every return from a mail: a refresh rebuilds the list once per account, and right after a
        // delete that showed as a stutter (a profile on a real iPhone). The app refreshes on coming forward too.
        .task { if store.lastRefresh.map({ Date().timeIntervalSince($0) > 60 }) ?? true { await store.refresh() } }
        // `-select`: choosing, the first two mails picked, for screenshots.
        .onAppear {
            if selection == nil, ProcessInfo.processInfo.arguments.contains("-select") {
                store.selecting = true; picked = Set(store.visible.prefix(2).map(\.id))
            }
        }
        .toolbar {
            if selection == nil { phoneToolbar } else { padToolbar }
        }
        // Choosing ends when Mail goes away (the menu, Calendar).
        .onDisappear { if selection == nil { store.selecting = false; picked = [] } }
        .sheet(isPresented: $showingSettings) { AccountsView() }
        .snoozeChooser($snoozing)
        .sheet(isPresented: $showingFolders) { FoldersView() }
    }

    /// One density step (+1 denser), from a pinch at `scale`.
    private func densityStep(_ step: Int, at scale: CGFloat) {
        guard step != 0 else { return }
        pinchBase = scale
        let all = ListDensity.allCases
        let i = all.firstIndex(of: density)! + step
        if all.indices.contains(i) { withAnimation(reduceMotion ? Motion.fade : Motion.nav) { density = all[i] } }
    }

    /// iPhone: the menu at the top left; while choosing, Done there and the actions at the top right.
    @ToolbarContentBuilder private var phoneToolbar: some ToolbarContent {
        // The title's small form, once the large one (the list's first row) has scrolled away.
        ToolbarItem(placement: .principal) {
            Text(heading).font(.ui(size: 17, weight: .semibold)).foregroundStyle(Ink.ink).lineLimit(1)
                .opacity(titleScrolled ? 1 : 0).accessibilityHidden(!titleScrolled)
                .animation(Motion.or(Motion.quick), value: titleScrolled)
        }
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done".ui) { withAnimation(Motion.or(Motion.quick)) { store.selecting = false; picked = [] } }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { act { store.archive($0) } } label: { Label("Archive".ui, systemImage: "archivebox") }.disabled(picked.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { act { store.delete($0) } } label: { Label("Trash".ui, systemImage: "trash") }
                    .tint(.red).disabled(picked.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { act(keep: true) { if !$0.seen { store.toggleSeen($0) } } } label: { Label("Mark as Read".ui, systemImage: "envelope.open") }
                    Button { act(keep: true) { if $0.seen { store.toggleSeen($0) } } } label: { Label("Mark as Unread".ui, systemImage: "envelope.badge") }
                    Divider()
                    Button { picked = Set(store.visible.map(\.id)) } label: { Label("Select All".ui, systemImage: "checkmark.circle") }
                } label: { Label("More".ui, systemImage: "ellipsis") }
            }
        } else {
            ToolbarItem(placement: .topBarLeading) { MenuButton() }
            // As in Mail: Select at the top right starts choosing (holding a mail does too).
            ToolbarItem(placement: .topBarTrailing) {
                Button("Select".ui) { withAnimation(Motion.or(Motion.quick)) { store.selecting = true; picked = [] } }
            }
        }
    }

    /// Every chosen mail, then out of choosing (or still choosing, to mark them read and keep going).
    private func act(keep: Bool = false, _ work: (MessageSummary) -> Void) {
        for m in store.visible where picked.contains(m.id) { work(m) }
        if !keep {
            store.commitRemovalNow()
            withAnimation(Motion.or(Motion.quick)) { store.selecting = false; picked = [] }
        }
    }

    @ToolbarContentBuilder private var padToolbar: some ToolbarContent {
            ToolbarItem(placement: .topBarTrailing) {
                // Its own round button; filled green while only unread mail shows.
                if store.unreadOnly {
                    Button { withAnimation(Motion.or(Motion.nav)) { store.unreadOnly = false } } label: {
                        Label("Unread Only".ui, systemImage: "line.3.horizontal.decrease")
                    }
                    .buttonStyle(.glassProminent).tint(Ink.accent)
                    .accessibilityValue("On".ui)
                } else {
                    Button { withAnimation(Motion.or(Motion.nav)) { store.unreadOnly = true } } label: {
                        Label("Unread Only".ui, systemImage: "line.3.horizontal.decrease")
                    }
                    .accessibilityValue("Off".ui)
                }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingSettings = true } label: { Label("Settings".ui, systemImage: "gearshape") }
            }
            // The tab bar owns the bottom now; writing sits next to Settings.
            ToolbarItem(placement: .topBarLeading) {
                Button { showingFolders = true } label: { Label("Folders".ui, systemImage: "folder") }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button { store.newMail() } label: { Label("New Message".ui, systemImage: "square.and.pencil") }
            }
    }

    /// The held mail's menu: the everyday actions, Select to choose more, Trash last and red.
    @ViewBuilder private func menu(_ m: MessageSummary) -> some View {
        Button { store.reply(m, all: false) } label: { Label("Reply".ui, systemImage: "arrowshape.turn.up.left") }
        Button { store.archive(m) } label: { Label("Archive".ui, systemImage: "archivebox") }
        Button { store.toggleFlagged(m) } label: {
            Label(m.flagged ? "Remove star".ui : "Star".ui, systemImage: m.flagged ? "star.slash" : "star")
        }
        Button { store.toggleSeen(m) } label: {
            Label(m.seen ? "Mark as Unread".ui : "Mark as Read".ui, systemImage: m.seen ? "envelope.badge" : "envelope.open")
        }
        RemindMenu(message: m)
        if selection == nil {
            Button { withAnimation(Motion.or(Motion.quick)) { store.selecting = true; picked = [m.id] } } label: {
                Label("Select".ui, systemImage: "checkmark.circle")
            }
        }
        Divider()
        Button(role: .destructive) { store.delete(m) } label: { Label("Trash".ui, systemImage: "trash") }
    }

    /// One swipe button. Delete is red, always.
    @ViewBuilder private func swipe(_ action: SwipeAction, _ m: MessageSummary) -> some View {
        switch action {
        case .archive:
            Button { store.archive(m) } label: { Label("Archive".ui, systemImage: "archivebox") }.tint(Ink.swipeGreen)
        case .delete:
            Button(role: .destructive) { store.delete(m) } label: { Label("Trash".ui, systemImage: "trash") }.tint(.red)
        case .read:
            Button { store.toggleSeen(m) } label: {
                Label(m.seen ? "Unread".ui : "Read".ui, systemImage: m.seen ? "envelope.badge" : "envelope.open")
            }
            .tint(Ink.swipe)
        case .snooze:
            Button { snoozing = m } label: { Label("Snooze".ui, systemImage: "moon.zzz") }
                .tint(Ink.swipe)
        case .none:
            EmptyView()
        }
    }

    private var heading: String { selecting ? String(format: "%lld selected".ui, picked.count) : title }

    private var title: String {
        store.selectedAccount.flatMap { store.account($0)?.provider.name } ?? "Inbox".ui
    }

    /// "12 unread · updated just now"
    private var subtitle: String {
        let updated = store.refreshing ? "checking…".ui
            : store.lastRefresh.map { Date().timeIntervalSince($0) < 60 ? "updated just now".ui
                : String(format: "updated %@".ui, $0.formatted(date: .omitted, time: .shortened)) } ?? ""
        return [String(format: "%lld unread".ui, store.unread), updated].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The inbox's large title and "4 unread · updated just now", as the list's first row: it scrolls away as a large
/// title does (the small one then shows in the bar), reads as a header, grows with the text size, and counts.
struct TitleRow: View {
    let title: String
    let subtitle: String
    let unread: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.ui(size: 34, weight: .bold)).foregroundStyle(Ink.ink).lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.ui(size: 13)).foregroundStyle(Ink.muted).lineLimit(1)
                .contentTransition(.numericText(value: Double(unread)))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The count and "N selected" change in place; another account slides in with the whole list.
        .animation(Motion.or(Motion.quick), value: title)
        .animation(Motion.or(Motion.quick), value: subtitle)
    }
}

/// "All", then each account's mark: the chosen one filled black.
struct AccountChips: View {
    @Environment(PhoneStore.self) private var store
    /// Pictures you chose for accounts (hold a chip), read once and after a change.
    @State private var icons: [String: UIImage] = [:]
    @State private var choosingFor: String?
    @State private var picking = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All".ui, id: nil, name: "All inboxes".ui)
                // The provider's name ("iCloud", "Gmail") by the account's colour; the address when two share a provider.
                // Read out as "iCloud account", not as the address spelled letter by letter.
                ForEach(store.accounts) { a in
                    chip(Self.name(a, in: store.accounts), id: a.id, name: String(format: "%@ account".ui, Self.name(a, in: store.accounts)),
                         color: store.accountColor(a.id))
                        .contextMenu {
                            Button("Choose Icon…".ui, systemImage: "photo") {
                                // Once the menu has gone: a picker asked for while it closes never came up.
                                choosingFor = a.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { picking = true }
                            }
                            if icons[a.id] != nil {
                                Button("Remove Icon".ui, systemImage: "trash", role: .destructive) { try? AccountIcons.set(nil, for: a.id); load() }
                            }
                        }
                }
            }
        }
        .onAppear(perform: load)
        .photosPicker(isPresented: $picking, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item, let id = choosingFor else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let picture = UIImage(data: data) {
                    try? AccountIcons.set(Self.small(picture), for: id)
                    load()
                }
                photo = nil
            }
        }
    }

    /// "iCloud", "Gmail"; the address when two accounts share a provider (the bar's swipe names it the same).
    static func name(_ a: Account, in accounts: [Account]) -> String {
        accounts.filter { $0.provider.name == a.provider.name }.count > 1 ? a.email : a.provider.name
    }

    private func load() {
        icons = Dictionary(uniqueKeysWithValues: store.accounts.compactMap { a in
            AccountIcons.data(a.id).flatMap(UIImage.init(data:)).map { (a.id, $0) }
        })
    }

    /// The picture's middle square at 64 points, as PNG: all the chip ever shows.
    static func small(_ picture: UIImage, side: CGFloat = 64) -> Data? {
        let crop = min(picture.size.width, picture.size.height)
        guard crop > 0 else { return nil }
        let scale = side / crop
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).pngData { _ in
            picture.draw(in: CGRect(x: (side - picture.size.width * scale) / 2, y: (side - picture.size.height * scale) / 2,
                                    width: picture.size.width * scale, height: picture.size.height * scale))
        }
    }

    private func chip(_ text: String, id: String?, name: String, color: Color? = nil) -> some View {
        let on = store.selectedAccount == id
        return Button { store.show(account: id) } label: {
            HStack(spacing: 6) {
                if let id, let picture = icons[id] {
                    Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill).frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(text).font(.ui(size: 13, weight: .semibold)).lineLimit(1)
            }
                .foregroundStyle(on ? Ink.onInk : Ink.muted)
                .padding(.horizontal, 14).frame(minWidth: 44, minHeight: 34)
                .background(on ? Ink.ink : Ink.chip, in: Capsule())
                // 44 points to tap, the 34-pt capsule as it looks.
                .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct MailRow: View {
    let message: MessageSummary
    let mark: String?
    var markColor: Color? = nil
    let code: String?
    /// The start of its text, once fetched (MailPreview).
    var preview: String? = nil
    var copy: (String) -> Void = { _ in }
    /// The star, as in Gmail: IMAP's \Flagged. None while choosing.
    var star: (() -> Void)? = nil
    /// Choosing: ticked or not, shown in the picture's place.
    var checked: Bool? = nil
    /// A tap on the picture (not while choosing, when the whole row ticks).
    var pick: (() -> Void)? = nil
    static let gold = Color(light: 0xF4B400, dark: 0xFDD663)
    @State private var copied = false
    /// Settings › Mail list: lines per mail, 4 (sender, subject, two of text), 3 or 2.
    @AppStorage("listLines") private var listLines = 4
    @AppStorage("listDensity") private var density = ListDensity.comfortable

    var body: some View {
        // Compact: sender and subject; one line: both on one. Comfortable keeps Settings' lines per mail.
        let lines = density == .comfortable ? listLines : 2
        let oneLine = density == .oneLine
        let subject = message.subject.isEmpty ? "(no subject)".ui : message.subject
        HStack(alignment: oneLine ? .center : .top, spacing: 10) {
            // Unread: a dot and bold, never colour alone.
            Circle().fill(message.seen ? Color.clear : Ink.ink).frame(width: 8, height: 8)
                .padding(.top, oneLine ? 0 : density == .compact ? 12 : 16)
            // Choosing: the account letter on the picture becomes the tick box; nothing else changes.
            let size: CGFloat = density == .comfortable ? 40 : oneLine ? 26 : 32
            if let pick {
                Button(action: pick) {
                    Avatar(initials: message.from.initials, email: message.from.email, mark: mark, markColor: markColor, ticked: checked, size: size)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(format: "Select mail from %@".ui, message.from.display))
            } else {
                Avatar(initials: message.from.initials, email: message.from.email, mark: mark, markColor: markColor, ticked: checked, size: size)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    if oneLine {
                        Text("\(Text(message.from.display).font(.ui(size: 15, weight: message.seen ? .regular : .semibold)))  \(Text(subject).font(.ui(size: 14)).foregroundStyle(Ink.muted))")
                            .lineLimit(1)
                    } else {
                        Text(message.from.display).font(.ui(size: 16, weight: message.seen ? .regular : .semibold)).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    // One line has no room for the star button: starred shows, the hold menu stars.
                    if oneLine, message.flagged {
                        Image(systemName: "star.fill").font(.ui(size: 12)).foregroundStyle(Self.gold).accessibilityHidden(true)
                    }
                    Text(Self.time(message.date)).font(.ui(size: 13).monospacedDigit()).foregroundStyle(Ink.muted)
                }
                if !oneLine {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(subject)
                            .font(.ui(size: 14, weight: message.seen ? .regular : .semibold))
                            .foregroundStyle(message.seen ? Ink.body : Ink.ink)
                            .lineLimit(preview == nil || lines == 2 ? (lines == 2 ? 1 : 2) : 1)
                        if let preview, lines > 2 {
                            Text(preview).font(.ui(size: 14)).foregroundStyle(Ink.muted).lineLimit(lines - 2)
                        }
                    }
                    Spacer(minLength: 4)
                    if let star {
                        Button(action: star) {
                            Image(systemName: message.flagged ? "star.fill" : "star").font(.ui(size: 16))
                                .foregroundStyle(message.flagged ? Self.gold : Ink.muted.opacity(0.7))
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 28, height: 28)
                                // 44 points to tap: a near miss mustn't open the mail.
                                .padding(8).contentShape(Rectangle()).padding(-8)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel(message.flagged ? "Remove star".ui : "Star".ui)
                        // Compact: the star may reach into the row's air rather than make the row taller.
                        .padding(.vertical, density == .compact ? -6 : 0)
                    } else if message.flagged {
                        Image(systemName: "star.fill").font(.ui(size: 14)).foregroundStyle(Self.gold).accessibilityHidden(true)
                    }
                }
                }
                if let code {
                    HStack(spacing: 8) {
                        Text(Self.spaced(code)).font(.ui(size: 15, weight: .semibold, design: .monospaced)).tracking(0.9)
                            .foregroundStyle(Ink.accent)
                        Button {
                            copy(code)
                            withAnimation(Motion.quick) { copied = true }
                        } label: {
                            Text(copied ? "Copied".ui : "Copy".ui).font(.ui(size: 12.5, weight: .semibold))
                                .contentTransition(.interpolate)
                                .foregroundStyle(Ink.onInk).padding(.horizontal, 12).frame(height: 26)
                                .background(Ink.ink, in: Capsule())
                                // 44 points to tap, the pill as it looks: a near miss mustn't open the mail.
                                .padding(.vertical, 9).contentShape(Rectangle()).padding(.vertical, -9)
                        }
                        .buttonStyle(PressStyle())
                        .sensoryFeedback(.success, trigger: copied) { _, now in now }
                        // Back to "Copy" after a moment, as in the mail and on Codes.
                        .task(id: copied) {
                            guard copied else { return }
                            try? await Task.sleep(for: .seconds(2))
                            if !Task.isCancelled { withAnimation(Motion.quick) { copied = false } }
                        }
                    }
                    .padding(.leading, 12).padding(.trailing, 3).frame(height: 32)
                    .background(Ink.chip, in: Capsule())
                    .padding(.top, 4)
                }
            }
            // Every row's separator starts under the text, wherever iOS would guess otherwise.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .padding(.vertical, oneLine ? 2 : density == .compact ? 4 : 6)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: message.flagged ? "Remove star".ui : "Star".ui) { star?() }
        .accessibilityValue([message.seen ? "" : "unread".ui, message.flagged ? "starred".ui : "", code.map { String(format: "code %@".ui, $0) } ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    static func time(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(date) { return "Yesterday".ui }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// "482913" → "482 913", easier to read and type.
    static func spaced(_ code: String) -> String {
        guard code.count == 6, code.allSatisfy(\.isNumber) else { return code }
        return String(code.prefix(3)) + " " + String(code.suffix(3))
    }
}

/// How much of each mail the list shows (pinch on the list, or Settings › Mail list).
enum ListDensity: String, CaseIterable, Identifiable {
    case comfortable, compact, oneLine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .comfortable: "Comfortable".ui
        case .compact: "Compact".ui
        case .oneLine: "One line".ui
        }
    }
}

/// A two-finger pinch on the mail list, beside its scrolling and swipes.
struct ListPinch: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void
    /// The scale and its velocity (scale per second) as the fingers lift.
    var ended: (CGFloat, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.delegate = context.coordinator
        return pinch
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func handleUIGestureRecognizerAction(_ pinch: UIPinchGestureRecognizer, context: Context) {
        switch pinch.state {
        case .changed: changed(pinch.scale)
        case .ended: ended(pinch.scale, pinch.velocity)
        case .cancelled, .failed: ended(1, 0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// What a swipe on a mail does (Settings › Swipe actions).
enum SwipeAction: String, CaseIterable, Identifiable {
    case archive, delete, read, snooze, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .archive: "Archive".ui
        case .delete: "Trash".ui
        case .read: "Read / Unread".ui
        case .snooze: "Snooze".ui
        case .none: "Nothing".ui
        }
    }
}

/// "Archived · Undo": the few seconds before an archived or deleted mail leaves the server's inbox.
struct RemovalToast: View {
    @Environment(PhoneStore.self) private var store

    var body: some View {
        if let r = store.removal {
            HStack(spacing: 12) {
                Text(r.what).font(.ui(size: 15, weight: .medium)).lineLimit(1)
                Spacer(minLength: 8)
                Button("Undo".ui) { withAnimation(Motion.or(Motion.nav)) { store.undoRemoval() } }
                    .font(.ui(size: 15, weight: .semibold))
            }
            .padding(.horizontal, 18).frame(height: 50)
            .glassEffect(.regular, in: Capsule())
            .padding(.horizontal, 16).padding(.bottom, 70)
            .transition(Motion.reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .id(r.id)
            .accessibilityElement(children: .combine)
        }
    }
}

/// A held mail, read without opening it: who, what, when, and the mail as designed (HTML, web
/// images only if allowed) or its text, as far as it's here. The store is handed in: the preview
/// is drawn outside the app's environment.
struct MailPeek: View {
    let message: MessageSummary
    let store: PhoneStore

    var body: some View {
        let html = store.cachedHTML(message)
        let text = html == nil ? (store.cachedText(message).map { MailPreview.clean($0) } ?? store.preview(message) ?? "") : ""
        let allowRemote = UserDefaults.standard.bool(forKey: "loadRemoteImages")
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Avatar(initials: message.from.initials, email: message.from.email)
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.from.display).font(.ui(size: 15, weight: .semibold)).lineLimit(1)
                    Text(MailRow.time(message.date)).font(.ui(size: 13)).foregroundStyle(Ink.muted)
                }
            }
            Text(message.subject.isEmpty ? "(no subject)".ui : message.subject)
                .font(.ui(size: 18, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            if let html {
                MailWeb(html: html, allowRemote: allowRemote, height: .constant(0))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Text(text)
                    .font(.ui(size: 15)).foregroundStyle(Ink.body).lineLimit(14)
                Spacer(minLength: 0)
            }
        }
        .padding(20)
        .frame(width: 360, height: html == nil ? 440 : 560, alignment: .topLeading)
        .background(Ink.ground)
    }
}

/// Everything from one address, newest first, as Gmail's contact card shows it: who they are,
/// write to them, their address, and their mail that Inbox has on this iPhone (every account and folder).
struct SenderMailView: View {
    @Environment(PhoneStore.self) private var store
    let sender: Address
    @State private var copied = false
    @State private var addingContact = false

    var body: some View {
        let address = sender.email.lowercased()
        let mail = store.messages.filter { $0.from.email.lowercased() == address }.sorted { $0.date > $1.date }
        ScrollView {
            VStack(spacing: 18) {
                Avatar(initials: sender.initials, email: sender.email, size: 96)
                Text(sender.display).font(.ui(size: 26, weight: .semibold)).multilineTextAlignment(.center)
                HStack(spacing: 18) {
                    round("envelope", "New Message".ui) { store.newMail(to: sender, from: mail.first?.accountID) }
                    round(copied ? "checkmark" : "doc.on.doc", "Copy Address".ui) {
                        UIPasteboard.general.string = sender.email
                        withAnimation { copied = true }
                    }
                }
                card {
                    HStack(spacing: 14) {
                        Image(systemName: "envelope").foregroundStyle(Ink.muted).frame(width: 24)
                        Text(sender.email).font(.ui(size: 16)).foregroundStyle(Ink.ink).textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                }
                if !mail.isEmpty {
                    card {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(mail.count == 1 ? "1 mail".ui : String(format: "%lld mails".ui, mail.count))
                                .font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                                .padding(.horizontal, 16).padding(.vertical, 12)
                            ForEach(mail) { m in
                                Divider().overlay(Ink.hairline)
                                NavigationLink { MessageView(message: m) } label: { row(m) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
        }
        .background(Ink.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { addingContact = true } label: { Label("Add to Contacts".ui, systemImage: "person.badge.plus") }
            }
        }
        .sheet(isPresented: $addingContact) { NewContact(person: sender) }
    }

    private func round(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.ui(size: 20, weight: .medium)).foregroundStyle(Ink.ink)
                .frame(width: 64, height: 64).background(Ink.chip, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content().frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// One of their mails: which account, the subject, when.
    private func row(_ m: MessageSummary) -> some View {
        HStack(spacing: 14) {
            Text(store.account(m.accountID)?.provider.mark ?? "")
                .font(.ui(size: 13, weight: .bold)).foregroundStyle(Ink.muted)
                .frame(width: 32, height: 32).background(Ink.chip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(m.subject.isEmpty ? "(no subject)".ui : m.subject).font(.ui(size: 16, weight: m.seen ? .regular : .semibold))
                    .foregroundStyle(Ink.ink).lineLimit(1)
                Text(MailRow.time(m.date)).font(.ui(size: 14)).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// Contacts' own New Contact sheet, the address filled in.
struct NewContact: UIViewControllerRepresentable {
    let person: Address
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UINavigationController {
        let contact = CNMutableContact()
        let words = person.name.split(separator: " ")
        if let first = words.first { contact.givenName = String(first) }
        if words.count > 1 { contact.familyName = words.dropFirst().joined(separator: " ") }
        contact.emailAddresses = [CNLabeledValue(label: CNLabelWork, value: person.email as NSString)]
        let vc = CNContactViewController(forNewContact: contact)
        vc.delegate = context.coordinator
        return UINavigationController(rootViewController: vc)
    }
    func updateUIViewController(_ vc: UINavigationController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }

    final class Coordinator: NSObject, CNContactViewControllerDelegate {
        let done: () -> Void
        init(_ done: @escaping () -> Void) { self.done = done }
        func contactViewController(_ vc: CNContactViewController, didCompleteWith contact: CNContact?) { done() }
    }
}

/// Remind Me: the same quick times as Send Later, into Reminders.
struct RemindMenu: View {
    @Environment(PhoneStore.self) private var store
    @Environment(PhoneCalendar.self) private var calendar
    let message: MessageSummary

    var body: some View {
        Menu {
            ForEach(SendLater.choices(), id: \.title) { c in
                Button(c.title.ui) {
                    Task {
                        let failed = await calendar.remind(message, at: c.date)
                        store.notice = failed ?? String(format: "Reminder set for %@.".ui,
                                                        c.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                    }
                }
            }
        } label: { Label("Remind Me".ui, systemImage: "checklist") }
    }
}

/// The store's notice, for a moment at the top.
struct NoticeBanner: View {
    @Environment(PhoneStore.self) private var store

    var body: some View {
        VStack {
            if let text = store.notice {
                Text(text)
                    .font(.ui(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular, in: Capsule())
                    .transition(Motion.reduced ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation(Motion.or(Motion.nav)) { store.notice = nil }
                    }
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Spacer()
        }
        .padding(.top, 6)
        .animation(Motion.or(Motion.nav), value: store.notice)
        // VoiceOver says it too: it's gone before focus could ever reach it.
        .onChange(of: store.notice) { _, text in if let text { AccessibilityNotification.Announcement(text).post() } }
        .allowsHitTesting(false)
    }
}
