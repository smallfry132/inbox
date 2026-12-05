import SwiftUI
import InboxCore

/// Every address of yours that got mail, and the sites writing to it.
/// A Hide My Email alias you gave one site, written to by others: that
/// site's list got out.
struct AddressesSheet: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var open: Set<String> = []

    var body: some View {
        let reports = Leaks.report(store.messages) { store.account($0)?.email }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Your addresses").font(.system(size: 18, weight: .semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Which address each mail came to, and who wrote to it. An alias you gave one site that others write to means that site shared or leaked it. Counted from the \(store.messages.count) mails kept on this Mac.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(reports) { r in row(r) }
                    if reports.isEmpty {
                        Text("No mail kept yet.").font(.system(size: 13)).foregroundStyle(Palette.muted).padding(16)
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 560, height: 560)
    }

    private func row(_ r: Leaks.Report) -> some View {
        let shown = open.contains(r.address)
        let warn = r.relay && r.others > 0
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if shown { open.remove(r.address) } else { open.insert(r.address) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: r.relay ? "eye.slash" : "at").frame(width: 18).foregroundStyle(Palette.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.address).font(.system(size: 13)).lineLimit(1).textSelection(.enabled)
                        Text("First \(r.firstSite), \(r.firstSeen.formatted(date: .abbreviated, time: .omitted)) · \(r.count) mail\(r.count == 1 ? "" : "s")")
                            .font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    Spacer()
                    if r.others > 0 {
                        Text("\(r.others) other site\(r.others == 1 ? "" : "s")")
                            .font(.system(size: 11.5, weight: warn ? .semibold : .regular))
                            .foregroundStyle(warn ? Palette.unsafe : Palette.muted)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(shown ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(r.address), \(r.count) mails, \(r.others) other sites")
            if shown {
                ForEach(r.sites, id: \.site) { s in
                    HStack {
                        Text(s.site).font(.system(size: 12.5))
                        if s.site != r.firstSite, r.relay {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundStyle(Palette.unsafe)
                                .accessibilityLabel("Not the site you gave it to: possibly leaked")
                        }
                        Spacer()
                        Text("\(s.count) · since \(s.since.formatted(date: .abbreviated, time: .omitted))")
                            .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                    }
                    .padding(.leading, 28)
                }
                Button("Show this address's mail") { dismiss(); store.filter = "to:\(r.address)" }
                    .buttonStyle(.link).font(.system(size: 12)).padding(.leading, 28)
            }
        }
        .padding(10)
        .background(warn ? Palette.unsafe.opacity(0.07) : Palette.wash, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
    }
}
