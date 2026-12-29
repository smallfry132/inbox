import SwiftUI
import InboxCore

/// Every address of yours that got mail, and the sites writing to it. A Hide My Email alias you gave one
/// site, written to by others: that site's list got out. The Mac's Addresses, from the side menu's bottom.
struct AddressesView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var reports: [Leaks.Report] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(reports) { r in
                        let warn = r.relay && r.others > 0
                        DisclosureGroup {
                            ForEach(r.sites, id: \.site) { s in
                                HStack {
                                    Text(s.site).font(.ui(size: 15))
                                    if s.site != r.firstSite, r.relay {
                                        Image(systemName: "exclamationmark.triangle").font(.ui(size: 12)).foregroundStyle(.red)
                                            .accessibilityLabel("Not the site you gave it to: possibly leaked".ui)
                                    }
                                    Spacer()
                                    Text(String(format: "%lld · since %@".ui, s.count, s.since.formatted(date: .abbreviated, time: .omitted)))
                                        .font(.ui(size: 13)).foregroundStyle(Ink.muted)
                                }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: r.relay ? "eye.slash" : "at").foregroundStyle(Ink.muted).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.address).font(.ui(size: 16)).foregroundStyle(Ink.ink).lineLimit(1)
                                    Text(String(format: "First: %@ · %lld mails".ui, r.firstSite, r.count))
                                        .font(.ui(size: 13)).foregroundStyle(Ink.muted).lineLimit(1)
                                    if r.others > 0 {
                                        Text(String(format: "%lld other sites".ui, r.others))
                                            .font(.ui(size: 13, weight: warn ? .semibold : .regular)).foregroundStyle(warn ? .red : Ink.muted)
                                    }
                                }
                            }
                        }
                        .listRowBackground(Ink.card)
                    }
                } footer: {
                    Text("Which address each mail came to, and who wrote to it. An alias you gave one site that others write to means that site shared or leaked it.".ui)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .overlay {
                if reports.isEmpty { Text("No mail kept yet.".ui).font(.ui(size: 15)).foregroundStyle(Ink.muted) }
            }
            .navigationTitle("Your addresses".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
            .onAppear { reports = Leaks.report(store.keptMessages) { id in store.account(id)?.email } }
        }
    }
}
