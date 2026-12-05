import SwiftUI
import InboxCore

/// An invitation in a mail: what, when (your time and the organizer's),
/// where, Join, and Accept / Maybe / Decline sent back as a reply.
struct InvitationCard: View {
    @Environment(MailStore.self) private var store
    let invite: Invitation
    let message: MessageSummary
    @State private var adding = false
    @State private var proposing = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var answered: String?

    var body: some View {
        let me = store.account(message.accountID)?.email ?? ""
        let join = MeetingLink.find(in: invite.url, invite.location, invite.notes)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    Text(invite.start.formatted(.dateTime.month(.abbreviated))).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.unsafe)
                    Text(invite.start.formatted(.dateTime.day())).font(.system(size: 20, weight: .semibold))
                }
                .frame(width: 46, height: 46)
                .background(Palette.ground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(invite.title.isEmpty ? "Invitation" : invite.title).font(.system(size: 15, weight: .semibold))
                            .strikethrough(invite.method == .cancel)
                        if invite.repeats { Image(systemName: "repeat").font(.system(size: 11)).foregroundStyle(Palette.muted).help("Repeats") }
                    }
                    Text(when).font(.system(size: 12.5)).foregroundStyle(Palette.muted)
                    if let place = invite.location, MeetingLink.find(in: place) == nil {
                        Text(place).font(.system(size: 12.5)).foregroundStyle(Palette.muted).lineLimit(2)
                    }
                    if let o = invite.organizer {
                        Text("From \(o.name.isEmpty ? o.email : o.name)").font(.system(size: 12)).foregroundStyle(Palette.muted)
                    }
                }
                Spacer()
                if let join, invite.method != .cancel {
                    Button { LinkOpener.open(join) } label: { Label("Join Meeting", systemImage: "video.fill") }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(Palette.ground, in: Capsule())
                        .help(MeetingLink.service(join))
                }
            }
            if invite.method == .cancel {
                Label("The organizer cancelled this. Remove it from your calendar if it's there.", systemImage: "xmark.circle")
                    .font(.system(size: 12)).foregroundStyle(Palette.unsafe)
            } else {
                HStack(spacing: 6) {
                    if invite.wantsAnswer(from: me) {
                        ForEach(Invitation.Answer.allCases, id: \.self) { a in
                            let chosen = (answered ?? invite.status(of: me)?.rawValue) == a.rawValue
                            Button {
                                store.answer(invite, in: message, with: a)
                                withAnimation(reduce ? nil : .spring(response: 0.3, dampingFraction: 0.7)) { answered = a.rawValue }
                            } label: {
                                HStack(spacing: 4) {
                                    if chosen {
                                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                                    }
                                    Text(Self.title(a))
                                }
                                    .font(.system(size: 12, weight: chosen ? .semibold : .regular))
                                    .padding(.horizontal, 14).frame(height: 28)
                                    .background(chosen ? Palette.ink : Palette.ground, in: Capsule())
                                    .foregroundStyle(chosen ? Palette.ground : Palette.ink)
                            }
                            .buttonStyle(.plain)
                            .help("Sends \(invite.organizer?.email ?? "the organizer") your answer")
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                    if invite.wantsAnswer(from: me) {
                        Button { proposing = true } label: { Label("Propose New Time", systemImage: "clock.arrow.2.circlepath") }
                            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.muted)
                            .padding(.leading, 6)
                    }
                    Spacer()
                    Button { adding = true } label: { Label("Add to Calendar", systemImage: "calendar.badge.plus") }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                if invite.wantsAnswer(from: me) {
                    Text(answered == nil ? "Answering sends a short reply to the organizer, after the undo delay."
                                         : "Your answer is in the Outbox; Undo takes it back.")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                        .id(answered == nil)
                        .transition(.opacity)
                }
            }
        }
        .padding(14)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { answered = UserDefaults.standard.string(forKey: MailStore.answerKey(invite)) }
        .sheet(isPresented: $proposing) {
            ProposeTimeSheet(invite: invite, account: message.accountID, inReplyTo: message.messageID.isEmpty ? nil : message.messageID)
        }
        .sheet(isPresented: $adding) {
            AddEventView(found: FoundDate(text: invite.title, start: invite.start, allDay: invite.allDay, zone: invite.zone),
                         message: message, title0: invite.title, end: invite.end, location: invite.location)
        }
    }

    static func title(_ a: Invitation.Answer) -> String {
        switch a { case .accepted: "Accept"; case .tentative: "Maybe"; case .declined: "Decline" }
    }

    private var when: String {
        if invite.allDay { return invite.start.formatted(.dateTime.weekday(.wide).day().month(.wide)) + " · all day" }
        var s = "\(invite.start.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))"
        if let end = invite.end { s += " – \(end.formatted(date: .omitted, time: .shortened))" }
        if let zone = invite.zone, zone.secondsFromGMT(for: invite.start) != TimeZone.current.secondsFromGMT(for: invite.start) {
            s += " · \(DateChips.written(invite.start, in: zone))"
        }
        return s
    }
}
