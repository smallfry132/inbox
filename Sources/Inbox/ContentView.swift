import SwiftUI
import InboxCore

struct ContentView: View {
    @Environment(MailStore.self) private var store
    @State private var addingAccount = false
    @State private var showingOutbox = false
    @State private var commandBar = false
    @State private var showingAttachments = false
    @State private var showingAddresses = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Widths the reader dragged to, kept between launches.
    @AppStorage("sidebarWidth") private var sidebarWidth = Double(Metrics.side)
    @AppStorage("listWidth") private var listWidth = 360.0

    private var compact: Bool { sidebarWidth < Metrics.sideMin }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(addingAccount: $addingAccount, showingOutbox: $showingOutbox, compact: compact)
                .frame(minWidth: compact ? Metrics.iconColumn : Metrics.sideMin, idealWidth: compact ? Metrics.iconColumn : sidebarWidth,
                       maxWidth: compact ? Metrics.iconColumn : sidebarWidth)
            // Narrower than the column's least, it folds to the icon strip;
            // pulled back out past it, it opens again (Search's Narrow to icons).
            ResizeGrip(width: $sidebarWidth, range: 0...Metrics.sideMax) { w in
                w < Metrics.sideMin - 40 ? Metrics.iconColumn - 1 : max(w, Metrics.sideMin)
            } toggle: {
                withAnimation(Motion.glide(reduceMotion)) { sidebarWidth = compact ? Double(Metrics.side) : Metrics.iconColumn - 1 }
            }
            // The column's width already holds the gap before the cards, as in
            // Search (the page card starts at the column's edge): the edge lies
            // over its last 8 pt instead of adding 8 more.
            .padding(.leading, -Metrics.cardGap)
            if store.accounts.isEmpty {
                Welcome(addingAccount: $addingAccount)
                    .card()
                    .padding(.top, Metrics.cardGap)
            } else if store.calendarOpen {
                CalendarPage()
                    .padding(.top, Metrics.cardGap)
                    .transition(.opacity.combined(with: .scale(scale: 0.99)))
            } else {
                // Gives way down to 260 when the window is too narrow for every width at once.
                MessageList()
                    .frame(minWidth: 300, idealWidth: listWidth, maxWidth: max(listWidth, 300))
                    .card()
                    .padding(.top, Metrics.cardGap)
                ResizeGrip(width: $listWidth, range: 300...640) { $0 } toggle: { listWidth = 360 }
                MessageView()
                    .frame(minWidth: 340, maxWidth: .infinity)
                    .card()
                    .padding(.top, Metrics.cardGap)
            }
        }
        .animation(Motion.quick(reduceMotion), value: store.calendarOpen)
        .padding([.trailing, .bottom], Metrics.cardGap)
        .background(Palette.frame)
        .ignoresSafeArea(.container, edges: .top)
        .foregroundStyle(Palette.ink)
        .background(LightsAnchor(vertical: compact, stackX: Metrics.iconColumn / 2))
        // Not on the calendar page: ⌫ there must not delete a mail out of sight.
        .background(ArrowKeys(step: { delta in if !store.calendarOpen { Task { await store.step(delta) } } },
                              delete: {
                                  guard !store.calendarOpen else { return }
                                  if store.multi { store.deletePicked() }
                                  else if let id = store.selectedMessage, let m = store.message(id) { store.requestDelete(m) }
                              }))
        // The window's sheets, menus' messages, shortcuts and dialogs: apart, so the compiler checks
        // this body in reasonable time (on slower Macs, CI's, it gave up on one long chain).
        .modifier(WindowExtras(addingAccount: $addingAccount, showingOutbox: $showingOutbox, commandBar: $commandBar,
                               showingAttachments: $showingAttachments, showingAddresses: $showingAddresses))
        .task {
            await store.refresh()
            store.goLive()
            // macOS asks only once; switched off since, nothing would ever ring. Say so, at each launch.
            if await Notifier.status() == .denied {
                store.notice = "Notifications are off for Inbox, so new mail and codes can't alert you. Settings › General turns them on.".ui
            }
        }
    }
}

/// ContentView's sheets, the menu commands it answers, its hidden shortcuts, the command bar and
/// the delete-for-good question.
struct WindowExtras: ViewModifier {
    @Environment(MailStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var addingAccount: Bool
    @Binding var showingOutbox: Bool
    @Binding var commandBar: Bool
    @Binding var showingAttachments: Bool
    @Binding var showingAddresses: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $addingAccount) { AddAccountView() }
            .sheet(isPresented: $showingOutbox) { OutboxSheet() }
            .sheet(isPresented: $showingAttachments) { AttachmentsSheet() }
            .onReceive(NotificationCenter.default.publisher(for: .showAttachments)) { _ in showingAttachments = true }
            .onReceive(NotificationCenter.default.publisher(for: .addAccount)) { _ in addingAccount = true }
            .onReceive(NotificationCenter.default.publisher(for: .printMail)) { _ in
                if let id = store.selectedMessage, let m = store.message(id) { store.print(m) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .savePDF)) { _ in
                if let id = store.selectedMessage, let m = store.message(id) { store.savePDF(m) }
            }
            .sheet(isPresented: $showingAddresses) { AddressesSheet() }
            .sheet(item: Binding(get: { store.openedInvite }, set: { store.openedInvite = $0 })) { opened in
                let i = opened.invite
                AddEventView(found: FoundDate(text: i.title, start: i.start, allDay: i.allDay, zone: i.zone),
                             message: nil, title0: i.title, end: i.lastDay, location: i.place, note: i.notes, url: i.join)
            }
            .onReceive(NotificationCenter.default.publisher(for: .showAddresses)) { _ in showingAddresses = true }
            // A mail to write opens in its own window; this one stays free.
            .modifier(OpensComposeWindows())
            .sheet(item: Binding(get: { store.signing }, set: { store.signing = $0 })) { SignPDFView(request: $0) }
            .overlay(alignment: .bottom) { UndoToast() }
            .overlay(alignment: .bottom) { RemovalToast() }
            .overlay(alignment: .bottom) { NoticeToast() }
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    if commandBar {
                        Color.black.opacity(0.12).ignoresSafeArea().onTapGesture { commandBar = false }
                            .transition(.opacity)
                        CommandBar(shown: $commandBar).padding(.top, 90)
                            .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.9), value: commandBar)
            }
            .background {
                Button("Command bar") { commandBar.toggle() }.keyboardShortcut("k", modifiers: .command).hidden()
                PDFOpener()
                DraftsPresenter()
                Button("Preview Attachments") { store.previewAttachments() }.keyboardShortcut("y", modifiers: .command).hidden()
                // ⌘1 All accounts, ⌘2…⌘9 the account squares in order.
                ForEach(1...9, id: \.self) { n in
                    Button("Account \(n)") {
                        // In the calendar, as in Apple's: ⌘1 Next, ⌘2 Week, ⌘3 Month; inboxes only in mail.
                        if store.calendarOpen {
                            if n <= 3 { UserDefaults.standard.set(["Next", "Week", "Month"][n - 1], forKey: "calendarMode") }
                            return
                        }
                        if n == 1 { store.selectedAccount = nil }
                        else if n - 2 < store.pinnedAccounts.count { store.selectedAccount = store.pinnedAccounts[n - 2].id }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command).hidden()
                }
            }
            .confirmationDialog("Delete this message for good?",
                                isPresented: Binding(get: { store.confirmDelete != nil }, set: { if !$0 { store.confirmDelete = nil } })) {
                Button("Delete", role: .destructive) {
                    if let m = store.confirmDelete { store.delete(m) }
                    store.confirmDelete = nil
                }
            } message: {
                Text("It's in Trash already, or this account has none. It can't be brought back.")
            }
    }
}

/// ↑ and ↓ go to the previous and next mail from anywhere in the window,
/// the open mail included, and Delete deletes it; never while typing in a
/// field, where those keys are the text's.
struct ArrowKeys: NSViewRepresentable {
    let step: (Int) -> Void
    var delete: () -> Void = {}

    final class Catcher: NSView {
        var step: ((Int) -> Void)?
        var delete: (() -> Void)?
        private var monitor: Any?

        private var keyObserver: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver); self.keyObserver = nil }
            guard let window else { return }
            // macOS puts the cursor in the first text field (search) when the
            // window first becomes key, and then the arrows belong to it. Take
            // it back out once; clicking the field or ⌥⌘F still goes there.
            Self.unfocusText(in: window)
            keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    Self.unfocusText(in: window)
                    if let o = self?.keyObserver { NotificationCenter.default.removeObserver(o); self?.keyObserver = nil }
                }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      !(window.firstResponder is NSText),
                      window.attachedSheet == nil else { return event }
                switch event.keyCode {
                case 125: self.step?(1); return nil   // ↓
                case 126: self.step?(-1); return nil  // ↑
                case 51, 117: self.delete?(); return nil // ⌫, ⌦
                default: return event
                }
            }
        }

        static func unfocusText(in window: NSWindow) {
            DispatchQueue.main.async {
                if window.firstResponder is NSText { window.makeFirstResponder(nil) }
            }
        }
    }

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher()
        view.step = step
        view.delete = delete
        return view
    }

    func updateNSView(_ view: Catcher, context: Context) {
        view.step = step
        view.delete = delete
    }
}

