import SwiftUI
import InboxCore

/// The iPhone's frame around Mail and Calendar: a menu at the top left (inboxes, folders, codes,
/// calendars, Settings at the bottom), and one glass bar at the bottom in thumb reach: Inbox and
/// Calendar in the left corner, the screen's own control in the middle (search, Week/Month), its
/// main action on the right (new mail, new event).
enum PhonePlace: Hashable { case mail, calendar, codes }

/// The sheets the menu opens, shown from the root so the menu can close behind them.
enum PhoneSheet: String, Identifiable { case settings, folders, attachments, addresses, zones; var id: String { rawValue } }

/// The menu button every screen puts at the top left.
struct MenuButton: View {
    @Environment(PhoneStore.self) private var store
    var body: some View {
        Button { withAnimation(Motion.or(Motion.nav)) { store.menuOpen = true } } label: {
            Label("Menu".ui, systemImage: "line.3.horizontal")
        }
    }
}

struct PhoneBar: View {
    @Environment(PhoneStore.self) private var store
    /// Settings › Left-handed: write (the main action) on the left, the place switch on the right.
    @AppStorage("leftHanded") private var leftHanded = false
    /// The account just swiped to, named in the bar for a moment.
    @State private var flash: (name: String, color: Color?)?

    var body: some View {
        @Bindable var store = store
        // Spacing 0: the search's glass, stretched by a sideways swipe, never reaches out to merge with the
        // round buttons beside it (at 10 it did); places still morph, as nothing blends at rest anyway.
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 10) {
                if leftHanded { action } else { PlaceSwitch() }
                Group {
                    switch store.place {
                    case .mail:
                        // Swiped sideways: the next or previous account, in the chips' order (the chips stay the accessible way).
                        SearchField(text: $store.query, prompt: "Search".ui, unreadOnly: $store.unreadOnly,
                                    swipe: store.accounts.count > 1 ? { switchAccount($0) } : nil,
                                    flash: flash, flashFromTrailing: store.accountStep > 0)
                            .task(id: flash?.name) {
                                guard flash != nil else { return }
                                try? await Task.sleep(for: .seconds(1.4))
                                if !Task.isCancelled { withAnimation(Motion.fade) { flash = nil } }
                            }
                    case .calendar: SearchField(text: $store.calendarQuery, prompt: "Search events".ui)
                    case .codes: Color.clear.frame(height: 1)
                    }
                }
                .frame(maxWidth: .infinity)
                if leftHanded { PlaceSwitch() } else { action }
            }
        }
        .sensoryFeedback(.selection, trigger: store.selectedAccount)
        .padding(.horizontal, 14).padding(.bottom, 4)
        // The whole strip takes its taps: one just beside a button went through to the mail row behind it
        // (its picture, which starts choosing). From a little above the buttons down to the screen's edge.
        .background {
            Color.clear.contentShape(Rectangle()).padding(.top, -10).ignoresSafeArea(edges: .bottom)
                .onTapGesture {}
                .accessibilityHidden(true)
        }
        // What scrolls under the bar blurs away toward the bottom edge, as iOS does under its bars.
        .background(alignment: .bottom) {
            // Strong enough that rows under the search don't read through it as text.
            Rectangle().fill(.ultraThinMaterial)
                .opacity(0.85)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.6), .init(color: .black, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(height: 96)
                .padding(.bottom, -40)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }

    /// The screen's main action: write, or a new event.
    @ViewBuilder private var action: some View {
        if store.place != .codes {
            BarButton(title: store.place == .mail ? "New Message".ui : "New Event".ui,
                      icon: store.place == .mail ? "square.and.pencil" : "plus") {
                if store.place == .mail { store.newMail() } else { store.addingEvent = true }
            }
        }
    }

    /// One step along All, then each account (the chips' order); no wrap at the ends.
    private func switchAccount(_ step: Int) {
        let ids: [String?] = [nil] + store.accounts.map(\.id)
        guard let i = ids.firstIndex(of: store.selectedAccount), ids.indices.contains(i + step) else { return }
        let id = ids[i + step]
        store.show(account: id)
        let account = id.flatMap { id in store.accounts.first { $0.id == id } }
        withAnimation(Motion.or(Motion.nav)) {
            flash = (account.map(store.name(of:)) ?? "All inboxes".ui, account.map { store.accountColor($0.id) })
        }
    }
}

/// Mail and Calendar in one button: it shows the other place and goes there. From Mail, a
/// calendar page with today's date; from Calendar, the inbox with what's unread.
struct PlaceSwitch: View {
    @Environment(PhoneStore.self) private var store

