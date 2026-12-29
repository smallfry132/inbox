import SwiftUI
import BackgroundTasks
import InboxCore

@main
struct InboxPhoneApp: App {
    @State private var calendar = PhoneCalendar()
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var delegate
    @State private var store = PhoneStore()
    @Environment(\.scenePhase) private var phase
    nonisolated static let refreshTask = "io.github.smallfry132.inbox.refresh"

    /// Settings › Look: system, light or dark.
    @AppStorage("appearance") private var appearance = "system"
    var body: some Scene {
        WindowGroup {
            // The theme's ink on buttons and links: no system blue.
            RootView().environment(store).environment(calendar).tint(Ink.ink)
                .background(Ink.ground)
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                // The windows too: a sheet already open (Settings itself, where this is changed) didn't follow
                // preferredColorScheme, only the inbox behind it did.
                .onChange(of: appearance, initial: true) { _, now in
                    let style: UIUserInterfaceStyle = now == "light" ? .light : now == "dark" ? .dark : .unspecified
                    // Each open sheet's own controller as well, once SwiftUI has done its part: a sheet keeps
                    // the style it was given when it opened (dark stayed dark after a change to light).
                    DispatchQueue.main.async {
                        for scene in UIApplication.shared.connectedScenes {
                            for window in (scene as? UIWindowScene)?.windows ?? [] {
                                window.overrideUserInterfaceStyle = style
                                var shown = window.rootViewController?.presentedViewController
                                while let sheet = shown {
                                    sheet.overrideUserInterfaceStyle = style
                                    shown = sheet.presentedViewController
                                }
                            }
                        }
                    }
                }
                // The widgets and the Watch follow the inbox.
                .onAppear { GlanceLink.shared.calendar = calendar; GlanceLink.shared.publish() }
                .onChange(of: store.messages) { GlanceLink.shared.publish() }
        }
        .onChange(of: phase) { _, now in
            if now == .background { Self.scheduleRefresh(next: store.nextScheduled); GlanceLink.shared.publishNow() }
        }
        // i4 · "When iPhone allows": iOS wakes Inbox now and then, it checks and notifies.
        .backgroundTask(.appRefresh(Self.refreshTask)) {
            Self.scheduleRefresh(next: await store.nextScheduled)
            await store.sendDue()
            await store.refresh()
            await GlanceLink.shared.publishNow()
        }
    }

