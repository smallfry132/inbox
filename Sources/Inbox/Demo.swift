import Foundation
import InboxCore

// INBOX_DEMO=1: what the screenshots show. Every name and address is invented.

extension MailStore {
    /// Two made-up accounts and a morning's mail: a code, a verified sender, a conversation,
    /// attachments, a newsletter. In memory only (the store's database is too).
    func loadDemo() -> [Account] {
        let icloud = Account(email: "alex.rivera@icloud.com", provider: .icloud)
        let gmail = Account(email: "alexrivera.mail@gmail.com", provider: .gmail)
        let accounts = [icloud, gmail]
        for a in accounts {
            var list = [("INBOX", "\\Inbox"), ("Sent Messages", "\\Sent"), ("Archive", "\\Archive"), ("Junk", "\\Junk"),
                        ("Deleted Messages", "\\Trash"), ("Drafts", "\\Drafts")]
            if a.id == icloud.id { list.append(("Studio", "")) }
            db.saveFolders(list.map { Folder(account: a.id, name: $0.0, delimiter: "/", attributes: $0.1.isEmpty ? [] : [$0.1]) }, account: a.id)
        }
        let now = Date()
        let verified = MailAuth.Result(verdict: .verified, reasons: [])
        var uid: UInt32 = 100
        func mail(_ account: Account, _ name: String, _ email: String, _ subject: String, minutes: Double, seen: Bool = true,
                  flagged: Bool = false, _ text: String, html: String? = nil, files: [String] = [], auth: MailAuth.Result? = nil, smime: SMIME? = nil) {
            uid += 1
            let m = MessageSummary(accountID: account.id, uid: uid, from: Address(name: name, email: email),
                                   to: [Address(name: "Alex Rivera", email: account.email)], subject: subject,
                                   date: now.addingTimeInterval(-minutes * 60), seen: seen, flagged: flagged,
                                   messageID: "<demo\(uid)@example.com>")
            db.upsert([m])
            db.saveBody(MIME.Body(text: text, html: html, attachments: files, auth: auth, smime: smime), for: m)
            // INBOX_DEMO_SELECT=<part of a subject>: opens that mail at launch, for screenshots and checks.
            if let pick = ProcessInfo.processInfo.environment["INBOX_DEMO_SELECT"], subject.localizedCaseInsensitiveContains(pick) {
                let pick = m.id
                Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); await self.open(pick) }
            }
        }
        // INBOX_DEMO_CALENDAR=1: starts on the calendar page, for screenshots and checks.
        if ProcessInfo.processInfo.environment["INBOX_DEMO_CALENDAR"] == "1" { calendarOpen = true }
        mail(gmail, "GitHub", "noreply@github.com", "[GitHub] Your sign-in code", minutes: 2, seen: false,
             "Here is your GitHub sign-in code:\n\n482913\n\nIt expires in 10 minutes. If you didn't try to sign in, you can ignore this mail.",
             auth: verified)
        mail(icloud, "Mara Lindqvist", "mara@lindqvist-studio.example", "Studio visit on Thursday", minutes: 14, seen: false,
             "Hi Alex,\n\nThursday at 10 works for us. I'll bring the floor plan, and Jo can show you the workshop.\n\nShall we meet at the entrance on Harbour Street?\n\nMara",
             files: ["floor-plan.pdf"], smime: SMIME(kind: .signed, check: .valid, signer: "mara@lindqvist-studio.example"))
        mail(gmail, "Nordbahn", "tickets@nordbahn.example", "Your ticket: Hamburg → Berlin, 17 Dec", minutes: 52,
             "Have a good trip!\n\nICE 1009 · Wed 17 Dec · Hamburg Hbf 08:24 → Berlin Hbf 10:05 · Coach 7, seat 64\n\nYour ticket is attached.",
             files: ["ticket-ICE1009.pdf"], auth: verified)
        mail(icloud, "Jo Okafor", "jo.okafor@example.org", "Re: Photos from the weekend", minutes: 95, seen: false,
             "These came out so well! The one at the lake is my favourite. Sending the rest tonight.", files: ["lake.jpg", "dinner.jpg"])
        mail(gmail, "Field Notes", "letters@fieldnotes.example", "Five small habits for a calmer inbox", minutes: 180,
             "Five small habits for a calmer inbox.",
             html: """
             <div style="font-family:-apple-system,Helvetica;max-width:560px;margin:24px auto;color:#222">
             <h1 style="font-size:26px">Five small habits for a calmer inbox</h1>
             <p style="font-size:16px;line-height:1.6">Archive what's done, snooze what isn't due, and let the rest wait for the time you set aside for it.</p>
             <ol style="font-size:16px;line-height:1.8"><li>Check mail at set times.</li><li>Archive, don't delete.</li>
             <li>Leave one list a week.</li><li>Keep replies short.</li><li>Notifications for people only.</li></ol></div>
             """, auth: verified)
        // A long newsletter: for how a mail much taller than the window scrolls and what it costs.
        let sections = (1...40).map { i in
            "<h2 style=\"font-size:20px\">\(i). A slower inbox, week \(i)</h2><div style=\"height:180px;border-radius:12px;background:linear-gradient(135deg,hsl(\((i * 37) % 360),45%,78%),hsl(\((i * 37 + 80) % 360),45%,62%))\"></div><p style=\"font-size:16px;line-height:1.6\">Notes on reading less and answering better: batch the small replies, leave the long ones for the morning, and let newsletters wait for the weekend.</p>"
        }.joined()
        mail(gmail, "The Long Read", "weekly@longread.example", "The Long Read: forty weeks of a calmer inbox", minutes: 200,
             "Forty weeks of a calmer inbox.",
             html: "<div style=\"font-family:-apple-system,Helvetica;max-width:600px;margin:24px auto;color:#222\">\(sections)</div>")
        mail(icloud, "Priya Natarajan", "priya.n@example.net", "Dinner on Saturday?", minutes: 60 * 5, flagged: true,
             "We're having a small dinner on Saturday around 7. Would love for you to come. Bring nothing but yourself!")
        mail(gmail, "Lumen Bank", "service@lumenbank.example", "Your December statement is ready", minutes: 60 * 20,
             "Your statement for December is ready in the app.", auth: verified)
        mail(icloud, "Kenji Watanabe", "kenji@watanabe-design.example", "Design review · Wed 17 Dec, 15:00 Tokyo", minutes: 60 * 26,
             "Hi Alex, can we do the review on Wednesday 17 December at 15:00 Tokyo time? I'll send an invite.")
        mail(gmail, "Ember Coffee", "hello@embercoffee.example", "Your order has shipped", minutes: 60 * 30,
             "Your order #4471 is on its way and should arrive on Friday.")
        mail(icloud, "Harbour Gym", "info@harbourgym.example", "New winter class schedule", minutes: 60 * 50,
             "The winter schedule starts on 5 January. Yoga moves to Tuesdays and Thursdays at 7.")
        mail(gmail, "Alma Reyes", "alma.reyes@example.com", "Notes from today's call", minutes: 60 * 54,
             "Thanks for the call! Notes are below. Next step: a first draft by Friday.")
        mail(icloud, "Tomas Berg", "tomas@example.org", "Book recommendation", minutes: 60 * 75,
             "You have to read The Overstory. I'll lend you my copy.")
        // A fake bank's sign-in scare, for the phishing card (made up, like everything here).
        mail(gmail, "Lumen Bank", "security@lumen-bank-verify.example", "Unusual sign-in: confirm your account", minutes: 38, seen: false,
             "Dear customer,\n\nWe noticed an unusual sign-in to your account. Please confirm your details within 24 hours to avoid suspension.\n\nConfirm at lumenbank.example",
             html: "<p>Dear customer,</p><p>We noticed an unusual sign-in to your account. Please confirm your details within 24 hours to avoid suspension.</p><p><a href=\"https://lumen-bank-verify.example/confirm\">lumenbank.example</a></p>")
        // A plan about to renew in three weeks, for the renewal card.
        let renews = now.addingTimeInterval(21 * 86_400).formatted(Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: "en_GB")))
        mail(icloud, "Streamly", "billing@streamly.example", "Your Premium plan", minutes: 60 * 22,
             "Thanks for watching with Streamly.\n\nYour Premium plan renews on \(renews) for €9.99. You can cancel any time in your account.", auth: verified)
        return accounts
    }
}
