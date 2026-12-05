import SwiftUI
import InboxCore

@main
struct InboxPhoneApp: App {
    @State private var store = PhoneStore()

    var body: some Scene {
        WindowGroup {
            RootView().environment(store)
        }
    }
}

/// The app's own translations, the same files as the Mac's.
extension String {
    var ui: String { Bundle.main.localizedString(forKey: self, value: nil, table: nil) }
}

struct RootView: View {
    @Environment(PhoneStore.self) private var store
    @State private var adding = false

    var body: some View {
        Group {
            if store.accounts.isEmpty {
                Welcome { adding = true }
            } else {
                NavigationStack { MailList() }
            }
        }
        .sheet(isPresented: $adding) { AddAccountView() }
    }
}

struct Welcome: View {
    var add: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "tray").font(.system(size: 48, weight: .light)).foregroundStyle(.secondary)
            Text("Inbox").font(.largeTitle.bold())
            Text("Clean, fast, open source mail. No server of ours: your mail goes from your provider to this phone and nowhere else.".ui)
                .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal, 32)
            Spacer()
            Button(action: add) {
                Text("Add an account".ui).font(.headline).frame(maxWidth: .infinity).frame(minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 24).padding(.bottom, 24)
        }
    }
}
