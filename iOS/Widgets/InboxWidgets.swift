import WidgetKit
import SwiftUI
import AppIntents

/// The Home Screen, Lock Screen and Control Center pieces on iPhone and iPad, and the watch
/// face's complications: one file for both widget extensions. They only read `Glance`, which
/// the app writes; mail text never reaches them, and sender, subject and code are hidden
/// while the device is locked (`privacySensitive`).
@main
struct InboxWidgets: WidgetBundle {
    var body: some Widget {
        MailWidget()
        CodeWidget()
        #if os(iOS)
        NewMailControl()
        #endif
    }
}

extension String {
    var ui: String { Bundle.main.localizedString(forKey: self, value: nil, table: nil) }
}

/// Green for codes, as in the app; everything else greyscale.
private let codeGreen = Color(red: 0.08, green: 0.50, blue: 0.24)

// MARK: Timeline

struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: Glance
}

struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: Date(), glance: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(GlanceEntry(date: Date(), glance: context.isPreview ? .sample : Glance.load() ?? .empty))
    }

    /// Now, then each moment something drops out: the code going stale, an event ending.
    /// The app reloads the widgets whenever the inbox changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let now = Date()
        let glance = Glance.load() ?? .empty
        let later = ([glance.codeExpiry].compactMap { $0 } + glance.events.map(\.end))
            .filter { $0 > now }.sorted().prefix(12)
        let entries = ([now] + later).map { GlanceEntry(date: $0, glance: glance) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension Glance {
    /// Made-up, for the widget gallery.
    static var sample: Glance {
        let now = Date()
        return Glance(unread: 3, mails: [
            Mail(id: "1", from: "Mara Lindqvist", subject: "Studio floor plan", date: now.addingTimeInterval(-600)),
            Mail(id: "2", from: "Train Tickets", subject: "Your booking for Friday", date: now.addingTimeInterval(-3600)),
            Mail(id: "3", from: "Jonas Weber", subject: "Dinner on Saturday?", date: now.addingTimeInterval(-7200)),
        ], code: Code(code: "482913", from: "Bank", date: now, mailID: "4"),
        events: [Event(id: "e", title: "Design review", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(5400), allDay: false)])
    }
}

private func openURL(_ id: String) -> URL { URL(string: "inbox://open?id=\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")")! }

// MARK: Unread mail

struct MailWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "mail", provider: GlanceProvider()) { entry in
            MailWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Unread Mail".ui)
        .description("The newest unread mail in all inboxes.".ui)
        #if os(watchOS)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
        #else
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        #endif
    }
}

struct MailWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry
    private var g: Glance { entry.glance }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(g.unread == 0 ? "No unread mail".ui : String(format: "%lld unread".ui, g.unread), systemImage: "tray")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "tray").font(.system(size: 12, weight: .semibold))
                    Text("\(g.unread)").font(.system(size: 20, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                }
            }
            .widgetURL(URL(string: "inbox://inbox"))
            .accessibilityLabel(String(format: "%lld unread".ui, g.unread))
        #if os(watchOS)
        case .accessoryCorner:
            Image(systemName: "tray").font(.system(size: 20))
                .widgetLabel(String(format: "%lld unread".ui, g.unread))
        #endif
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(g.unread == 0 ? "No unread mail".ui : String(format: "%lld unread".ui, g.unread), systemImage: "tray")
                    .font(.headline).widgetAccentable()
                if let m = g.mails.first {
                    Text(m.from).font(.system(size: 13, weight: .semibold)).lineLimit(1).privacySensitive()
                    Text(m.subject).font(.system(size: 13)).lineLimit(1).privacySensitive()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(g.mails.first.map { openURL($0.id) })
        case .systemSmall:
            VStack(alignment: .leading, spacing: 4) {
                count
                Spacer(minLength: 0)
                if let m = g.mails.first {
                    Text(m.from).font(.system(size: 14, weight: .semibold)).lineLimit(1).privacySensitive()
                    Text(m.subject).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2).privacySensitive()
                } else {
                    Text("All read".ui).font(.system(size: 14)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(g.mails.first.map { openURL($0.id) })
        default:
            let rows = large ? 5 : 3
            VStack(alignment: .leading, spacing: 8) {
                HStack { count; Spacer() }
                if g.mails.isEmpty {
                    Spacer()
                    Text("All read".ui).font(.system(size: 15)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ForEach(g.mails.prefix(rows)) { m in
                        // Greyscale as in the app: links would turn system blue.
                        Link(destination: openURL(m.id)) { row(m) }.tint(.primary)
                    }
                    Spacer(minLength: 0)
                }
                if large {
                    let events = g.events(after: entry.date).prefix(3)
                    if !events.isEmpty {
                        Divider()
                        ForEach(events) { e in
                            HStack(spacing: 8) {
                                Text(e.allDay ? "All day".ui : e.start.formatted(date: .omitted, time: .shortened))
                                    .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 58, alignment: .leading)
                                Text(e.title).font(.system(size: 13, weight: .medium)).lineLimit(1).privacySensitive()
                            }
                        }
                    }
                }
            }
        }
    }

    #if !os(watchOS)
    private var large: Bool { family == .systemLarge }
    #else
    private var large: Bool { false }
    #endif

    private var count: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("\(g.unread)").font(.system(size: 30, weight: .bold, design: .rounded)).contentTransition(.numericText())
            Text(g.unread == 1 ? "unread mail".ui : "unread mails".ui).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ m: Glance.Mail) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(m.from).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(m.subject).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(m.date, style: .time).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
        .privacySensitive()
    }
}

// MARK: Sign-in code

struct CodeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "code", provider: GlanceProvider()) { entry in
            CodeWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Sign-in Code".ui)
        .description("The newest sign-in code from your mail, for ten minutes.".ui)
        #if os(watchOS)
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular])
        #else
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
        #endif
    }
}

struct CodeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    var body: some View {
        let code = entry.glance.code(at: entry.date)
        Group {
            switch family {
            case .accessoryInline:
                if let code { Label(code.code, systemImage: "number").privacySensitive() } else { Label("No new code".ui, systemImage: "number") }
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    if let code {
                        Text(code.code).font(.system(size: 13, weight: .bold, design: .monospaced)).minimumScaleFactor(0.5).padding(4).privacySensitive()
                    } else {
                        Image(systemName: "number").font(.system(size: 18, weight: .semibold))
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Label("Sign-in Code".ui, systemImage: "number").font(.headline).widgetAccentable()
                    if let code {
                        Text(code.code).font(.system(size: 20, weight: .bold, design: .monospaced)).privacySensitive()
                        Text(code.from).font(.system(size: 12)).lineLimit(1).privacySensitive()
                    } else {
                        Text("No new code".ui).font(.system(size: 13))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Sign-in Code".ui, systemImage: "number").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if let code {
                        Text(code.code).font(.system(size: 28, weight: .bold, design: .monospaced)).minimumScaleFactor(0.5)
                            .foregroundStyle(codeGreen).privacySensitive()
                        Text(code.from).font(.system(size: 13, weight: .medium)).lineLimit(1).privacySensitive()
                        Text(code.date, style: .time).font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        Text("No new code".ui).font(.system(size: 15, weight: .medium))
                        Text("Codes from your mail show up here.".ui).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(URL(string: "inbox://codes"))
    }
}

// MARK: Control Center

#if os(iOS)
/// Control Center, the Lock Screen or the Action button: a new mail in one press.
struct NewMailControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.smallfry132.inbox.compose") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "inbox://compose")!)) {
                Label("New Mail".ui, systemImage: "square.and.pencil")
            }
        }
        .displayName("New Mail")
    }
}
#endif
