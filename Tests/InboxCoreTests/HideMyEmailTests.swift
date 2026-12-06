import Foundation
import Testing
@testable import InboxCore

/// iCloud writes one Authentication-Results header per check, and Hide My Email puts a relay
/// address in From. Both from a real name.com mail's headers (addresses changed).
struct HideMyEmailTests {
    static let icloud = """
    Authentication-Results: bimi.icloud.com; bimi=skipped reason="insufficient dkim"
    Authentication-Results: arc.icloud.com; arc=none
    Authentication-Results: dmarc.icloud.com; dmarc=pass header.from=name.com
    Authentication-Results: dkim-verifier.icloud.com; dkim=fail reason="body hash did not verify" header.d=name.com
    Authentication-Results: spf.icloud.com; spf=pass smtp.mailfrom=noreply@name.com
    """

    func mail(_ headers: String, from: String, hme: String?) -> Data {
        Data((headers + "\n" + (hme.map { "X-Icloud-Hme: \($0)\n" } ?? "") + "From: \(from)\nSubject: Hi\n\nBody\n").utf8)
    }

    @Test func iCloudResultsAreReadTogether() {
        let r = MailAuth.check(mail(Self.icloud, from: "\"name.com Support\" <noreply@name.com>", hme: nil))
        #expect(r.verdict == .verified)
        #expect(r.relayedFrom == nil)
    }

    @Test func hideMyEmailShowsTheRealSender() {
        let r = MailAuth.check(mail(Self.icloud, from: "\"name.com Support\" <noreply_at_name_com_ysvm4693kd6558_8ftr9850@icloud.com>",
                                    hme: "p=alias@icloud.com; d=www.name.com; f=me@icloud.com; r=to; s=noreply@name.com"))
        #expect(r.verdict == .verified)
        #expect(r.relayedFrom == "noreply@name.com")
    }

    @Test func aHeaderThatDoesntMatchTheRelayAddressIsIgnored() {
        // Someone writes the header themselves and claims a bank.
        let r = MailAuth.check(mail(Self.icloud, from: "\"Bank\" <noreply_at_name_com_ab12cd_ef34@icloud.com>",
                                    hme: "p=alias@icloud.com; s=service@bank.example"))
        #expect(r.relayedFrom == nil)
    }

    @Test func dmarcForAnotherDomainIsntEnough() {
        let other = Self.icloud.replacingOccurrences(of: "header.from=name.com", with: "header.from=spam.example")
        let r = MailAuth.check(mail(other, from: "<noreply_at_name_com_x1y2z3_a1b2@icloud.com>", hme: "s=noreply@name.com"))
        #expect(r.relayedFrom == nil)
    }

    @Test func onlyICloudsOwnResultsCount() {
        let google = "Authentication-Results: mx.google.com; dmarc=pass header.from=name.com; spf=pass"
        let r = MailAuth.check(mail(google, from: "<noreply_at_name_com_x1y2z3_a1b2@icloud.com>", hme: "s=noreply@name.com"))
        #expect(r.relayedFrom == nil)
    }

    @Test func resultsBelowTheProvidersAreIgnored() {
        // The provider's own header on top says fail; a pass written further down by the sender doesn't count.
        let forged = """
        Authentication-Results: mx.google.com; dkim=fail; spf=fail; dmarc=fail header.from=bank.example
        Authentication-Results: mx.google.com; dmarc=pass header.from=bank.example
        """
        #expect(MailAuth.check(mail(forged, from: "<service@bank.example>", hme: nil)).verdict == .suspicious)
    }

    @Test func oneHeaderProvidersAreAsBefore() {
        let gmail = "Authentication-Results: mx.google.com; dkim=pass header.i=@github.com; spf=pass; dmarc=pass header.from=github.com"
        #expect(MailAuth.check(mail(gmail, from: "<noreply@github.com>", hme: nil)).verdict == .verified)
    }

    // Sign in with Apple: the sender spelled in the relay address, Apple's relay vouching for its own domain.
    static let relay = """
    Authentication-Results: bimi.icloud.com; bimi=none
    Authentication-Results: arc.icloud.com; arc=none
    Authentication-Results: dmarc.icloud.com; dmarc=pass header.from=privaterelay.appleid.com
    Authentication-Results: dkim-verifier.icloud.com; dkim=pass header.d=privaterelay.appleid.com
    Authentication-Results: spf.icloud.com; spf=pass smtp.mailfrom=privaterelay.bounce.c8pfdnb7d5@privaterelay.appleid.com
    To: c8pfdnb7d5@privaterelay.appleid.com
    """

    @Test func signInWithAppleShowsTheRealSender() {
        let r = MailAuth.check(mail(Self.relay, from: "\"Lisa Stein von Stepstone\" <info_at_jobagent_stepstone_de_c8pfdnb7d5_c6f02cc8@privaterelay.appleid.com>", hme: nil))
        #expect(r.verdict == .verified)
        #expect(r.relayedFrom == "info@jobagent.stepstone.de")
    }

    @Test func signInWithAppleNeedsYourRelayID() {
        // The id in the sender's address isn't yours: no guessing where the sender ends.
        let r = MailAuth.check(mail(Self.relay, from: "<info_at_stepstone_de_zz99yy_c6f02cc8@privaterelay.appleid.com>", hme: nil))
        #expect(r.relayedFrom == nil)
    }

    @Test func signInWithAppleNeedsApplesCheck() {
        let forged = Self.relay.replacingOccurrences(of: "dmarc=pass header.from=privaterelay.appleid.com", with: "dmarc=fail header.from=privaterelay.appleid.com")
        let r = MailAuth.check(mail(forged, from: "<service_at_bank_example_c8pfdnb7d5_c6f02cc8@privaterelay.appleid.com>", hme: nil))
        // Without Apple's DMARC pass, nothing is read out of the address.
        #expect(r.relayedFrom == nil)
    }
}
