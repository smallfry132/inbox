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
    @Environment(PhoneCalendar.self) private var calendar

    var body: some View {
        // What this mail means for what's in your calendar from an earlier one.
        let meaning = invite.meaning(in: calendar.saved)
        let known = calendar.saved[invite.savedKey] ?? calendar.saved[invite.uid]
        VStack(alignment: .leading, spacing: 10) {
            Label(invite.method == .cancel ? "Cancelled".ui : "Invitation".ui, systemImage: invite.method == .cancel ? "calendar.badge.minus" : "calendar")
                .font(.ui(size: 13, weight: .semibold)).foregroundStyle(invite.method == .cancel ? .red : Ink.muted)
            Text(invite.title).font(.ui(size: 17, weight: .semibold)).foregroundStyle(Ink.ink)
            Text(when).font(.ui(size: 15)).foregroundStyle(Ink.body)
            if let zone = invite.zone, !invite.allDay, zone.secondsFromGMT(for: invite.start) != TimeZone.current.secondsFromGMT(for: invite.start) {
                Text(String(format: "%@ %@, the organizer's time".ui, Zones.city(zone), Zones.time(invite.start, in: zone)))
                    .font(.ui(size: 13)).foregroundStyle(Ink.muted)
            }
            // A Teams or Zoom link as the location is the Join button below, not a place.
            if let place = invite.place, !place.isEmpty {
                Label(place, systemImage: "mappin").font(.ui(size: 14)).foregroundStyle(Ink.body).lineLimit(2)
            }
            if let organizer = invite.organizer {
                Label(organizer.display, systemImage: "person").font(.ui(size: 14)).foregroundStyle(Ink.muted)
            }
            if invite.method == .cancel {
                if meaning == .cancellation {
                    Button { file { try await calendar.drop(invite) } } label: {
                        Label("Remove from Calendar".ui, systemImage: "calendar.badge.minus").font(.ui(size: 14, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(.red)
                } else if known?.removed == true {
                    Text("Cancelled. It's no longer in your calendar.".ui).font(.ui(size: 13)).foregroundStyle(Ink.muted)
                } else {
                    Text("The organizer cancelled this. If it's in your calendar, delete it there.".ui).font(.ui(size: 13)).foregroundStyle(Ink.muted)
                }
            } else {
                if case .update(let changes) = meaning {
                    Label(Invitation.Change.text(changes), systemImage: "arrow.triangle.2.circlepath")
                        .font(.ui(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                    Button { file { try await calendar.keep(invite) } } label: {
                        Label("Update in Calendar".ui, systemImage: "calendar.badge.checkmark").font(.ui(size: 14, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(Ink.ink)
                }
                // Only asked of an attendee: the organizer's own copy has nothing to answer.
                if invite.wantsAnswer(from: store.account(message.accountID)?.email ?? "") {
                    HStack(spacing: 8) {
                        choice(.accepted, "Accept".ui)
                        choice(.tentative, "Maybe".ui)
                        choice(.declined, "Decline".ui)
                    }
                }
                if let join = invite.join { JoinButton(url: join) }
                if meaning == .new || known?.removed == true {
                    Button { add(.init(title: invite.title, start: invite.start, allDay: invite.allDay, zone: invite.zone,
                                       sender: invite.organizer.map { String(format: "%@'s mail".ui, $0.name.split(separator: " ").first.map(String.init) ?? $0.email) },
                                       end: invite.lastDay, location: invite.place, notes: invite.notes, url: invite.join, invite: invite)) } label: {
                        Label("Add to Calendar".ui, systemImage: "calendar.badge.plus").font(.ui(size: 14, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(Ink.ink)
                } else if meaning == .current {
                    Label("In Calendar".ui, systemImage: "checkmark").font(.ui(size: 14)).foregroundStyle(Ink.muted)
                }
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

    /// A change to your calendar; what went wrong (no access) shows on the card.
    private func file(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work(); error = nil } catch { self.error = error.localizedDescription }
        }
    }

    private func choice(_ a: Invitation.Answer, _ title: String) -> some View {
        let on = answer == a
        return Button {
            do { try store.answer(invite, in: message, with: a); answer = a; error = nil }
            catch { self.error = error.localizedDescription; return }
            // Your own answer: into the calendar, or out of it on Decline.
            file { if a == .declined { try await calendar.drop(invite) } else { try await calendar.keep(invite) } }
        } label: {
            Text(title).font(.ui(size: 14, weight: .semibold))
                .foregroundStyle(on ? Ink.onInk : Ink.ink)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(on ? Ink.ink : Ink.chip, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(invite.organizer == nil)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// "Join in Zoom": the call link of an invitation or of a mail.
struct JoinButton: View {
    let url: URL
    var body: some View {
        PrimaryButton(title: String(format: "Join in %@".ui, MeetingLink.service(url)), height: 44) { UIApplication.shared.open(url) }
    }
}
