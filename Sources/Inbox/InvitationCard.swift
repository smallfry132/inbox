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
    @State private var calendarError: String?
    private var model: CalendarModel { .shared }

    var body: some View {
        let me = store.account(message.accountID)?.email ?? ""
        let join = invite.join
        // What this mail means for what's in your calendar from an earlier one.
        let meaning = invite.meaning(in: model.saved)
        let known = model.saved[invite.savedKey] ?? model.saved[invite.uid]
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    Text(invite.start.formatted(.dateTime.month(.abbreviated))).font(size: 10.5, weight: .semibold).foregroundStyle(Palette.unsafe)
                    Text(invite.start.formatted(.dateTime.day())).font(size: 20, weight: .semibold)
                }
                .frame(width: 46, height: 46)
                .background(Palette.ground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(invite.title.isEmpty ? "Invitation" : invite.title).font(size: 15, weight: .semibold)
                            .strikethrough(invite.method == .cancel)
                        if invite.repeats { Image(systemName: "repeat").font(size: 11).foregroundStyle(Palette.muted).help("Repeats") }
                    }
                    Text(when).font(size: 12.5).foregroundStyle(Palette.muted)
                    if let place = invite.place {
                        Text(place).font(size: 12.5).foregroundStyle(Palette.muted).lineLimit(2)
                    }
                    if let o = invite.organizer {
                        Text("From \(o.name.isEmpty ? o.email : o.name)").font(size: 12).foregroundStyle(Palette.muted)
                    }
                }
                Spacer()
                if let join, invite.method != .cancel { JoinButton(url: join) }
            }
            if invite.method == .cancel {
                if meaning == .cancellation {
                    HStack(spacing: 8) {
                        Label("The organizer cancelled this.", systemImage: "xmark.circle").font(size: 12).foregroundStyle(Palette.unsafe)
                        Spacer()
                        Button("Remove from Calendar") { calendar { try await model.drop(invite) } }
                    }
                } else if known?.removed == true {
                    Label("Cancelled. It's no longer in your calendar.", systemImage: "checkmark").font(size: 12).foregroundStyle(Palette.muted)
                } else {
                    Label("The organizer cancelled this. Remove it from your calendar if it's there.", systemImage: "xmark.circle")
                        .font(size: 12).foregroundStyle(Palette.unsafe)
                }
            } else {
                if case .update(let changes) = meaning {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Palette.muted).accessibilityHidden(true)
                        Text(Invitation.Change.text(changes)).font(size: 12.5, weight: .semibold)
                        Spacer()
                        Button("Update in Calendar") { calendar { try await model.keep(invite) } }
                    }
                }
                HStack(spacing: 6) {
                    if invite.wantsAnswer(from: me) {
                        ForEach(Invitation.Answer.allCases, id: \.self) { a in
                            let chosen = (answered ?? invite.status(of: me)?.rawValue) == a.rawValue
                            Button {
                                store.answer(invite, in: message, with: a)
                                withAnimation(reduce ? nil : .spring(response: 0.3, dampingFraction: 0.7)) { answered = a.rawValue }
                                // Your own answer: into the calendar, or out of it on Decline.
                                calendar { if a == .declined { try await model.drop(invite) } else { try await model.keep(invite) } }
                            } label: {
                                HStack(spacing: 4) {
                                    if chosen {
                                        Image(systemName: "checkmark").font(size: 10, weight: .bold)
                                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                                    }
                                    Text(Self.title(a))
                                }
                                    .font(size: 12, weight: chosen ? .semibold : .regular)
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
                            .buttonStyle(.plain).font(size: 12).foregroundStyle(Palette.muted)
                            .padding(.leading, 6)
                    }
                    Spacer()
                    if meaning == .new || known?.removed == true {
                        Button { adding = true } label: { Label("Add to Calendar", systemImage: "calendar.badge.plus") }
                            .buttonStyle(.plain).font(size: 12).foregroundStyle(Palette.muted)
                    } else if meaning == .current {
                        Label("In Calendar", systemImage: "checkmark").font(size: 12).foregroundStyle(Palette.muted)
                    }
                }
                if invite.wantsAnswer(from: me) {
                    Text(answered == nil ? "Answering sends a short reply to the organizer, after the undo delay."
                                         : "Your answer is in the Outbox; Undo takes it back.")
                        .font(size: 11).foregroundStyle(Palette.muted)
                        .id(answered == nil)
                        .transition(.opacity)
                }
            }
            if let calendarError {
                Label(calendarError, systemImage: "exclamationmark.triangle").font(size: 11.5).foregroundStyle(Palette.unsafe)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { answered = UserDefaults.standard.string(forKey: MailStore.answerKey(invite)) }
        .sheet(isPresented: $proposing) {
            ProposeTimeSheet(invite: invite, account: message.accountID, inReplyTo: message.messageID.isEmpty ? nil : message.messageID)
        }
        .sheet(isPresented: $adding) {
            AddEventView(found: FoundDate(text: invite.title, start: invite.start, allDay: invite.allDay, zone: invite.zone), message: message,
                         title0: invite.title, end: invite.lastDay, location: invite.place, note: invite.notes, url: invite.join, invite: invite)
        }
    }

    /// A change to your calendar; what went wrong (no access) shows on the card.
    private func calendar(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work(); calendarError = nil } catch { calendarError = error.localizedDescription }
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

/// Join Meeting: the call link of an invitation or of a mail.
struct JoinButton: View {
    let url: URL

    var body: some View {
        Button { LinkOpener.open(url) } label: { Label("Join Meeting", systemImage: "video.fill") }
            .buttonStyle(.plain).font(size: 12, weight: .semibold)
            .padding(.horizontal, 14).frame(height: 28)
            .background(Palette.ground, in: Capsule())
            .help(MeetingLink.service(url))
    }
}