/// The edge between two columns: the gap itself takes the pointer, a short
/// pill in its middle shows it, lit while hovered or held (Search's Grip).
/// Double-click puts the column back to its usual width.
struct ResizeGrip: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    /// Where a dragged width lands (snapping, folding).
    var settle: (Double) -> Double
    var toggle: () -> Void
    @State private var start: Double?
    @State private var hovering = false

    var body: some View {
        // No pill: the pointer turning into ↔ over the gap is enough.
        Color.clear
            .frame(width: Metrics.cardGap)
            .frame(maxHeight: .infinity)
            .padding(.top, Metrics.cardGap)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? width
                    start = from
                    width = settle(min(max(from + drag.translation.width, range.lowerBound), range.upperBound))
                }
                .onEnded { _ in start = nil })
            .onTapGesture(count: 2, perform: toggle)
            .accessibilityElement()
            .accessibilityLabel("Resize column")
            .accessibilityAdjustableAction { direction in
                width = settle(min(max(width + (direction == .increment ? 20 : -20), range.lowerBound), range.upperBound))
            }
    }
}

// MARK: Column

struct Sidebar: View {
    @Environment(MailStore.self) private var store
    @Binding var addingAccount: Bool
    @Binding var showingOutbox: Bool
    /// The icon strip: everything the column has, as icons in one line down.
    var compact = false
    @AppStorage("showCalendar") private var showCalendar = true
    private var commandKey = CommandKey.shared
    @Environment(\.accessibilityReduceMotion) private var reduce
    /// Spelled out: Swift before 6.3 makes the memberwise one private (commandKey is private).
    init(addingAccount: Binding<Bool>, showingOutbox: Binding<Bool>, compact: Bool = false) {
        _addingAccount = addingAccount
        _showingOutbox = showingOutbox
        self.compact = compact
    }

    var body: some View {
        if compact { strip } else { column }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                Spacer()
                composeDoor
                refreshDoor
                Door(icon: "plus", help: "Add an account") { addingAccount = true }
            }
            .frame(height: Metrics.strip)

            HStack(spacing: 6) {
                pin("All", id: nil, name: "All accounts")
                ForEach(store.pinnedAccounts) { a in pin(a.provider.mark, id: a.id, name: a.email) }
            }
            .padding(.bottom, 10)

