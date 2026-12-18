import SwiftUI
import AppKit
import InboxCore

/// Sign-in codes around the notch: a borderless panel one level above the
/// menu bar, drawn as the notch grown sideways (folded) or downwards (open,
/// on hover). On a Mac without a notch, a pill in the middle of the menu
/// bar. Same idea as vorssaint-utils' island, written here: theirs is GPL.
@MainActor @Observable
final class Island {
    static let shared = Island()

    struct Item: Equatable {
        var messageID: String
        var sender: String
        var account: String
        var mark: String
        var code: String
    }

    private(set) var item: Item?
    var open = false
    var copied = false
    private(set) var geometry = IslandGeometry(screen: .zero, safeTop: 0, leftArea: nil, rightArea: nil)

    /// What the buttons do; the store sets these.
    var copy: (Item) -> Void = { _ in }
    var show: (Item) -> Void = { _ in }
    var delete: (Item) -> Void = { _ in }

    static let openHeight: CGFloat = 78
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func present(_ item: Item) {
        place()
        copied = false
        open = false
        withAnimation(Self.spring) { self.item = item }
        panel?.orderFrontRegardless()
        // The panel never takes focus, so VoiceOver is told a code came.
        AccessibilityNotification.Announcement(String(format: "Sign-in code from %@".ui, item.sender)).post()
        scheduleHide(after: 30)
    }

    func dismiss() {
        hideTask?.cancel()
        withAnimation(Self.spring) { item = nil; open = false }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if item == nil { panel?.orderOut(nil) }
        }
    }

    /// Stays while the pointer is on it; goes 30 s after it leaves.
    func hover(_ inside: Bool) {
        withAnimation(Self.spring) { open = inside && item != nil }
        if inside { hideTask?.cancel() } else if item != nil { scheduleHide(after: copied ? 1.5 : 30) }
    }

    func copyCode() {
        guard let item else { return }
        copy(item)
        copied = true
        scheduleHide(after: 1.5)
    }

    /// Types the code into the field the person is in. Without Accessibility permission it copies instead,
    /// and macOS asks for the permission (the next code then fills).
    func fillCode() {
        guard let item else { return }
        guard CodeTyper.allowed else {
            copyCode()
            CodeTyper.ask()
            return
        }
        dismiss()
        Task { await CodeTyper.type(item.code) }
    }

    private func scheduleHide(after seconds: Double) {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, !open { dismiss() }
        }
    }

    static var spring: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)
    }

    /// The screen with a notch if there is one, else the main one.
    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        geometry = IslandGeometry(screen: screen.frame, safeTop: screen.safeAreaInsets.top,
                                  leftArea: screen.auxiliaryTopLeftArea?.width, rightArea: screen.auxiliaryTopRightArea?.width)
        let frame = geometry.open(height: Self.openHeight)
        if panel == nil {
            let p = NotchPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            // Transparent parts let clicks through to the menu bar under it.
            p.contentView = NSHostingView(rootView: IslandView(island: self))
            panel = p
        }
        panel?.setFrame(frame, display: true)
    }
}

struct IslandView: View {
    let island: Island

    var body: some View {
        let g = island.geometry
        let width = island.open ? g.open(height: Island.openHeight).width : g.folded.width
        let height = island.open ? g.notch.height + Island.openHeight : g.notch.height
        let radius: CGFloat = island.open ? 20 : 12
        VStack(spacing: 0) {
            if let item = island.item {
                VStack(spacing: 0) {
                    // The notch's own band: the mark in the left ear, the code in the right.
                    HStack(spacing: 0) {
                        Text(item.mark)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 16, height: 16)
                            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .padding(.leading, 14)
                        Spacer()
                        if !island.open {
                            Text(item.code)
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.29, green: 0.87, blue: 0.50))
                                .padding(.trailing, 12)
                        }
                    }
                    .frame(height: g.notch.height)

                    if island.open {
                        VStack(spacing: 10) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(item.sender).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text("· \(item.account)").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                Spacer()
                                Text(item.code).font(.system(size: 22, weight: .semibold, design: .monospaced)).kerning(1)
                            }
                            HStack(spacing: 6) {
                                Button("Fill") { island.fillCode() }
                                    .buttonStyle(IslandButton(primary: true))
                                    .help(CodeTyper.allowed ? "Types the code into the field you're in".ui
                                          : "Types the code into the field you're in. Needs Inbox under Privacy & Security › Accessibility; until then it copies.".ui)
                                Button(island.copied ? "Copied" : "Copy") { island.copyCode() }
                                    .buttonStyle(IslandButton(primary: false))
                                Button("Open") { island.show(item); island.dismiss() }
                                    .buttonStyle(IslandButton(primary: false))
                                Button("Delete") { island.delete(item); island.dismiss() }
                                    .buttonStyle(IslandButton(primary: false))
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                        .transition(.opacity)
                    }
                }
                .frame(width: width, height: height, alignment: .top)
                .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous))
                .onHover { island.hover($0) }
                .transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(String(format: "Sign-in code from %@: %@".ui, item.sender, item.code))
                // Copy, Open and Delete show on hover only; for VoiceOver they're actions here.
                .accessibilityAction(named: "Fill Code") { island.fillCode() }
                .accessibilityAction(named: "Copy Code") { island.copyCode(); AccessibilityNotification.Announcement("Copied".ui).post() }
                .accessibilityAction(named: "Open") { island.show(item) }
                .accessibilityAction(named: "Delete") { island.delete(item) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct IslandButton: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: primary ? .semibold : .regular))
            .frame(maxWidth: primary ? .infinity : nil)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(primary ? Color.white : Color.white.opacity(0.14), in: Capsule())
            .foregroundStyle(primary ? Color.black : Color.white)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// macOS moves windows down out of the menu bar; this one belongs there.
final class NotchPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
}
