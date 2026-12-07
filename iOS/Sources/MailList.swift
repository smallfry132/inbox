import SwiftUI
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
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @State private var showingFolders = false
    /// `-settings` opens it at launch, for screenshots.
    @State private var showingSettings = ProcessInfo.processInfo.arguments.contains("-settings")

    var body: some View {
        @Bindable var store = store
        // A selection only while choosing: with one, a tap picks the row instead of opening it.
        List(selection: selecting ? $picked : nil) {
            // On iPad the sidebar picks the account.
            if selection == nil, store.accounts.count > 1 {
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
                Label("\(id): \(store.errors[id] ?? "")", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.red)
            }
            ForEach(store.visible) { m in
                let row = MailRow(message: m, mark: store.accounts.count > 1 && store.selectedAccount == nil ? store.account(m.accountID)?.provider.mark : nil,
                                  code: store.code(for: m)) { store.copy($0) }
                Group {
                    if let selection {
                        // The chosen mail on a light grey with its text as it is, as on the Mac
                        // (the list's own selection turns the text white on the tint).
                        Button { selection.wrappedValue = m.id } label: { row.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selection.wrappedValue == m.id ? .isSelected : [])
                            .listRowBackground(selection.wrappedValue == m.id
                                ? RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.chip).padding(.horizontal, 6) : nil)
                    } else {
                        NavigationLink(value: m.id) { row }.navigationLinkIndicatorVisibility(.hidden)
                    }
                }
                .listRowSeparatorTint(Ink.hairline)
                // Hold a mail to start choosing (iPhone). A UIKit long press: a SwiftUI one on the
                // row swallows the tap that opens the mail.
                .gesture(HoldGesture {
                    guard selection == nil, !selecting else { return }
                    withAnimation(.snappy) { selecting = true; picked = [m.id] }
                })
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
            if store.visible.isEmpty {
                Text(store.refreshing ? "Checking for mail…".ui : store.query.isEmpty ? "No mail.".ui : "Nothing found.".ui)
                    .foregroundStyle(Ink.muted).frame(maxWidth: .infinity).padding(.top, 40).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        // Scrolling puts the search's keyboard away (a tap anywhere does too: KeyboardDismisser).
        .scrollDismissesKeyboard(.immediately)
        .environment(\.editMode, .constant(selecting ? .active : .inactive))
        .sensoryFeedback(.selection, trigger: selecting) { _, now in now }
        .navigationTitle(selecting ? String(format: "%lld selected".ui, picked.count) : title)
        .navigationSubtitle(selecting ? "" : subtitle)
        .navigationDestination(for: String.self) { id in
            if let m = store.messages.first(where: { $0.id == id }) { MessageView(message: m) }
        }
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
        // `-select`: choosing, the first two mails picked, for screenshots.
        .onAppear {
            if selection == nil, ProcessInfo.processInfo.arguments.contains("-select") {
                selecting = true; picked = Set(store.visible.prefix(2).map(\.id))
            }
        }
        .toolbar {
            if selection == nil { phoneToolbar } else { padToolbar }
        }
        // iPhone: Inbox and Calendar, search, a new draft; out of the way while choosing.
        .safeAreaInset(edge: .bottom) {
            if selection == nil, !selecting {
                BottomBar { SearchField() } trailing: { BarButton(title: "New Message".ui, icon: "square.and.pencil") { store.newMail() } }
            }
        }
        .sheet(isPresented: $showingSettings) { AccountsView() }
        .snoozeChooser($snoozing)
        .sheet(isPresented: $showingFolders) { FoldersView() }
    }

    /// iPhone: the menu at the top left; while choosing, Done there and the actions at the top right.
    @ToolbarContentBuilder private var phoneToolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done".ui) { withAnimation(.snappy) { selecting = false; picked = [] } }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { act { store.archive($0) } } label: { Label("Archive".ui, systemImage: "archivebox") }.disabled(picked.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { act { store.delete($0) } } label: { Label("Delete".ui, systemImage: "trash") }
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
        }
    }

    /// Every chosen mail, then out of choosing (or still choosing, to mark them read and keep going).
    private func act(keep: Bool = false, _ work: (MessageSummary) -> Void) {
        for m in store.visible where picked.contains(m.id) { work(m) }
        if !keep {
            store.commitRemovalNow()
            withAnimation(.snappy) { selecting = false; picked = [] }
        }
    }

    @ToolbarContentBuilder private var padToolbar: some ToolbarContent {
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

    /// One swipe button. Delete is red, always.
    @ViewBuilder private func swipe(_ action: SwipeAction, _ m: MessageSummary) -> some View {
        switch action {
        case .archive:
            Button { store.archive(m) } label: { Label("Archive".ui, systemImage: "archivebox") }.tint(Ink.ink)
        case .delete:
            Button(role: .destructive) { store.delete(m) } label: { Label("Trash".ui, systemImage: "trash") }.tint(.red)
        case .read:
            Button { store.toggleSeen(m) } label: {
                Label(m.seen ? "Unread".ui : "Read".ui, systemImage: m.seen ? "envelope.badge" : "envelope.open")
            }
            .tint(Color(light: 0xE4E4E4, dark: 0x3A3A3A))
        case .snooze:
            Button { snoozing = m } label: { Label("Snooze".ui, systemImage: "moon.zzz") }
                .tint(Color(light: 0xE4E4E4, dark: 0x3A3A3A))
        case .none:
            EmptyView()
        }
    }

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

/// "All", then each account's mark: the chosen one filled black.
struct AccountChips: View {
    @Environment(PhoneStore.self) private var store

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All".ui, id: nil, name: "All inboxes".ui)
                ForEach(store.accounts) { a in chip(a.provider.mark, id: a.id, name: a.email) }
            }
        }
    }

    private func chip(_ text: String, id: String?, name: String) -> some View {
        let on = store.selectedAccount == id
        return Button { store.selectedAccount = id } label: {
            Text(text).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? Ink.onInk : Ink.muted)
                .padding(.horizontal, 14).frame(minWidth: 44, minHeight: 34)
                .background(on ? Ink.ink : Ink.chip, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct MailRow: View {
    let message: MessageSummary
    let mark: String?
    let code: String?
    var copy: (String) -> Void = { _ in }
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Unread: a dot and bold, never colour alone.
            Circle().fill(message.seen ? Color.clear : Ink.ink).frame(width: 8, height: 8).padding(.top, 16)
            Avatar(initials: message.from.initials, mark: mark)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(message.from.display).font(.system(size: 16, weight: message.seen ? .regular : .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(Self.time(message.date)).font(.system(size: 13).monospacedDigit()).foregroundStyle(Ink.muted)
                }
                Text(message.subject.isEmpty ? "(no subject)".ui : message.subject)
                    .font(.system(size: 14, weight: message.seen ? .regular : .semibold))
                    .foregroundStyle(message.seen ? Ink.body : Ink.ink)
                    .lineLimit(2)
                if let code {
                    HStack(spacing: 8) {
                        Text(Self.spaced(code)).font(.system(size: 15, weight: .semibold, design: .monospaced)).tracking(0.9)
                            .foregroundStyle(Ink.safe)
                        Button {
                            copy(code)
                            copied = true
                        } label: {
                            Text(copied ? "Copied".ui : "Copy".ui).font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Ink.onInk).padding(.horizontal, 12).frame(height: 26)
                                .background(Ink.ink, in: Capsule())
                                // 44 points to tap, the pill as it looks: a near miss mustn't open the mail.
                                .padding(.vertical, 9).contentShape(Rectangle()).padding(.vertical, -9)
                        }
                        .buttonStyle(PressStyle())
                    }
                    .padding(.leading, 12).padding(.trailing, 3).frame(height: 32)
                    .background(Ink.chip, in: Capsule())
                    .padding(.top, 4)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityValue([message.seen ? "" : "unread".ui, code.map { String(format: "code %@".ui, $0) } ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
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

/// What a swipe on a mail does (Settings › Swipe actions).
enum SwipeAction: String, CaseIterable, Identifiable {
    case archive, delete, read, snooze, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .archive: "Archive".ui
        case .delete: "Delete".ui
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
                Text(r.what).font(.system(size: 15, weight: .medium)).lineLimit(1)
                Spacer(minLength: 8)
                Button("Undo".ui) { withAnimation(.snappy) { store.undoRemoval() } }
                    .font(.system(size: 15, weight: .semibold))
            }
            .padding(.horizontal, 18).frame(height: 50)
            .glassEffect(.regular, in: Capsule())
            .padding(.horizontal, 16).padding(.bottom, 70)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(r.id)
            .accessibilityElement(children: .combine)
        }
    }
}