    /// Asks iOS to wake Inbox in about 15 minutes, or when the next scheduled mail is due if
    /// that's sooner; iOS decides when, by how often it's opened.
    nonisolated static func scheduleRefresh(next: Date? = nil) {
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = min(Date().addingTimeInterval(15 * 60), max(next ?? .distantFuture, Date()))
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// The app's own translations, the same files as the Mac's.
extension String {
    var ui: String { Bundle.main.localizedString(forKey: self, value: nil, table: nil) }
}

struct RootView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var adding = false
    @State private var path: [String] = []

    var body: some View {
        Group {
            if store.accounts.isEmpty {
                Welcome { adding = true }
            } else if UIDevice.current.userInterfaceIdiom == .pad, sizeClass == .regular {
                IPadRoot()
            } else {
                // The iPhone: the place in view, the menu beside it (PhoneShell), not inside it:
                // switching places under an overlay left the menu's closing stuck.
                ZStack {
                    Group {
                        switch store.place {
                        case .mail: NavigationStack(path: $path) { MailList() }
                        case .calendar: CalendarTab(bar: true)
                        case .codes: CodesTab(bar: true)
                        }
                    }
                    // One bar for every place, so its glass morphs between them; away while a
                    // mail or an event is open, or mails are being chosen.
                    .safeAreaInset(edge: .bottom) {
                        let open = store.place == .mail ? !path.isEmpty : store.place == .calendar ? !store.calendarPath.isEmpty : false
                        // Goes and comes back with the push and pop, rather than popping in at the end.
                        VStack {
                            if !open, !store.selecting {
                                PhoneBar().transition(Motion.reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .animation(Motion.or(Motion.nav), value: open || store.selecting)
                    }
                    SideMenu()
                }
                // A swipe in from the left edge opens the menu, at a place's root (inside a mail or an event
                // that edge is iOS's back swipe). It goes before a mail row's own swipe, which used to catch it.
                .gesture(EdgeOpen(enabled: !store.menuOpen && !store.selecting
                                  && (store.place == .mail ? path.isEmpty : store.place == .calendar ? store.calendarPath.isEmpty : true)) {
                    withAnimation(Motion.or(Motion.nav)) { store.menuOpen = true }
                })
                .onAppear { KeyboardDismisser.install() }
                    // `-demo -open`: straight to the first mail, for screenshots.
                    // `-open 3`: the fourth mail; `-open` alone the first.
                    .onAppear {
                        let args = ProcessInfo.processInfo.arguments
                        guard let i = args.firstIndex(of: "-open") else { return }
                        let n = args.indices.contains(i + 1) ? Int(args[i + 1]) ?? 0 : 0
                        if store.visible.indices.contains(n) { path = [store.visible[n].id] }
                        // `-compose`: a reply to it, for a screenshot of the compose sheet.
                        if args.contains("-compose"), store.visible.indices.contains(n) { store.reply(store.visible[n], all: false) }
                    }
            }
        }
        .sheet(isPresented: $adding) { AddAccountView() }
        .sheet(item: Binding(get: { store.sheet }, set: { store.sheet = $0 })) { sheet in
            switch sheet {
            case .settings: AccountsView()
            case .folders: FoldersView()
            case .attachments: AttachmentsView()
            case .addresses: AddressesView()
            case .zones: ZonesView()
            }
        }
        .sheet(item: Binding(get: { store.composing }, set: { store.composing = $0 })) { ComposeView(start: $0) }
        .overlay(alignment: .top) { NoticeBanner() }
        // From a widget or Control Center: inbox://open?id=…, inbox://compose, inbox://codes.
        .onOpenURL { url in
            guard url.scheme == "inbox" else { return }
            switch url.host() {
            case "open", "message": store.opening = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
            case "compose": store.newMail()
            case "codes": store.showCodes = true
            case "calendar": store.place = .calendar
            default: break
            }
        }
        // On the iPad's own layout, IPadRoot goes there.
        .onChange(of: store.showCodes) { _, now in
            if now, UIDevice.current.userInterfaceIdiom != .pad || sizeClass != .regular { store.place = .codes; store.showCodes = false }
        }
        // A notification tapped: its mail.
        .onChange(of: store.opening) { _, id in
            guard let id else { return }
            store.place = .mail
            path = [id]
            store.opening = nil
        }
        // While Inbox is open: a look every minute (iOS allows no lasting connection in the background).
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                store.wakeSnoozed()
                if UIApplication.shared.applicationState == .active { await store.refresh() }
            }
        }
        .overlay(alignment: .bottom) {
            ZStack(alignment: .bottom) { UndoToast(); RemovalToast() }
                .animation(Motion.or(Motion.nav), value: store.removal?.id)
        }
        // Archive, Trash, star, read, snooze, send, undo: the store says which (PhoneStore.buzz).
        .sensoryFeedback(trigger: store.haptic) { _, now in now?.feedback }
    }
}

/// i13 · First run: what Inbox promises, then one button.
struct Welcome: View {
    var add: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "tray")
                    .font(.ui(size: 42, weight: .light)).foregroundStyle(Ink.ink)
                    .frame(width: 104, height: 104)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(.top, 48)
                VStack(spacing: 6) {
                    Text("Inbox").font(.ui(size: 32, weight: .bold))
                    Text("Your mail, on your devices. No server of ours in between.".ui)
                        .font(.ui(size: 17)).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                }
                VStack(spacing: 0) {
                    promise("key", "Passwords stay in your keychain".ui, "App passwords, never your real one. Only Inbox can read them.".ui)
                    Divider().overlay(Ink.hairline).padding(.leading, 52)
                    promise("eye.slash", "Senders can't watch you read".ui, "Tracking pixels blocked, remote images off until you say so.".ui)
                    Divider().overlay(Ink.hairline).padding(.leading, 52)
                    promise("person.crop.circle.badge.xmark", "No account to create".ui, "Your mail goes from your provider to this iPhone and nowhere else.".ui)
                }
                .background(Ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                PrimaryButton(title: "Add your mail".ui, height: 54, action: add)
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .background(Ink.ground)
    }

    private func promise(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.ui(size: 17)).foregroundStyle(Ink.ink).frame(width: 24).padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.ui(size: 16, weight: .semibold))
                Text(detail).font(.ui(size: 14)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }
}