    var body: some View {
        // From Codes it goes back to the inbox (shown as the tray), not on to Calendar.
        let toCalendar = store.place == .mail
        let unread = store.inboxUnread.count
        Button { withAnimation(Motion.or(Motion.nav)) { store.place = toCalendar ? .calendar : .mail } } label: {
            ZStack {
                if toCalendar {
                    VStack(spacing: -2) {
                        Text(Date().formatted(.dateTime.weekday(.abbreviated)).uppercased())
                            .font(.ui(size: 9, weight: .bold)).foregroundStyle(Ink.accent)
                        Text(Date().formatted(.dateTime.day())).font(.ui(size: 20, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Ink.ink)
                    }
                    .transition(.blurReplace)
                } else {
                    Image(systemName: "tray").font(.ui(size: 19, weight: .medium)).foregroundStyle(Ink.ink)
                        .overlay(alignment: .topTrailing) {
                            if unread > 0 {
                                Text("\(min(unread, 99))").font(.ui(size: 10, weight: .bold).monospacedDigit())
                                    .foregroundStyle(Ink.onInk).padding(.horizontal, 4)
                                    .frame(minWidth: 16, minHeight: 16).background(Ink.ink, in: Capsule())
                                    .offset(x: 10, y: -8)
                            }
                        }
                        .transition(.blurReplace)
                }
            }
            .frame(width: BarButton.side, height: BarButton.side).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(toCalendar ? "Calendar".ui : String(format: "Inbox, %lld unread".ui, unread))
    }
}

/// A round glass button for a bar's right end.
struct BarButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    /// 50 points, grown with the text size (as far as the bar has room) so the larger icons still fit.
    @MainActor static var side: CGFloat { min(TextSize.shared.points(50), 68) }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.ui(size: 19, weight: .medium)).foregroundStyle(Ink.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Self.side, height: Self.side).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(title)
    }
}

/// The bar's middle: search, in the bar itself (mail, or the calendar's events).
struct SearchField: View {
    @Binding var text: String
    let prompt: String
    /// The mail's unread filter, at the field's end as on the Mac: green while only unread mail shows.
    var unreadOnly: Binding<Bool>? = nil
    /// A sideways swipe on the field: +1 to the left (next), -1 to the right.
    var swipe: ((Int) -> Void)? = nil
    /// The account just swiped to: shown in the field for a moment in place of the prompt, its colour dot
    /// and name sliding in from the side the swipe came from (as the list does above).
    var flash: (name: String, color: Color?)? = nil
    var flashFromTrailing = true
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
            ZStack(alignment: .leading) {
                TextField(prompt, text: $text).focused($focused).submitLabel(.search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    // The swipe has no VoiceOver form of its own: its two steps as actions on the field.
                    .accessibilityActions {
                        if let swipe {
                            Button("Next account".ui) { swipe(1) }
                            Button("Previous account".ui) { swipe(-1) }
                        }
                    }
                    .opacity(flash == nil ? 1 : 0)
                if let flash {
                    HStack(spacing: 8) {
                        if let color = flash.color { Circle().fill(color).frame(width: 9, height: 9) }
                        Text(flash.name).font(.ui(size: 16, weight: .semibold)).foregroundStyle(Ink.ink).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.asymmetric(insertion: Motion.reduced ? .opacity : .move(edge: flashFromTrailing ? .trailing : .leading).combined(with: .opacity),
                                            removal: .opacity))
                    .id(flash.name)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)   // VoiceOver hears the new title instead
                }
            }
            .clipped()
            if !text.isEmpty {
                Button { text = ""; focused = false } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search".ui)
            }
            if let unreadOnly {
                Button { withAnimation(Motion.or(Motion.nav)) { unreadOnly.wrappedValue.toggle() } } label: {
                    Image(systemName: unreadOnly.wrappedValue ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.ui(size: 20))
                        .foregroundStyle(unreadOnly.wrappedValue ? Ink.accent : Ink.muted)
                        .frame(width: 32, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Unread Only".ui)
                .accessibilityValue(unreadOnly.wrappedValue ? "On".ui : "Off".ui)
            }
        }
        .font(.ui(size: 16))
        .padding(.horizontal, 14).frame(height: BarButton.side)
        .contentShape(Capsule())
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { g in
            // Not while typing: a drag there moves the cursor. Clearly sideways, so a sloppy tap doesn't switch.
            let dx = g.translation.width
            guard let swipe, !focused, abs(dx) > 40, abs(dx) > abs(g.translation.height) * 2 else { return }
            swipe(dx < 0 ? 1 : -1)
        })
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}

/// The menu from the top left: your inboxes, then Folders and Codes;
/// Settings at the bottom left, your addresses and Attachments at the bottom right.
struct SideMenu: View {
    @Environment(PhoneStore.self) private var store
    @Environment(PhoneCalendar.self) private var calendar
    /// Pictures you chose for accounts (Settings › the account › Icon), read when the menu opens.
    @State private var icons: [String: UIImage] = [:]

