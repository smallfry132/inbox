import SwiftUI
import AppKit
import EventKit
import InboxCore

/// Right-click an event, as on the iPhone's hold: Join, Edit, Duplicate, Copy, and Delete in red
/// (a repeating one asks: only this one, or this and the ones after).
struct EventMenu: ViewModifier {
    let event: EKEvent
    @State private var editing = false
    @State private var deleting = false
    @State private var failed: String?

    private var store: EKEventStore { CalendarModel.shared.events }

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if let join = MeetingLink.find(in: event.url?.absoluteString, event.location, event.notes) {
                    Button { LinkOpener.open(join) } label: { Label(String(format: "Join in %@".ui, MeetingLink.service(join)), systemImage: "video") }
                    Divider()
                }
                Button { editing = true } label: { Label("Edit…".ui, systemImage: "pencil") }
                    .disabled(!event.calendar.allowsContentModifications)
                Button { duplicate() } label: { Label("Duplicate".ui, systemImage: "plus.square.on.square") }
                    .disabled(!event.calendar.allowsContentModifications)
                Button { copy() } label: { Label("Copy".ui, systemImage: "doc.on.doc") }
                Divider()
                Button(role: .destructive) { deleting = true } label: { Label("Delete Event".ui, systemImage: "trash") }
                    .disabled(!event.calendar.allowsContentModifications)
            }
            .confirmationDialog(event.title ?? "", isPresented: $deleting, titleVisibility: .visible) {
                if event.hasRecurrenceRules {
                    Button("Delete This Event Only".ui, role: .destructive) { delete(.thisEvent) }
                    Button("Delete All Future Events".ui, role: .destructive) { delete(.futureEvents) }
                } else {
                    Button("Delete Event".ui, role: .destructive) { delete(.thisEvent) }
                }
            }
            .sheet(isPresented: $editing) { EventEditor(event: event) }
            .alert(failed ?? "", isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })) { Button("OK") {} }
    }

    private func delete(_ span: EKSpan) {
        do { try CalendarModel.shared.remove(event, span: span) } catch { failed = error.localizedDescription }
    }

    /// A copy at the same time, in the same calendar, with the same place, notes and alerts.
    private func duplicate() {
        let e = EKEvent(eventStore: store)
        e.title = event.title
        e.startDate = event.startDate
        e.endDate = event.endDate
        e.isAllDay = event.isAllDay
        e.timeZone = event.timeZone
        e.location = event.location
        e.structuredLocation = event.structuredLocation
        e.notes = event.notes
        e.url = event.url
        e.calendar = event.calendar
        e.alarms = event.alarms?.map { EKAlarm(relativeOffset: $0.relativeOffset) }
        do { try CalendarModel.shared.save(e, span: .thisEvent) } catch { failed = error.localizedDescription }
    }

    /// "Design review · Wed 16 Dec, 15:00–16:00 · Room 3"
    private func copy() {
        let when = event.isAllDay ? event.startDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            : event.startDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", "
              + (event.startDate..<event.endDate).formatted(.interval.hour().minute())
        let text = ([event.title ?? "", when] + [event.location].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · ")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
