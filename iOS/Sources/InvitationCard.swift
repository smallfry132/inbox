import SwiftUI
import InboxCore

/// An invitation in a mail: when (here, and the organizer's time when it differs), where, who;
/// Accept, Maybe, Decline as a calendar reply to the organizer; Add to Calendar.
struct InvitationCard: View {
    @Environment(PhoneStore.self) private var store
    let invite: Invitation
    let message: MessageSummary
    /// Add to Calendar: the event, for the message view's sheet.
    var add: (AddEventSheet.Proposal) -> Void
    @State private var answer: Invitation.Answer?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(invite.method == .cancel ? "Cancelled".ui : "Invitation".ui, systemImage: invite.method == .cancel ? "calendar.badge.minus" : "calendar")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(invite.method == .cancel ? .red : Ink.muted)
            Text(invite.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.ink)
            Text(when).font(.system(size: 15)).foregroundStyle(Ink.body)
            if let zone = invite.zone, !invite.allDay, zone.secondsFromGMT(for: invite.start) != TimeZone.current.secondsFromGMT(for: invite.start) {
                Text(String(format: "%@ %@, the organizer's time".ui, Zones.city(zone), Zones.time(invite.start, in: zone)))
                    .font(.system(size: 13)).foregroundStyle(Ink.muted)
            }
            if let place = invite.location, !place.isEmpty {
                Label(place, systemImage: "mappin").font(.system(size: 14)).foregroundStyle(Ink.body).lineLimit(2)
            }
            if let organizer = invite.organizer {
                Label(organizer.display, systemImage: "person").font(.system(size: 14)).foregroundStyle(Ink.muted)
            }
            if invite.method == .request {
                HStack(spacing: 8) {
                    choice(.accepted, "Accept".ui)
                    choice(.tentative, "Maybe".ui)
                    choice(.declined, "Decline".ui)
                }
                Button { add(.init(title: invite.title, start: invite.start, allDay: invite.allDay, zone: invite.zone,
                                   sender: invite.organizer.map { String(format: "%@'s mail".ui, $0.name.split(separator: " ").first.map(String.init) ?? $0.email) })) } label: {
                    Label("Add to Calendar".ui, systemImage: "calendar.badge.plus").font(.system(size: 14, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundStyle(Ink.ink)
            } else if invite.method == .cancel {
                Text("The organizer cancelled this. If it's in your calendar, delete it there.".ui).font(.system(size: 13)).foregroundStyle(Ink.muted)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onAppear { answer = store.answered(invite) }
    }

    private var when: String {
        if invite.allDay { return invite.start.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
        let day = invite.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        guard let end = invite.end else { return day + ", " + invite.start.formatted(date: .omitted, time: .shortened) }
        return day + ", " + (invite.start..<end).formatted(.interval.hour().minute())
    }

    private func choice(_ a: Invitation.Answer, _ title: String) -> some View {
        let on = answer == a
        return Button {
            do { try store.answer(invite, in: message, with: a); answer = a; error = nil }
            catch { self.error = error.localizedDescription }
        } label: {
            Text(title).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? Ink.onInk : Ink.ink)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(on ? Ink.ink : Ink.chip, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(invite.organizer == nil)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