    var body: some View {
        ZStack(alignment: .leading) {
            if store.menuOpen {
                Color.black.opacity(0.35).ignoresSafeArea()
                    .onTapGesture { close() }
                    .transition(.opacity)
                    .accessibilityLabel("Close menu".ui).accessibilityAddTraits(.isButton)
                    .zIndex(0)
                // Explicit order: while both leave, the dimming was drawn over the panel for a frame (a grey flash).
                panel.transition(Motion.reduced ? .opacity : .move(edge: .leading)).zIndex(1)
            }
        }
        .animation(Motion.or(Motion.nav), value: store.menuOpen)
        .onChange(of: store.menuOpen, initial: true) { _, open in
            guard open else { return }
            icons = Dictionary(uniqueKeysWithValues: store.accounts.compactMap { a in
                AccountIcons.data(a.id).flatMap(UIImage.init(data:)).map { (a.id, $0) }
            })
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Inbox").font(.ui(size: 30, weight: .bold)).padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row("All inboxes".ui, icon: "tray.2", count: unread(nil), on: store.place == .mail && store.selectedAccount == nil) {
                        store.show(account: nil); go(.mail)
                    }
                    ForEach(store.accounts) { a in
                        row(store.accountNames[a.id] ?? a.email, mark: a.provider.mark, picture: icons[a.id], count: unread(a.id), on: store.place == .mail && store.selectedAccount == a.id) {
                            store.show(account: a.id); go(.mail)
                        }
                    }
                    Divider().overlay(Ink.hairline).padding(.vertical, 8).padding(.horizontal, 12)
                    row("Folders".ui, icon: "folder") { open(.folders) }
                    row("Codes".ui, icon: "number", on: store.place == .codes) { go(.codes) }
                }
                .padding(.horizontal, 8)
            }
            Spacer(minLength: 0)
            // Settings: a glass gear in the bottom left corner; your addresses and every attachment, in the right one.
            HStack(spacing: 10) {
                BarButton(title: "Settings".ui, icon: "gearshape") { open(.settings) }
                Spacer()
                BarButton(title: "Addresses".ui, icon: "at") { open(.addresses) }
                BarButton(title: "Attachments".ui, icon: "paperclip") { open(.attachments) }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Ink.ground.ignoresSafeArea())
        .overlay(alignment: .trailing) { Rectangle().fill(Ink.hairline).frame(width: 1).ignoresSafeArea() }
        .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.width < -40 { close() } })
    }

    private func unread(_ account: String?) -> Int {
        store.inboxUnread.filter { account == nil || $0.accountID == account }.count
    }

    private func row(_ title: String, icon: String? = nil, mark: String? = nil, picture: UIImage? = nil, count: Int = 0, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Group {
                    if let icon { Image(systemName: icon).font(.ui(size: 17)) }
                    else if let picture {
                        Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill).frame(width: 26, height: 26)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    else if let mark {
                        Text(mark).font(.ui(size: 12, weight: .bold)).foregroundStyle(Ink.muted)
                            .frame(width: 26, height: 26).background(Ink.chip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .frame(width: 28)
                Text(title).font(.ui(size: 17)).lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 { Text("\(count)").font(.ui(size: 15).monospacedDigit()).foregroundStyle(Ink.muted) }
            }
            .foregroundStyle(Ink.ink)
            .padding(.horizontal, 12).frame(height: 46)
            .background(on ? Ink.chip : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The menu closes first, then the place changes.
    private func go(_ place: PhonePlace) {
        close()
        // Cross-faded as the bar's switch does, not cut in behind the closing menu.
        DispatchQueue.main.async { withAnimation(Motion.or(Motion.nav)) { store.place = place } }
    }
    /// The menu slides away, then the sheet comes up: presented in the same moment, the menu froze open under it.
    private func open(_ sheet: PhoneSheet) { close(); DispatchQueue.main.async { store.sheet = sheet } }
    private func close() { withAnimation(Motion.or(Motion.nav)) { store.menuOpen = false } }
}

/// A tap anywhere but a text field puts the keyboard away (the search in the bar, mostly).
@MainActor
final class KeyboardDismisser: NSObject, UIGestureRecognizerDelegate {
    private static let shared = KeyboardDismisser()
    private static var installed = Set<ObjectIdentifier>()

    static func install() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for w in windows where !installed.contains(ObjectIdentifier(w)) {
            let tap = UITapGestureRecognizer(target: shared, action: #selector(dismiss(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = shared
            w.addGestureRecognizer(tap)
            installed.insert(ObjectIdentifier(w))
        }
    }

    @objc private func dismiss(_ g: UITapGestureRecognizer) { g.view?.endEditing(true) }

    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated {
            var v = touch.view
            while let view = v { if view is UITextField || view is UITextView { return false }; v = view.superview }
            return true
        }
    }

    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// A small press: 0.96 while held, back at once on release (glass buttons have their own).
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A pan in from the screen's left edge: UIKit's edge recognizer, so it starts only at the very edge, and
/// every other pan under the finger (a mail row's swipe actions, the list's scrolling) waits for it.
/// shortcut: assumes left-to-right, as MailSwipe does; mirror the edge if an RTL language comes.
struct EdgeOpen: UIGestureRecognizerRepresentable {
    var enabled: Bool
    var open: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let pan = UIScreenEdgePanGestureRecognizer()
        pan.edges = .left
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) { pan.isEnabled = enabled }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func handleUIGestureRecognizerAction(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        if pan.state == .began { open() }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
    }
}