            ForEach(store.roles, id: \.self) { role in
                Button { store.show(.role(role)) } label: {
                    row(role.title, icon: role.symbol, count: role == .inbox || role == .junk ? store.unread(role) : 0,
                        live: store.place == .role(role) && !store.calendarOpen)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let id = store.selectedAccount {
                let own = store.otherFolders(of: id)
                if !own.isEmpty {
                    Text(store.account(id)?.providerID == "gmail" ? "Labels" : "Folders")
                        .font(size: 11.5).foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10).padding(.top, 12)
                    let list = VStack(spacing: 2) {
                        ForEach(own) { f in
                            Button { store.show(.folder(f.id)) } label: {
                                row(f.display, icon: store.account(id)?.providerID == "gmail" ? "tag" : "folder", count: 0,
                                    live: store.place == .folder(f.id) && !store.calendarOpen)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    // A scroll area takes all the height it may: only for a long list, so a few
                    // folders don't push Calendar and the rest down.
                    if own.count > 8 {
                        ScrollView { list }.frame(maxHeight: 280)
                    } else {
                        list
                    }
                }
            } else if store.folders.contains(where: { $0.role == nil && $0.name != "INBOX" }) {
                Text("Choose an account above for its own folders.")
                    .font(size: 11).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 10).padding(.top, 10)
            }
            // Mail above, the other places below.
            Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 8)
                .accessibilityHidden(true)
            if showCalendar {
                Button { store.calendarOpen = true } label: {
                    row("Calendar", icon: "calendar", count: 0, live: store.calendarOpen).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { NotificationCenter.default.post(name: .showAttachments, object: nil) } label: {
                row("Attachments", icon: "paperclip", count: 0, live: false).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !store.snoozed.isEmpty {
                Button { store.show(.snoozed) } label: {
                    row("Snoozed", icon: "moon.zzz", count: store.snoozed.count, live: store.place == .snoozed && !store.calendarOpen)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if store.waitingSenders > 0 || store.place == .screener {
                Button { store.show(.screener) } label: {
                    row("Screener", icon: "person.crop.circle.badge.questionmark", count: store.waitingSenders,
                        live: store.place == .screener && !store.calendarOpen)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if store.hasFeed {
                Button { store.show(.feed) } label: {
                    row("Feed", icon: "newspaper", count: 0, live: store.place == .feed && !store.calendarOpen).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { NotificationCenter.default.post(name: .showAddresses, object: nil) } label: {
                row("Addresses", icon: "at", count: 0, live: false).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Which address got which mail, to spot a leaked alias")
            if !store.outbox.isEmpty {
                Button { showingOutbox = true } label: {
                    row("Outbox", icon: outboxStuck ? "exclamationmark.triangle" : "tray.and.arrow.up", count: store.outbox.count, live: false,
                        value: outboxStuck ? "Not sent: needs attention".ui : String(format: "%lld waiting".ui, store.outbox.count))
                        .foregroundStyle(outboxStuck ? Palette.unsafe : Palette.muted)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !store.drafts.isEmpty {
                Button { store.showingDrafts = true } label: {
                    row("Drafts", icon: "doc.text", count: store.drafts.count, live: false,
                        value: String(format: "%lld being written".ui, store.drafts.count)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Mail you're writing, saved as you type".ui)
            }

            ForEach(store.accounts.filter { store.errors[$0.id] != nil }) { a in
                SettingsLink {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.unsafe)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.provider.name).font(size: 12, weight: .semibold)
                            Text((store.errors[a.id] ?? "").ui).font(size: 11).foregroundStyle(Palette.muted)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.unsafe.opacity(0.08), in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }

            Spacer()
            HStack(spacing: 6) {
                settingsDoor
                Text(footer)
                    .font(size: 11)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .help(footer)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    /// Below the traffic lights, one column of icons; names show on hover.
    private var strip: some View {
        VStack(spacing: 6) {
            // The window's three buttons stand here, one above the other (Lights).
            Color.clear.frame(height: Lights.stackedHeight)
            composeDoor
            refreshDoor
            Door(icon: "plus", help: "Add an account") { addingAccount = true }
            Divider().frame(width: 24).padding(.vertical, 4)
            pin("All", id: nil, name: "All accounts")
            ForEach(store.pinnedAccounts) { a in
                pin(a.provider.mark, id: a.id, name: a.email)
                    .overlay(alignment: .topTrailing) {
                        if store.errors[a.id] != nil {
                            Circle().fill(Palette.unsafe).frame(width: 8, height: 8)
                                .overlay(Circle().strokeBorder(Palette.frame, lineWidth: 1.5))
                                .offset(x: 2, y: -2)
                                .accessibilityHidden(true)  // said by the square itself
                        }
                    }
            }
            Divider().frame(width: 24).padding(.vertical, 4)
            ForEach(store.roles, id: \.self) { role in
                Button { store.show(.role(role)) } label: {
                    Image(systemName: role.symbol)
                        .font(size: 14)
                        .foregroundStyle(store.place == .role(role) ? Palette.ink : Palette.muted)
                        .frame(width: Metrics.pin, height: Metrics.pin)
                        .background(store.place == .role(role) ? Palette.hairline : Palette.wash,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            let n = role == .inbox ? store.unread(.inbox) : 0
                            if n > 0 {
                                Text("\(min(n, 99))")
                                    .font(size: 9, weight: .bold).monospacedDigit()
                                    .foregroundStyle(Palette.ground)
                                    .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                                    .background(Palette.ink, in: Capsule())
                                    .offset(x: 6, y: -6)
                            }
                        }
                }
                .buttonStyle(.plain)
                .help(role.title.ui)
                .accessibilityLabel(role == .inbox ? String(format: "Inbox, %lld unread".ui, store.unread(.inbox)) : role.title.ui)
                .accessibilityAddTraits(store.place == .role(role) && !store.calendarOpen ? .isSelected : [])
            }
            if !store.snoozed.isEmpty {
                Door(icon: "moon.zzz", help: String(format: "Snoozed · %lld".ui, store.snoozed.count)) { store.show(.snoozed) }
            }
            if store.waitingSenders > 0 {
                Door(icon: "person.crop.circle.badge.questionmark", help: String(format: "Screener · %lld".ui, store.waitingSenders)) { store.show(.screener) }
            }
            if store.hasFeed {
                Door(icon: "newspaper", help: "Feed") { store.show(.feed) }
            }
            if showCalendar {
                Button { store.calendarOpen = true } label: {
                    Image(systemName: "calendar")
                        .font(size: 14)
                        .foregroundStyle(store.calendarOpen ? Palette.ink : Palette.muted)
                        .frame(width: Metrics.pin, height: Metrics.pin)
                        .background(store.calendarOpen ? Palette.hairline : Palette.wash, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Calendar")
                .accessibilityLabel("Calendar")
                .accessibilityAddTraits(store.calendarOpen ? .isSelected : [])
            }
            if !store.outbox.isEmpty {
                Door(icon: outboxStuck ? "exclamationmark.triangle" : "tray.and.arrow.up",
                     help: outboxStuck ? "Outbox · not sent: needs attention".ui : String(format: "Outbox · %lld waiting".ui, store.outbox.count)) { showingOutbox = true }
            }
            if !store.drafts.isEmpty {
                Door(icon: "doc.text", help: String(format: "Drafts · %lld".ui, store.drafts.count)) { store.showingDrafts = true }
            }
            Spacer()
            settingsDoor
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 10)
    }

    /// Something in the Outbox has stopped or is failing.
    private var outboxStuck: Bool { store.outbox.contains { $0.failed || $0.lastError != nil } }

    private var composeDoor: some View {
        Door(icon: "square.and.pencil", help: "New message") {
            guard let account = store.account(store.selectedAccount ?? "") ?? store.accounts.first else { return }
            store.composing = ComposeRequest(account: account.id, message: OutgoingMessage(from: store.me(account), to: [], subject: "", body: ""))
        }
        .keyboardShortcut("n", modifiers: .command)
    }

    private var refreshDoor: some View {
        Door(icon: "arrow.clockwise", help: "Check for new mail") { Task { await store.refresh() } }
            .keyboardShortcut("n", modifiers: [.command, .shift])
    }

    private var settingsDoor: some View {
        SettingsLink {
            Image(systemName: "slider.horizontal.3")
                .font(size: 13, weight: .medium)
                .foregroundStyle(Palette.muted)
                .frame(width: Metrics.door, height: Metrics.door)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Settings (⌘,)")
        .accessibilityLabel("Settings")
    }

    private var footer: String {
        let n = store.accounts.count
        let accounts = (store.focus.map { "\($0.name) Focus · " } ?? "") + (n == 1 ? "1 account" : "\(n) accounts")
            + (Assistants.shared.connected > 0 ? " · " + "assistant connected".ui : "")
        if store.offline { return "\(accounts) · offline" }
        // An account that can't sign in or fetch shows here too, not only in its folder.
        if !store.errors.isEmpty { return "\(accounts) · needs attention" }
        if n > 0, store.live.count == n { return "\(accounts) · up to date" }
        if store.refreshing { return "\(accounts) · checking…" }
        guard let last = store.lastRefresh else { return accounts }
        return "\(accounts) · updated \(last.formatted(date: .omitted, time: .shortened))"
    }

    private func pin(_ mark: String, id: String?, name: String) -> some View {
        let live = store.selectedAccount == id
        // Holding ⌘ shows each one's number, as Search does with its tabs: ⌘1 All, ⌘2 the first account…
        let number = id == nil ? 1 : (store.pinnedAccounts.firstIndex { $0.id == id }).map { $0 + 2 }
        // Not in the calendar, where ⌘1–⌘3 are its views.
        let showNumber = commandKey.held && !store.calendarOpen && (number ?? 10) <= 9
        // The chosen account's square takes its colour, a little see-through; the letter stays plain.
        let color: Color? = id.flatMap { store.accounts.count > 1 ? store.accountColor($0) : nil }
        return Button { store.selectedAccount = id } label: {
            Text(showNumber ? "\(number ?? 0)" : mark)
                .font(size: 11.5, weight: .semibold)
                .foregroundStyle(live || showNumber ? Palette.ink : Palette.muted)
                .frame(width: Metrics.pin, height: Metrics.pin)
                .background(live ? (color?.opacity(0.45) ?? Palette.hairline) : Palette.wash,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .animation(Motion.quick(reduce), value: showNumber)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(live ? .isSelected : [])
        .accessibilityValue(id.flatMap { store.errors[$0] != nil ? "Needs attention".ui : nil } ?? "")
    }

    /// `value`: what VoiceOver says the number is, where it isn't unread mail.
    private func row(_ title: String, icon: String, count: Int, live: Bool, value: String? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 16).accessibilityHidden(true)
            Text(title.ui).lineLimit(1).truncationMode(.tail)
            Spacer()
            if count > 0 { Text("\(count)").font(size: 11.5).foregroundStyle(Palette.muted).monospacedDigit() }
        }
        .font(size: 13)
        .foregroundStyle(live ? Palette.ink : Palette.muted)
        .padding(.horizontal, 10)
        .frame(minHeight: 32).fixedSize(horizontal: false, vertical: true)
        .background(live ? Palette.wash : .clear, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        // The place you're in is shown by tint; say it, and what the number counts.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(live ? .isSelected : [])
        .accessibilityValue(value ?? (count > 0 ? String(format: "%lld unread".ui, count) : ""))
    }
}

// MARK: List

struct MessageList: View {
    @Environment(MailStore.self) private var store
    @FocusState private var searching: Bool

    /// Leaves the search field for the list: the first result, or the one already open.
    private func intoResults() {
        searching = false
        let shown = store.visibleMessages
        guard let first = shown.first else { return }
        if store.selectedMessage == nil || !shown.contains(where: { $0.id == store.selectedMessage }) {
            Task { await store.open(first.id) }
        }
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.filter.isEmpty ? store.placeTitle : "Search")
                        .font(size: 13, weight: .semibold).lineLimit(1)
                    Text(store.place == .role(.inbox) || !store.filter.isEmpty ? "\(store.unreadCount) unread" : "\(store.visibleMessages.count) mails")
                        .font(size: 11).foregroundStyle(Palette.muted).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                // Select mode on and off: a round button like the search field, lit while on.
                Button { searching = false; store.selecting.toggle() } label: {
                    Image(systemName: store.selecting ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(size: 14)
                        .foregroundStyle(store.selecting ? Color.accentColor : Palette.muted)
                        .frame(width: 28, height: 28)
                        .background(Palette.wash, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(store.selecting ? "Done Selecting" : "Select Mails")
                .accessibilityLabel("Select Mails")
                .accessibilityValue(store.selecting ? "On" : "Off")
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(size: 11).foregroundStyle(Palette.muted)
                    TextField("Search", text: $store.filter).textFieldStyle(.plain).font(size: 12)
                        .focused($searching)
                        .onKeyPress(.escape) { store.filter = ""; searching = false; return .handled }
                        // Into the results, as in Apple Mail: ↓ or ↩ leaves the field on the first one,
                        // so ↑↓ and ⌘⌫ work on mail again.
                        .onKeyPress(.downArrow) { intoResults(); return .handled }
                        .onSubmit { intoResults() }
                        .background {
                            Button("Search") { searching = true }.keyboardShortcut("f", modifiers: [.command, .option]).hidden()
                            // In the field ⌘A selects its text, as usual.
                            Button("Select All") { store.pickAll() }.keyboardShortcut("a", modifiers: .command)
                                .disabled(searching).hidden()
                        }
                    Menu {
                        Toggle("Unread", isOn: Binding(get: { store.query.unread }, set: { _ in store.toggle("is:unread") }))
                        Toggle("Flagged", isOn: Binding(get: { store.query.flagged }, set: { _ in store.toggle("is:flagged") }))
                        Toggle("Include Trash", isOn: $store.searchTrash)
                        Divider()
                        Button(String(format: "Select All (%lld)".ui, store.visibleMessages.count)) { searching = false; store.pickAll() }
                            .disabled(store.visibleMessages.count < 2)
                        Divider()
                        Text("Also: from:name")
                    } label: {
                        Image(systemName: store.query.unread || store.query.flagged
                              ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(size: 12).foregroundStyle(store.query.unread || store.query.flagged ? Color.accentColor : Palette.muted)
                    } primaryAction: {
                        // One click: unread on or off, as in Apple Mail; hold for the other filters.
                        store.toggle("is:unread")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Click: unread only. Hold: flagged and more".ui)
                    .accessibilityLabel("Filter")
                    .accessibilityValue(store.query.unread || store.query.flagged ? "On" : "Off")
                }
                .padding(.horizontal, 10)
                .frame(minWidth: 110, maxWidth: 170)
                .frame(height: 28)
                .background(Palette.wash, in: Capsule())
            }
            .padding(.horizontal, 16)
            .frame(height: Metrics.strip)
            Divider().overlay(Palette.hairline)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        // Worked out once per redraw, not per row.
                        let several = store.selectedAccount == nil && store.accounts.count > 1
                        ForEach(store.visibleMessages) { m in
                            // Equatable: moving the selection redraws only the two rows it leaves and reaches.
                            MessageRow(message: m, live: !store.multi && store.selectedMessage == m.id,
                                       picked: store.multi && store.picked.contains(m.id), ticking: store.selecting,
                                       preview: store.preview(m), code: store.code(for: m),
                                       // Inside one account every mail is from it: no letter needed.
                                       mark: several ? (store.account(m.accountID)?.provider.mark ?? "?") : "",
                                       account: several ? MessageRow.AccountTag(name: store.accountLabel(m.accountID), color: store.accountColor(m.accountID)) : nil,
                                       tap: { searching = false })
                                .equatable()
                                .id(m.id)
                                .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)),
                                                        removal: .opacity.combined(with: .scale(scale: 0.97))))
                        }
                    }
                    .padding(6)
                    .firstClickCounts()
                    .background(TracklessScroller.Install())
                }
                .onChange(of: store.selectedMessage) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .overlay {
                if store.visibleMessages.isEmpty {
                    Text(store.fetching ? "Checking for mail…" : "Nothing here.")
                        .font(size: 12.5).foregroundStyle(Palette.muted)
                }
            }
        }
    }
}

/// A mail in the list. Everything it shows comes in as plain values, so with `.equatable()` a row is
/// drawn again only when its own mail, state or look changes: not for every step through the list.
struct MessageRow: View, Equatable {
    struct AccountTag: Equatable { let name: String; let color: Color }

    let message: MessageSummary
    let live: Bool
    /// One of several chosen mails: shaded as the open one is.
    var picked = false
    /// Select mode: a tick circle in front of every mail; no flag button.
    var ticking = false
    /// Two lines of its text, once it's here (MailPreview).
    var preview: String? = nil
    let code: String?
    let mark: String
    /// With several accounts, which one: its colour on the picture's letter, its name for VoiceOver.
    var account: AccountTag? = nil
    /// Run before a click or VoiceOver's press handles the mail (the list leaves its search field).
    var tap: () -> Void = {}

    @Environment(MailStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduce
    /// Settings › Look: lines per mail in the list, 4 (sender, subject, two of text), 3 or 2.
    @AppStorage("listLines") private var lines = 4
    static let gold = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(red: 0.992, green: 0.839, blue: 0.388, alpha: 1) : NSColor(red: 0.957, green: 0.706, blue: 0, alpha: 1) })
    @State private var hovering = false

    /// `tap` is left out: it does the same for every row.
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.message == b.message && a.live == b.live && a.picked == b.picked && a.ticking == b.ticking
            && a.preview == b.preview && a.code == b.code && a.mark == b.mark && a.account == b.account
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Unread: a clear dot, the sender bold, the subject in ink.
            // Read: no dot, nothing bold, the subject quiet.
            Circle()
                .fill(message.seen ? .clear : Color.accentColor)
                .frame(width: 8, height: 8)
                .padding(.top, 14)
            // Choosing: the account letter on the picture becomes the tick box; nothing else changes.
            Avatar(person: message.from, size: 34, mark: mark, markColor: account?.color ?? .gray, ticked: ticking ? picked : nil)
                .padding(.top, 2)
            // The time ends the sender's line and the flag the subject's: subject and text get the full width.
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(message.from.display).lineLimit(1)
                        .font(size: 13, weight: message.seen ? .regular : .semibold)
                        .foregroundStyle(message.seen ? Palette.ink.opacity(0.85) : Palette.ink)
                    Spacer(minLength: 0)
                    Text(Self.time(message.date)).font(size: 11.5).foregroundStyle(Palette.muted)
                        .lineLimit(1).fixedSize()
                }
                HStack(spacing: 6) {
                    Text(message.subject.isEmpty ? "(no subject)" : message.subject)
                        .font(size: 12.5, weight: message.seen ? .regular : .medium)
                        .foregroundStyle(message.seen ? Palette.muted : Palette.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    flag
                }
                if let preview, lines > 2 {
                    Text(preview).font(size: 12).foregroundStyle(Palette.muted).lineLimit(lines - 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let code {
                    CodeChip(code: code, messageID: message.id).padding(.top, 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .background {
            // Each row fades its own highlight in or out: a highlight gliding between rows
            // made every row of the list update on each step.
            RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                .fill(live ? Color.accentColor.opacity(0.22) : picked ? Palette.wash : hovering ? Palette.hover : .clear)
                .animation(Motion.quick(reduce), value: live)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            tap()
            // ⌘-click adds or removes a mail, ⇧-click takes a range, as in Mail.
            let keys = NSApp.currentEvent?.modifierFlags ?? []
            Task { await store.click(message.id, command: keys.contains(.command), shift: keys.contains(.shift)) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(live ? [.isButton, .isSelected] : .isButton)
        // Everything the row shows, in words: unread and flagged are otherwise only a dot and an icon.
        .accessibilityLabel(Self.spoken(message, code: code, account: account?.name))
        // VoiceOver's "press" opens it too; a tap gesture alone it may not reach.
        .accessibilityAction { tap(); Task { await store.open(message.id) } }
        .contextMenu { MessageActions(message: message) }
        // The context menu's everyday actions, in VoiceOver's Actions rotor.
        .accessibilityActions {
            if let code { Button("Copy Code") { store.copyCode(code, from: message.id) } }
            Button("Archive") { store.archive(message) }
            Button(store.deletesForGood(message) ? "Delete for Good…" : "Move to Trash") { store.requestDelete(message) }
            Button(message.flagged ? "Unflag" : "Flag") { store.toggleFlag(message) }
            Button(message.seen ? "Mark as Unread" : "Mark as Read") { store.toggleSeen(message) }
        }
        .help(message.subject)
    }

    /// Flag or unflag, shown while the pointer is on the row or when flagged; while ticking, only the mark.
    @ViewBuilder private var flag: some View {
        if !ticking {
            Button { store.toggleFlag(message) } label: {
                Image(systemName: message.flagged ? "flag.fill" : "flag").font(size: 12)
                    .foregroundStyle(message.flagged ? Color.orange : Palette.muted)
                    .frame(width: 22, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(message.flagged || hovering ? 1 : 0)
            .help(message.flagged ? "Unflag" : "Flag")
            .accessibilityLabel(message.flagged ? "Unflag" : "Flag")
        } else if message.flagged {
            Image(systemName: "flag.fill").font(size: 12).foregroundStyle(Color.orange).frame(width: 22, height: 16)
                .accessibilityLabel("Flagged")
        }
    }

    static func spoken(_ m: MessageSummary, code: String?, account: String? = nil) -> String {
        var parts = [m.from.display]
        if !m.seen { parts.append("unread".ui) }
        if m.flagged { parts.append("flagged".ui) }
        parts.append(m.subject.isEmpty ? "(no subject)".ui : m.subject)
        parts.append(time(m.date))
        if let account { parts.append(account) }
        if let code { parts.append(String(format: "code %@".ui, code)) }
        return parts.joined(separator: ", ")
    }

    static func time(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(date) { return "Yesterday".ui }
        if let days = cal.dateComponents([.day], from: date, to: Date()).day, days < 7 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// The code and a Copy button, in Search's safe green.
struct CodeChip: View {
    @Environment(MailStore.self) private var store
    let code: String
    let messageID: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(code).font(size: 13, weight: .semibold, design: .monospaced).foregroundStyle(Palette.safe)
            Button(copied ? "Copied" : "Copy") {
                store.copyCode(code, from: messageID)
                copied = true
            }
            .buttonStyle(.plain)
            .font(size: 11.5, weight: .semibold)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Palette.ink, in: Capsule())
            .foregroundStyle(Palette.ground)
        }
        .padding(.leading, 10)
        .padding(.trailing, 3)
        .frame(height: 28)
        .background(Palette.wash, in: Capsule())
    }
}

// MARK: Message

struct MessageView: View {
    /// The open mail's translation: its buttons sit in the header, its text below.
    @State private var translation = TranslationState()
    @Environment(MailStore.self) private var store
    /// How far an HTML mail is scrolled (points), which folds the header; its open height.
    @State private var mailScrollY: CGFloat = 0
    /// How far the mail can scroll, and that room as it was with the header open.
    @State private var mailRoom: CGFloat = 0
    @State private var roomWhenOpen: CGFloat = 0
    /// The header folded (it's open or folded, never left halfway).
    @State private var folded = false
    @State private var detailsHeight: CGFloat = 0
    @State private var showThread = false
    /// The reader's width: under `wideEnough`, the subject takes a row of its own under the buttons
    /// instead of being squeezed to a few letters beside them.
    @State private var readerWidth: CGFloat = 1000
    private var wideEnough: Bool { readerWidth >= 700 }
    @AppStorage("findDates") private var findDates = true
    @AppStorage("answerInvites") private var answerInvites = true

    enum Answer { case reply, replyAll, forward }

    /// Opens compose from the account the mail came to, quoting its text.
    private func answer(_ m: MessageSummary, _ kind: Answer) {
        switch kind {
        case .reply: store.answer(m, all: false)
        case .replyAll: store.answer(m, all: true)
        case .forward: store.forward(m)
        }
    }

    var body: some View {
        reader.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { readerWidth = $0 }
    }

    @ViewBuilder private var reader: some View {
        if store.multi {
            PickedPane()
        } else if let id = store.selectedMessage, let m = store.message(id) {
            if let body = store.bodies[m.id], let html = body.html {
                htmlReader(m, body: body, html: html)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        actions(m, titleSize: wideEnough ? 17 : nil).padding(.top, -20)
                        if !wideEnough { subject(m, size: 20) }
                        details(m)
                        if let body = store.bodies[m.id] {
                            let thread = store.conversation(of: m).filter { $0.id != m.id }
                            TranslatableBody(id: m.id, html: body.html, state: translation) {
                                PlainBody(text: body.text, stripQuotes: !thread.isEmpty)
                                    .frame(maxWidth: 680, alignment: .leading)
                            }
                            attachments(m, body: body)
                            if !thread.isEmpty { Conversation(messages: thread) }
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: MailHTMLBody.edgeToEdge ? .infinity : 640, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 36)
                    .frame(maxWidth: .infinity)
                }
            }
        } else {
            Text("No message selected")
                .font(size: 13).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// An HTML mail: the actions stay at the top; under them the header shrinks as the mail scrolls
    /// (the subject smaller, the sender, Verified, Translate and the cards fading out), and the mail
    /// scrolls itself in the rest, natively. One scroll area: nothing hands the wheel over.
    /// Attachments stay reachable in a row at the bottom, the earlier mails of the thread behind a button.
    private func htmlReader(_ m: MessageSummary, body: MIME.Body, html: String) -> some View {
        // How far the header has folded: 0 open, 1 gone (after 140 pt of the mail's scroll).
        // Folding only for a mail clearly longer than what folding frees: a short one would fit once
        // folded, its scroll would shrink under the finger and the header stop halfway, cut off.
        let foldable = roomWhenOpen > detailsHeight + 60
        // Open or folded, never stopped halfway (which left the sender cut off): it folds after the first
        // 24 pt of the mail's scroll and opens at the top, animated.
        let fold: CGFloat = folded ? 1 : 0
        let thread = store.conversation(of: m).filter { $0.id != m.id }
        return VStack(alignment: .leading, spacing: 12 * (1 - fold) + 6) {
            // Folded: the subject goes up beside the buttons, one row for both.
            actions(m, titleSize: wideEnough ? (folded ? 15 : 17) : nil)
            if !wideEnough { subject(m, size: folded ? 15 : 20) }
            details(m)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if fold == 0 { detailsHeight = $0 } }
                .frame(height: fold == 0 ? nil : detailsHeight * (1 - fold), alignment: .top)
                .clipped()
                .opacity(Double(1 - fold))
                .accessibilityHidden(fold >= 1)
            TranslatableBody(id: m.id, html: html, state: translation) { MailHTMLBody(id: m.id, html: html) }
                .frame(maxHeight: .infinity)
                .environment(\.mailScrollY, $mailScrollY)
                .environment(\.mailScrollRoom, $mailRoom)
            if !body.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { attachments(m, body: body) }
                }
                .frame(height: 34)
            }
            if !thread.isEmpty {
                Button { showThread.toggle() } label: {
                    Label(String(format: showThread ? "Hide earlier mails".ui : "%lld earlier mails in this conversation".ui, thread.count),
                          systemImage: "text.bubble")
                        .font(size: 12)
                }
                .buttonStyle(.plain).foregroundStyle(Palette.muted)
                if showThread {
                    ScrollView { Conversation(messages: thread) }.frame(maxHeight: 260)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 12)
        // A new mail starts with its header open.
        .onChange(of: m.id) { mailScrollY = 0; mailRoom = 0; roomWhenOpen = 0; showThread = false; folded = false }
        .onChange(of: mailScrollY) { _, y in
            let fold = foldable && y > 24, open = y < 8
            if fold != folded && (fold || open) { withAnimation(.smooth(duration: 0.25)) { folded = fold } }
        }
        // Measured with the header open (images arriving make it grow).
        .onChange(of: mailRoom) { _, room in if fold == 0 { roomWhenOpen = room } }
    }

    /// The mail's buttons: archive, delete, flag, read, VIP, move, snooze, remind; reply, reply all, forward.
    /// `titleSize`: the subject beside them, one row for both (the whole subject on hover when it's cut).
    @ViewBuilder private func actions(_ m: MessageSummary, titleSize: CGFloat? = nil) -> some View {
                    HStack(spacing: 10) {
                        if let titleSize {
                            subject(m, size: titleSize).help(m.subject)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 0) {
                        Door(icon: "archivebox", help: "Archive") { store.archive(m) }
                            .keyboardShortcut("a", modifiers: [.command, .control])
                        // ⌘⌫ deletes at once; the menu's Delete for Good… still asks.
                        Door(icon: "trash", help: store.deletesForGood(m) ? "Delete for Good…" : "Move to Trash") { store.requestDelete(m) }
                            .keyboardShortcut(.delete, modifiers: .command)
                        Door(icon: m.flagged ? "flag.fill" : "flag", help: m.flagged ? "Unflag" : "Flag") { store.toggleFlag(m) }
                            .keyboardShortcut("l", modifiers: [.command, .shift])
                        Door(icon: m.seen ? "envelope.badge" : "envelope.open", help: m.seen ? "Mark as Unread" : "Mark as Read") { store.toggleSeen(m) }
                            .keyboardShortcut("u", modifiers: [.command, .shift])
                        Door(icon: store.screener.isVIP(m.from.email) ? "person.crop.circle.badge.checkmark.fill" : "person.crop.circle.badge.checkmark",
                             help: store.screener.isVIP(m.from.email) ? "Remove from VIPs" : "Add to VIPs") { store.toggleVIP(m.from.email) }
                            .keyboardShortcut("v", modifiers: [.command, .control])
                        Menu {
                            ForEach(store.moveTargets(for: m)) { f in Button(f.display) { store.move(m, to: f) } }
                        } label: {
                            // A Label, not an Image: VoiceOver reads an icon-only menu's own label, not .accessibilityLabel.
                            Label("Move to…", systemImage: "folder").labelStyle(.iconOnly).font(size: 13, weight: .medium).foregroundStyle(Palette.muted)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Move to…")
                        .accessibilityLabel("Move to…")
                        Menu { SnoozeMenu(message: m) } label: {
                            Label("Snooze", systemImage: "moon.zzz").labelStyle(.iconOnly).font(size: 13, weight: .medium).foregroundStyle(Palette.muted)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Snooze: hide it until later")
                        .accessibilityLabel("Snooze")
                        Menu { RemindMenu(message: m) } label: {
                            Label("Remind Me", systemImage: "checklist").labelStyle(.iconOnly).font(size: 13, weight: .medium).foregroundStyle(Palette.muted)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Remind Me: a reminder in Reminders, with a link back to this mail")
                        .accessibilityLabel("Remind Me")
                        .frame(width: Metrics.door, height: Metrics.door)
                        }
                        .modifier(GlassCapsule())
                        HStack(spacing: 0) {
                        if store.isDraft(m) {
                            Door(icon: "square.and.pencil", help: "Continue Writing") { store.continueDraft(m) }
                                .keyboardShortcut("e", modifiers: .command)
                        }
                        Door(icon: "arrowshape.turn.up.left", help: "Reply") { answer(m, .reply) }
                            .keyboardShortcut("r", modifiers: .command)
                        Door(icon: "arrowshape.turn.up.left.2", help: "Reply All") { answer(m, .replyAll) }
                            .keyboardShortcut("r", modifiers: [.command, .shift])
                        Door(icon: "arrowshape.turn.up.right", help: "Forward") { answer(m, .forward) }
                            .keyboardShortcut("f", modifiers: [.command, .shift])
                        }
                        .modifier(GlassCapsule())
                    }
    }

    private func subject(_ m: MessageSummary, size: CGFloat) -> some View {
        Text(m.subject.isEmpty ? "(no subject)" : m.subject)
            .font(size: size, weight: .semibold)
            .lineLimit(size < 18 ? 1 : nil)
            .textSelection(.enabled)
    }

    /// Sender, Verified, Translate, and the cards about the mail (scam signs, snooze, Screener, dates,
    /// invitations, bookings, the code).
    @ViewBuilder private func details(_ m: MessageSummary) -> some View {
        VStack(alignment: .leading, spacing: 20) {
                    // Top-aligned: Verified level with the sender's name, the mail's buttons under it.
                    HStack(alignment: .top, spacing: 12) {
                        Avatar(person: m.from, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            SenderName(message: m)
                            // Hide My Email: the real sender, which iCloud vouched for; replies still go through the relay.
                            Text([store.realSender(m), store.relayed(m) != nil ? "via Hide My Email".ui : "",
                                  m.date.formatted(date: .abbreviated, time: .shortened)].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(size: 12).foregroundStyle(Palette.muted)
                                .help(store.relayed(m) != nil ? String(format: "iCloud passed this on from %@ to your Hide My Email address. Replies go back the same way, so your address stays hidden.".ui, store.realSender(m)) : "")
                            ReceivedAt(message: m)
                        }
                        Spacer(minLength: 8)
                        // In Junk, unsubscribing only tells a spammer the address is read: block instead.
                        if store.folder(.junk, of: m.accountID)?.name == m.mailbox {
                            Button { store.block(m) } label: {
                                Label("Block Sender", systemImage: "hand.raised")
                                    .font(size: 12, weight: .medium)
                                    .padding(.horizontal, 12).frame(height: 28)
                                    .background(Palette.wash, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Moves all mail from this sender to the Trash and hides what comes later. Unsubscribing from spam only confirms your address is read.".ui)
                        } else if let how = store.bodies[m.id]?.unsubscribe, store.bodies[m.id]?.auth?.verdict != .suspicious, store.phishing(m).isEmpty,
                                  !store.transactional(m) {
                            // Not on a booking, order or sign-in mail: its sender's mailing service adds the header there too.
                            UnsubscribeButton(message: m, how: how)
                        }
                        // A pass only says which domain sent it. With phishing signs, or in Junk, no green badge at all.
                        // Side by side, so the sender's block sets the row's height.
                        HStack(spacing: 6) {
                            if let auth = store.bodies[m.id]?.auth,
                               auth.verdict != .verified || (store.phishing(m).isEmpty && store.folder(.junk, of: m.accountID)?.name != m.mailbox) {
                                TrustBadge(auth: auth, domain: Leaks.site(store.realSender(m)))
                            }
                            if let smime = store.bodies[m.id]?.smime { SMIMEBadge(smime: smime) }
                            if let body = store.bodies[m.id] {
                                TranslateControls(id: m.id, text: body.text, html: body.html, state: translation)
                            }
                        }
                        // Whole, always: in a narrow window the sender's lines wrap instead of "Verified" becoming "V".
                        .fixedSize()
                    }
                    if !store.phishing(m).isEmpty { PhishingCard(signs: store.phishing(m), sender: m.from.email) }
                    if let until = store.snoozed[m.id] {
                        HStack {
                            Label("Snoozed until \(until.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute()))", systemImage: "moon.zzz")
                                .font(size: 12.5)
                            Spacer()
                            Button("Unsnooze") { store.unsnooze(m) }.font(size: 12)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 36).fixedSize(horizontal: false, vertical: true)
                        .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if store.folder(.inbox, of: m.accountID)?.name == m.mailbox, store.verdict(m) != .yes {
                        ScreenerCard(message: m)
                    }
                    if let body = store.bodies[m.id] {
                        // schema.org data first; else flights written out as text (Trip.com and the like).
                        let bookings = store.scan("bookings", m.id, body.text, body.html, empty: [Reservation]()) {
                            let found = body.html.map(Reservations.find(inHTML:)) ?? []
                            return found.isEmpty ? Reservations.flights(inText: body.text) : found
                        }
                        let renewal = store.scan("renewal", m.id, body.text, body.html, empty: Renewal?.none) { Renewals.find(in: body.text) }
                        if let renewal { RenewalCard(renewal: renewal, message: m) }
                        let invite = answerInvites ? body.calendar.flatMap(Invitation.init) : nil
                        // A call link in an ordinary mail ("Join Zoom Meeting https://…"): Join, as on an invitation.
                        if invite == nil, let join = store.scan("join", m.id, body.text, body.html, empty: URL?.none, { MeetingLink.find(in: body.text, body.html) }) {
                            HStack(spacing: 8) {
                                Image(systemName: "video").foregroundStyle(Palette.muted)
                                Text(MeetingLink.service(join)).font(size: 12.5).foregroundStyle(Palette.muted)
                                Spacer()
                                JoinButton(url: join)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        if let invite {
                            InvitationCard(invite: invite, message: m)
                        } else if !bookings.isEmpty {
                            // A flight, hotel stay, table…: its own card, better than loose dates.
                            ForEach(Array(bookings.enumerated()), id: \.offset) { _, r in ReservationCard(reservation: r, message: m) }
                        } else if findDates {
                            DateChips(message: m, text: body.text, bulk: body.unsubscribe != nil, except: renewal?.date)
                        }
                    }
                    if let code = store.code(for: m) {
                        VStack(spacing: 10) {
                            Text("Found in this message").font(size: 12).foregroundStyle(Palette.muted)
                            Text(code).font(size: 30, weight: .semibold, design: .monospaced).kerning(3)
                            CodeChip(code: code, messageID: m.id)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(18)
                        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
        }
    }

    /// The attachments as buttons: Quick Look, its app, Finder; Sign and Reply; Add to Wallet.
    @ViewBuilder private func attachments(_ m: MessageSummary, body: MIME.Body) -> some View {
                        ForEach(body.attachments, id: \.self) { name in
                            AttachmentChip(name: name, message: m, count: body.attachments.count)
                            // A form to sign: signed and answered without leaving Inbox.
                            if name.lowercased().hasSuffix(".pdf") {
                                Button { store.sign(name, of: m) } label: {
                                    Label("Sign and Reply", systemImage: "signature").font(size: 12)
                                }
                                .buttonStyle(.plain).foregroundStyle(Palette.muted)
                                .help(String(format: "Sign %@ and reply with the signed copy".ui, name))
                            }
                            // A ticket or boarding pass: to Wallet on the iPhone.
                            if name.lowercased().hasSuffix(".pkpass") {
                                Menu {
                                    Button("Send to iPhone with AirDrop") { store.addToWallet(name, of: m, viaAirDrop: true) }
                                    Button("Open on This Mac") { store.addToWallet(name, of: m, viaAirDrop: false) }
                                } label: {
                                    Label("Add to Wallet", systemImage: "wallet.pass")
                                }
                                .fixedSize()
                                .help("AirDrop it to your iPhone: Wallet there asks to add it")
                            }
                        }
    }
}

struct Welcome: View {
    @Binding var addingAccount: Bool

    var body: some View {
        VStack(spacing: 14) {
            Text("Inbox").font(size: 28, weight: .semibold)
            Text("Your mail, on your devices. No server of ours in between.")
                .font(size: 14).foregroundStyle(Palette.muted)
            Button("Add your mail") { addingAccount = true }
                .buttonStyle(.plain)
                .font(size: 13, weight: .semibold)
                .padding(.horizontal, 18).frame(minHeight: 34).fixedSize(horizontal: false, vertical: true)
                .background(Palette.ink, in: Capsule())
                .foregroundStyle(Palette.ground)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The sender's HTML on its own white paper, with the choice to load
/// what it would fetch from the web.
struct MailHTMLBody: View {
    /// The mail across the whole reader, no white card with a margin around it (as on the iPhone).
    /// False: the card, 16-pt margin, rounded, as before.
    static let edgeToEdge = true
    @Environment(MailStore.self) private var store
    @AppStorage("loadRemoteImages") private var alwaysLoad = false
    /// Where the reader wants the mail's scroll position (it folds the header with it).
    @Environment(\.mailScrollY) private var scrollY
    @Environment(\.mailScrollRoom) private var scrollRoom
    let id: String
    let html: String
    @State private var height: CGFloat = 40

    var body: some View {
        let allowed = alwaysLoad || store.imagesAllowed(id)
        // The rest of the reader, scrolling itself: WebKit paints only what shows, however long the mail.
        HTMLView(html: html, allowRemote: allowed, height: $height, scrollY: scrollY, scrollRoom: scrollRoom)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white)
            // Out over the reader's 24-pt margins.
            .padding(.horizontal, Self.edgeToEdge ? -24 : 0)
            // One web view for every mail: loading the next one into it is quicker than starting a new one.
    }
}

extension EnvironmentValues {
    /// The open HTML mail's scroll position, for the reader's folding header.
    @Entry var mailScrollY: Binding<CGFloat>? = nil
    @Entry var mailScrollRoom: Binding<CGFloat>? = nil
}


/// A new sender's first mail: in or out, once. Or where an earlier answer put them.
struct ScreenerCard: View {
    @Environment(MailStore.self) private var store
    let message: MessageSummary

    var body: some View {
        let email = message.from.email
        let verdict = store.verdict(message)
        VStack(alignment: .leading, spacing: 10) {
            Text(verdict == nil ? "First mail from \(email). Do you want mail from them?"
                 : verdict == .feed ? "\(email) is in your Feed: kept, never in the inbox."
                 : "You screened out \(email). Their mail stays on the server, out of your inbox.")
                .font(size: 12.5).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if verdict != .yes {
                    Button("Yes, to Inbox") { store.screen(email, .yes) }.buttonStyle(.borderedProminent)
                }
                if verdict != .feed { Button("Feed") { store.screen(email, .feed) } }
                if verdict != .no { Button("No") { store.screen(email, .no) } }
            }
            .controlSize(.small)
            Text("Screener and Feed are Inbox's own. Other mail apps still show these mails in the inbox.")
                .font(size: 11).foregroundStyle(Palette.muted)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Several mails chosen: how many, and what to do with all of them.
struct PickedPane: View {
    @Environment(MailStore.self) private var store

    var body: some View {
        let all = store.pickedMessages
        let read = all.allSatisfy(\.seen), flagged = all.allSatisfy(\.flagged)
        VStack(spacing: 16) {
            Image(systemName: "square.stack").font(size: 34).foregroundStyle(Palette.muted).accessibilityHidden(true)
            Text(store.selecting && all.isEmpty ? "Select Mails".ui : all.count == 1 ? "1 mail selected".ui : String(format: "%lld mails selected".ui, all.count)).font(size: 17, weight: .semibold)
            HStack(spacing: 8) {
                Button("Archive") { store.archivePicked() }
                    .keyboardShortcut("a", modifiers: [.command, .control])
                    .disabled(all.isEmpty)
                Button("Move to Trash") { store.deletePicked() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .tint(.red)
                    .disabled(all.isEmpty)
                Button(flagged ? "Unflag" : "Flag") { store.setPickedFlag(!flagged) }
                Button(read ? "Mark as Unread" : "Mark as Read") { store.setPickedSeen(!read) }
            }
            .disabled(all.isEmpty)
            .buttonStyle(.bordered).controlSize(.large)
            Button(store.selecting ? "Done" : "Deselect") { store.selecting = false; store.picked = [] }
                .keyboardShortcut(.escape, modifiers: [])
                .buttonStyle(.plain).foregroundStyle(Palette.muted)
            Text(store.selecting ? "Click mails to tick them, ⌘A ticks all." : "⌘-click adds or removes a mail, ⇧-click selects a range.")
                .font(size: 11.5).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Archive, Delete, Flag and Move, for a message's right-click menu.
struct MessageActions: View {
    @Environment(MailStore.self) private var store
    let message: MessageSummary

    var body: some View {
        if store.multi, store.picked.count > 1, store.picked.contains(message.id) {
            let n = store.picked.count
            Button(String(format: "Archive %lld Mails".ui, n)) { store.archivePicked() }
            Button(String(format: "Move %lld Mails to Trash".ui, n)) { store.deletePicked() }
            Button("Mark as Read") { store.setPickedSeen(true) }
            Button("Mark as Unread") { store.setPickedSeen(false) }
            Button("Flag") { store.setPickedFlag(true) }
            Button("Unflag") { store.setPickedFlag(false) }
        } else {
            single
        }
    }

    @ViewBuilder private var single: some View {
        Button("Archive") { store.archive(message) }
        Button(store.deletesForGood(message) ? "Delete for Good…" : "Move to Trash") { store.requestDelete(message) }
        Button(message.flagged ? "Unflag" : "Flag") { store.toggleFlag(message) }
        Button(message.seen ? "Mark as Unread" : "Mark as Read") { store.toggleSeen(message) }
        Button(store.screener.isVIP(message.from.email) ? "Remove from VIPs" : "Add to VIPs") { store.toggleVIP(message.from.email) }
        Menu("Print or Save as PDF") {
            Button("Print Conversation…") { store.print(message) }
            Button("Print This Message…") { store.print(message, whole: false) }
            Button("Save Conversation as PDF…") { store.savePDF(message) }
            Button("Save This Message as PDF…") { store.savePDF(message, whole: false) }
        }
        // Who, briefly: the name, else the real address behind a relay; never a long relay address.
        Menu("Mail from \(Self.who(message, relayed: store.relayed(message)))") {
            Button("In the Inbox") { store.screen(message.from.email, .yes) }
            Button("In the Feed") { store.screen(message.from.email, .feed) }
            Button("Screened Out") { store.screen(message.from.email, .no) }
        }
        Menu("Move to") {
            ForEach(store.moveTargets(for: message)) { f in Button(f.display) { store.move(message, to: f) } }
        }
        Menu("Snooze") { SnoozeMenu(message: message) }
        Menu("Remind Me") { RemindMenu(message: message) }
    }
}

extension MessageActions {
    static func who(_ m: MessageSummary, relayed: String?) -> String {
        let name = m.from.name.trimmingCharacters(in: .whitespaces)
        let who = name.isEmpty ? (relayed ?? m.from.email) : name
        return who.count > 32 ? String(who.prefix(31)) + "…" : who
    }
}

extension View {
    /// The click that brings the window forward also does what it hit, as in Mail: without it
    /// the first click from another app only activated the window (macOS 15 and later).
    @ViewBuilder func firstClickCounts() -> some View {
        if #available(macOS 15.0, *) { allowsWindowActivationEvents(true) } else { self }
    }
}

/// Later today, this evening, tomorrow, the weekend, next week; or back now.
/// Remind Me: the same quick times as Send Later, into Reminders.
struct RemindMenu: View {
    @Environment(MailStore.self) private var store
    let message: MessageSummary

    var body: some View {
        ForEach(SendLater.choices(), id: \.title) { c in
            Button(c.title.ui) {
                Task {
                    let failed = await MailReminders.add(message, due: c.date)
                    store.notice = failed ?? String(format: "Reminder set for %@.".ui, c.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                }
            }
        }
    }
}

struct SnoozeMenu: View {
    @Environment(MailStore.self) private var store
    let message: MessageSummary

    var body: some View {
        if store.snoozed[message.id] != nil {
            Button("Unsnooze") { store.unsnooze(message) }
            Divider()
        }
        ForEach(Self.choices(), id: \.title) { c in
            Button("\(c.title)  ·  \(c.date.formatted(.dateTime.weekday(.abbreviated).hour().minute()))") { store.snooze(message, until: c.date) }
        }
    }

    static func choices(now: Date = Date()) -> [(title: String, date: Date)] {
        let cal = Calendar.current
        func at(_ h: Int, _ d: Int) -> Date { cal.date(bySettingHour: h, minute: 0, second: 0, of: cal.date(byAdding: .day, value: d, to: now)!)! }
        var out: [(String, Date)] = [("Later today", now.addingTimeInterval(3 * 3600))]
        if cal.component(.hour, from: now) < 17 { out.append(("This evening", at(18, 0))) }
        out.append(("Tomorrow", at(8, 1)))
        let weekday = cal.component(.weekday, from: now)
        if weekday != 7 && weekday != 1 {
            out.append(("This weekend", cal.nextDate(after: now, matching: DateComponents(hour: 9, minute: 0, weekday: 7), matchingPolicy: .nextTime)!))
        }
        out.append(("Next week", cal.nextDate(after: now, matching: DateComponents(hour: 8, minute: 0, weekday: 2), matchingPolicy: .nextTime)!))
        return out.map { (title: $0.0, date: $0.1) }
    }
}

/// A line at the bottom when an action didn't go through; leaves by itself.
struct NoticeToast: View {
    @Environment(MailStore.self) private var store

    var body: some View {
        if let notice = store.notice {
            Text(notice)
                .font(size: 13)
                .foregroundStyle(Palette.ground)
                .padding(.horizontal, 16).frame(minHeight: 40)
                .background(Palette.ink, in: Capsule())
                .padding(.bottom, 72)
                .task(id: notice) {
                    // VoiceOver says it: a notice that only shows for 4 seconds is otherwise missed.
                    AccessibilityNotification.Announcement(notice).post()
                    try? await Task.sleep(for: .seconds(4))
                    store.notice = nil
                }
        }
    }
}


/// Green when the provider verified the sender; amber, with why, when it
/// couldn't; nothing when it didn't say (Search's two colours).
/// S/MIME, said plainly: signed and checked, signed but not trusted here, changed after signing, encrypted.
struct SMIMEBadge: View {
    let smime: SMIME

    var body: some View {
        Label(title, systemImage: icon)
            .font(size: 11.5, weight: .medium)
            .foregroundStyle(color)
            .padding(.horizontal, 10).frame(height: 24)
            .background(color.opacity(0.1), in: Capsule())
            .help(help)
    }

    private var title: String {
        switch (smime.kind, smime.check) {
        case (.encrypted, .noKey): "Encrypted".ui
        case (.encrypted, _): smime.check == .valid ? "Encrypted · Signed".ui : "Encrypted".ui
        case (_, .valid): "Signed".ui
        case (_, .untrusted): "Signed · not trusted".ui
        default: "Signature broken".ui
        }
    }
    private var icon: String {
        smime.kind == .encrypted ? "lock.fill" : smime.check == .valid ? "signature" : smime.check == .untrusted ? "signature" : "exclamationmark.triangle"
    }
    private var color: Color {
        switch smime.check {
        case .valid: Palette.safe
        case .broken: Palette.unsafe
        default: Palette.muted
        }
    }
    private var help: String {
        let who = smime.signer ?? "?"
        switch (smime.kind, smime.check) {
        case (.encrypted, .noKey): return "Encrypted with S/MIME for a certificate that isn't on this Mac. Add yours to Keychain Access to read it.".ui
        case (.encrypted, _): return String(format: "Encrypted with S/MIME and opened with your certificate on this Mac. It isn't kept on disk.".ui) + (smime.check == .valid ? " " + String(format: "Signed by %@.".ui, who) : "")
        case (_, .valid): return String(format: "Signed by %@ with S/MIME: the mail is as they sent it, and their certificate is trusted on this Mac.".ui, who)
        case (_, .untrusted): return String(format: "Signed by %@ and unchanged since, but this Mac doesn't trust the certificate (made by themselves, expired, or for another address).".ui, who)
        default: return "This mail was changed after it was signed, or its signature is damaged. Don't trust what it says.".ui
        }
    }
}

struct TrustBadge: View {
    let auth: MailAuth.Result
    /// The domain that was checked: a pass proves only that this domain sent it.
    let domain: String
    @State private var showing = false

    var body: some View {
        switch auth.verdict {
        case .verified:
            Label("Verified", systemImage: "checkmark.shield")
                .font(size: 11.5, weight: .medium)
                .foregroundStyle(Palette.safe)
                .padding(.horizontal, 10).frame(height: 24)
                .background(Palette.wash, in: Capsule())
                .help(String(format: "Your provider checked that this mail really comes from %@ (DMARC, DKIM, SPF). That says who sent it, not that they're who they claim to be.".ui, domain))
        case .suspicious:
            Button { showing.toggle() } label: {
                Label("Look twice", systemImage: "exclamationmark.triangle")
                    .font(size: 11.5, weight: .medium)
                    .foregroundStyle(Palette.unsafe)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Palette.unsafe.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your provider couldn't verify the sender").font(size: 13, weight: .semibold)
                    ForEach(auth.reasons, id: \.self) { Text("• " + $0).font(size: 12) }
                    Text("Don't click links or open attachments unless you expected this mail.")
                        .font(size: 12).foregroundStyle(.secondary)
                }
                .padding(16).frame(width: 320)
            }
        case nil:
            EmptyView()
        }
    }
}

/// Plain text, with the quote of the answered mail folded away when the
/// conversation shows it anyway.
struct PlainBody: View {
    let text: String
    let stripQuotes: Bool
    @State private var showQuote = false

    var body: some View {
        let stripped = Quotes.strip(text)
        let folded = stripQuotes && stripped.hidden && !showQuote
        VStack(alignment: .leading, spacing: 10) {
            Text(text.isEmpty ? "This message has no text." : (folded ? stripped.text : text))
                .font(size: 14)
                .lineSpacing(5)
                .textSelection(.enabled)
            if stripQuotes && stripped.hidden {
                Button(showQuote ? "Hide quoted text" : "Quoted text hidden · it's below") { showQuote.toggle() }
                    .buttonStyle(.plain)
                    .font(size: 11.5).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Palette.wash, in: Capsule())
            }
        }
    }
}

/// The rest of the conversation, newest first: the closest one with two
/// lines, older ones a line each, any of them opened in place.
struct Conversation: View {
    @Environment(MailStore.self) private var store
    let messages: [MessageSummary]
    @State private var open: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Text("In this conversation · \(messages.count)").font(size: 11.5).foregroundStyle(Palette.muted)
                Rectangle().fill(Palette.hairline).frame(height: 1)
            }
            .padding(.top, 12).padding(.bottom, 6)
            ForEach(Array(messages.enumerated()), id: \.element.id) { index, m in
                let expanded = open.contains(m.id)
                Button {
                    if expanded { open.remove(m.id) } else {
                        open.insert(m.id)
                        Task { await store.ensureBody(m) }
                    }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Avatar(person: m.from, size: index == 0 ? 28 : 22)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(m.from.email.lowercased() == m.accountID ? "You" : m.from.display).font(size: 12.5, weight: .semibold)
                                if !expanded && index > 0 {
                                    Text(m.subject).font(size: 12.5).foregroundStyle(Palette.muted).lineLimit(1)
                                }
                                Spacer()
                                Text(MessageRow.time(m.date)).font(size: 11.5).foregroundStyle(Palette.muted)
                            }
                            if expanded {
                                if let body = store.bodies[m.id] {
                                    Text(Quotes.strip(body.text).text.isEmpty ? body.text : Quotes.strip(body.text).text)
                                        .font(size: 13.5).lineSpacing(4)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                            } else if index == 0 {
                                Text(m.subject).font(size: 13).foregroundStyle(Palette.muted).lineLimit(2)
                            }
                        }
                    }
                    .padding(.vertical, index == 0 || expanded ? 10 : 6)
                    .padding(.horizontal, 10)
                    .background(expanded ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? "Folds this message" : "Opens this message here")
            }
        }
    }
}


extension Notification.Name {
    static let showAttachments = Notification.Name("InboxShowAttachments")
    static let showAddresses = Notification.Name("InboxShowAddresses")
}

/// The sender's name; a click shows their card.
struct SenderName: View {
    let message: MessageSummary
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Text(message.from.display).font(size: 13, weight: .semibold)
        }
        .buttonStyle(.plain)
        .help("About \(message.from.display)")
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            SenderCard(person: message.from, account: message.accountID, shown: $shown)
        }
    }
}

/// "To quick-fox-12@icloud.com": the address of yours this came to; an
/// alias gets the Hide My Email mark, and a click lists its mail.
struct ReceivedAt: View {
    @Environment(MailStore.self) private var store
    let message: MessageSummary

    var body: some View {
        let me = store.account(message.accountID)?.email ?? ""
        if let at = Leaks.receivedAt(message, me: me) {
            let alias = at != me.lowercased() && Leaks.isRelay(at)
            Button { store.filter = "to:\(at)" } label: {
                HStack(spacing: 4) {
                    if alias { Image(systemName: "eye.slash").font(size: 10).accessibilityLabel("Hide My Email address") }
                    Text("To \(at)")
                }
                .font(size: 12).foregroundStyle(Palette.muted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(alias ? "Sent to this Hide My Email address. Click to see all its mail." : "Click to see all mail sent to this address.")
            .contextMenu {
                Button("Copy Address") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(at, forType: .string) }
                Button("Show All Mail to This Address") { store.filter = "to:\(at)" }
            }
        }
    }
}

/// Leave a mailing list; asks first and says how it will happen.
struct UnsubscribeButton: View {
    @Environment(MailStore.self) private var store
    let message: MessageSummary
    let how: Unsubscribe
    @State private var asking = false

    var body: some View {
        if let when = store.unsubscribed[message.from.email.lowercased()] {
            Label("Unsubscribed", systemImage: "checkmark")
                .font(size: 11.5).foregroundStyle(Palette.muted)
                .padding(.horizontal, 10).frame(height: 24)
                .help("You left this list on \(when.formatted(date: .abbreviated, time: .omitted)). Lists may take a few days.")
        } else {
            Button("Unsubscribe") { asking = true }
                .buttonStyle(.plain)
                .font(size: 11.5, weight: .medium)
                .padding(.horizontal, 10).frame(height: 24)
                .background(Palette.wash, in: Capsule())
                .confirmationDialog("Unsubscribe from \(message.from.display)?", isPresented: $asking) {
                    Button("Unsubscribe") { store.unsubscribe(message) }
                } message: {
                    Text(how.oneClick != nil ? "Inbox tells \(how.oneClick?.host ?? "the sender") you want no more mail: one request, no page opens."
                         : how.mail != nil ? "Inbox sends a short unsubscribe mail, through the Outbox."
                         : "Opens the sender's unsubscribe page in your browser.")
                }
        }
    }
}

/// "This mail may not be from who it says": each sign in a sentence.
struct PhishingCard: View {
    @Environment(MailStore.self) private var store
    let signs: [String]
    var sender: String = ""
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("This mail may not be from who it says", systemImage: "exclamationmark.triangle.fill")
                .font(size: 13, weight: .semibold).foregroundStyle(Palette.unsafe)
            ForEach(signs, id: \.self) { Text("• " + $0).font(size: 12).fixedSize(horizontal: false, vertical: true) }
            HStack(alignment: .firstTextBaseline) {
                Text("Don't enter passwords or payment details from its links. If in doubt, open the site yourself.")
                    .font(size: 11.5).foregroundStyle(Palette.muted)
                Spacer(minLength: 8)
                if !sender.isEmpty {
                    Button("It's Genuine…") { confirming = true }.controlSize(.small)
                }
            }
        }
        .confirmationDialog(String(format: "Trust mail from %@?".ui, sender), isPresented: $confirming) {
            Button("Trust This Sender") { store.trust(sender) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Inbox won't warn about this address again. Only do this if you know the sender really writes from it.")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.unsafe.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.unsafe.opacity(0.25)))
        .accessibilityElement(children: .combine)
    }
}

/// The list's scroller without its track: only the thumb, also while hovered.
final class TracklessScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    /// Put inside a ScrollView's content: swaps that scroll view's vertical scroller.
    struct Install: NSViewRepresentable {
        func makeNSView(context: Context) -> Probe { Probe() }
        func updateNSView(_ view: Probe, context: Context) {}
    }

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let scroll = enclosingScrollView, !(scroll.verticalScroller is TracklessScroller) else { return }
            let scroller = TracklessScroller()
            scroller.scrollerStyle = scroll.scrollerStyle
            scroll.verticalScroller = scroller
        }
    }
}


/// Hands `store.composing` on to a window of its own (as Apple Mail), so the inbox stays usable.
struct OpensComposeWindows: ViewModifier {
    @Environment(MailStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onChange(of: store.composing?.id) { _, id in
            guard id != nil, let request = store.composing else { return }
            store.composeWindows[request.id] = request
            store.composing = nil
            openWindow(id: "compose", value: request.id)
        }
    }
}

/// One attachment in the reader: click previews, right-click has Save; a download glyph shows on hover.
private struct AttachmentChip: View {
    @Environment(MailStore.self) private var store
    let name: String
    let message: MessageSummary
    let count: Int
    @State private var hovering = false

    var body: some View {
        let m = message
        // Click: Quick Look. ⌥-click: its own app.
        Button { store.openAttachment(name, of: m, NSEvent.modifierFlags.contains(.option) ? .open : .preview) } label: {
            Label(name, systemImage: AttachmentsSheet.icon(name))
                .font(size: 12.5)
                .padding(.horizontal, 12).frame(minHeight: 30).fixedSize(horizontal: false, vertical: true)
                .overlay(Capsule().strokeBorder(Palette.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(String(format: "Preview %@; ⌥-click opens it in its app".ui, name))
        .overlay(alignment: .trailing) {
            Button { store.saveAttachment(name, of: m) } label: {
                Image(systemName: "arrow.down.circle").font(size: 14).foregroundStyle(Palette.muted)
                    .background(Palette.ground, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .opacity(hovering ? 1 : 0).allowsHitTesting(hovering)
            .help(String(format: "Save %@ to your Mac".ui, name))
            .accessibilityLabel(String(format: "Save %@ to your Mac".ui, name))
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Quick Look") { store.openAttachment(name, of: m) }
            Button("Open in Its App") { store.openAttachment(name, of: m, .open) }
            Button("Show in Finder") { store.openAttachment(name, of: m, .reveal) }
            Divider()
            Button("Save…") { store.saveAttachment(name, of: m) }
            if count > 1, let names = store.bodies[m.id]?.attachments {
                Button("Save All…") { store.saveAllAttachments(of: m, names: names) }
            }
            if name.lowercased().hasSuffix(".pdf") {
                Divider()
                Button("Sign and Reply…") { store.sign(name, of: m) }
            }
        }
    }
}
