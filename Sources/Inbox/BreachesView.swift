import SwiftUI
import InboxCore

/// Addresses › Data leaks: per account, on request, which known leaks the address is in,
/// when, and what leaked. Asks first: the address goes to XposedOrNot for the check.
struct BreachesSection: View {
    @Environment(MailStore.self) private var store
    @State private var results: [String: [Breaches.Breach]] = [:]
    @State private var checking: Set<String> = []
    @State private var failed: [String: String] = [:]
    @State private var asking: String?
    @State private var open: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Data leaks").font(size: 13, weight: .semibold)
            Text("Whether an address appears in known data leaks, and what leaked with it. Checked only when you ask.".ui)
                .font(size: 12).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(store.accounts) { a in account(a.email) }
        }
        .padding(12)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .confirmationDialog(String(format: "Check %@ for data leaks?".ui, asking ?? ""), isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button("Check") { if let email = asking { check(email) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The address is sent to XposedOrNot, a free, open database of data leaks. Nothing else is sent, and Inbox keeps the answer only while this window is open.".ui)
        }
    }

    private func account(_ email: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(email).font(size: 12.5).lineLimit(1)
                Spacer()
                if checking.contains(email) {
                    ProgressView().controlSize(.small)
                } else if let found = results[email] {
                    Button {
                        if open.contains(email) { open.remove(email) } else { open.insert(email) }
                    } label: {
                        Text(found.isEmpty ? "In no known leak".ui : found.count == 1 ? "In 1 leak".ui : String(format: "In %lld leaks".ui, found.count))
                            .font(size: 12, weight: .medium)
                            .foregroundStyle(found.isEmpty ? Palette.safe : Palette.unsafe)
                    }
                    .buttonStyle(.plain).disabled(found.isEmpty)
                } else {
                    Button("Check") { asking = email }.controlSize(.small)
                }
            }
            if let error = failed[email] {
                Text(error).font(size: 11.5).foregroundStyle(Palette.unsafe)
            }
            if open.contains(email), let found = results[email], !found.isEmpty {
                // What to do, in so many words: the list alone leaves people guessing.
                if found.contains(where: \.passwords) {
                    Label("A password leaked: change it wherever you used it, and use a different one for each site.".ui, systemImage: "key")
                        .font(size: 11.5).foregroundStyle(Palette.unsafe).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("No password leaked: nothing to change. Deleting the account later doesn't take the data back.".ui, systemImage: "checkmark.circle")
                        .font(size: 11.5).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                Label("Expect mail that knows what leaked, like your name, and treat it as a scam until proven otherwise. Don't use a leaked birthday as a security answer.".ui, systemImage: "exclamationmark.bubble")
                    .font(size: 11.5).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(found) { b in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(b.name)\(b.year.isEmpty ? "" : " · " + b.year)\(b.domain.isEmpty ? "" : " · " + b.domain)")
                            .font(size: 12, weight: .medium)
                        Text(b.exposed.joined(separator: ", "))
                            .font(size: 11.5).foregroundStyle(b.passwords ? Palette.unsafe : Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .help(b.details)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func check(_ email: String) {
        guard let url = Breaches.url(for: email) else { return }
        checking.insert(email)
        failed[email] = nil
        Task {
            defer { checking.remove(email) }
            do {
                var request = URLRequest(url: url, timeoutInterval: 20)
                request.setValue("Inbox", forHTTPHeaderField: "User-Agent")
                let (data, _) = try await URLSession.shared.data(for: request)
                let found = try Breaches.parse(data)
                results[email] = found
                if !found.isEmpty { open.insert(email) }
            } catch {
                failed[email] = String(format: "Couldn't check: %@".ui, error.localizedDescription)
            }
        }
    }
}
