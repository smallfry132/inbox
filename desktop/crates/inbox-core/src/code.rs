//! Sign-in codes found in a mail, on the device (port of CodeDetector.swift).
//!
//! A code shown where there's none is the worst mistake (it goes to the notch and a
//! notification), so a number counts only when everything around it says "this is your code":
//! a strong word (code, PIN, OTP, код, 验证码…) right before it (60 characters) or right after
//! (40); or a weak one (verification, sign-in, login) within 40 when the subject also speaks of a
//! code or signing in; nothing closer naming it something else (order, invoice, account, "#");
//! not part of a longer number, a count, a year, a postcode, a price, a link; not in the small
//! print of a long mail; in a mailing-list mail only when the subject is about a code.
//!
//! Codes of letters and digits (7BF7C5) count on stricter terms: capitals mixed with digits,
//! 5–10 long, right after "code:", "PIN" or "OTP" (or alone on the next line), in a mail about
//! signing in, nothing about shopping nearby. A number in the same mail still wins.
//!
//! Swift counts in UTF-16 units; here every position and distance is in chars.

use fancy_regex::Regex;
use std::sync::LazyLock;

/// "code" may end a compound (Bestätigungscode, Zugangscode, Einmalcode).
const STRONG: &[&str] = &["code", "kod", "код", "passcode", "otp", "pin", "tan", "验证码", "驗證碼", "código", "codice", "mã"];
const WEAK: &[&str] = &[
    "verification", "verify", "one-time", "sign-in", "sign in", "login", "log in", "anmeldung", "bestätigung",
    "подтверждения", "вход", "xác minh", "đăng nhập",
];

/// Words that contain a keyword but aren't about signing in.
const NOT_CODES: &[&str] = &[
    "postcode", "zipcode", "zip code", "barcode", "bar code", "qr code", "qr-code", "promo code", "promocode",
    "rabattcode", "gutscheincode", "discount code", "coupon code", "source code", "dress code", "postleitzahl",
    "aktionscode", "voucher code", "referral code", "empfehlungscode", "code of conduct", "creator code",
    "booking code", "buchungscode", "abholcode",
    // Company registers and banks in legal footers.
    "company code", "authorisation code", "authorization code", "bank code", "sort code", "tax code",
    "postal code", "swift code", "bic code", "registration code", "bankleitzahl", "pin-brief",
    // Parcel lockers and shops: a code to collect a parcel isn't for signing in.
    "collection code", "pickup code", "pick-up code", "locker code", "parcel code", "abholnummer",
];

/// Words a kind of mail gives a different meaning: a meeting's passcode, a booking's PIN.
const CONTEXTUAL: &[(&[&str], &[&str])] = &[
    (&["meeting id", "meeting-id", "besprechungs-id", "zoom.us", "teams.microsoft", "meet.google", "webex"], &["passcode"]),
    (
        &["booking", "reservation", "buchung", "reservierung", "confirmation number", "check-in", "бронир", "đặt phòng", "预订"],
        &["pin code", "pin-code", "pincode", "pin"],
    ),
];

/// After a number, these words still go with a code: "482913 is your code".
const GOES_ON: &[&str] = &[
    "is", "ist", "es", "est", "это", "là", "是", "to", "for", "as", "um", "zum", "als", "для", "để",
    "and", "und", "и", "và", "y", "et", "which", "that",
];

/// ICU's `$` without multiline: the end, or before one final line break.
const END: &str = r"(?=(?:\r\n|[\n\r\x{85}\x{2028}\x{2029}])?\z)";

fn re(pattern: &str) -> Regex {
    Regex::new(pattern).expect("valid pattern")
}

// 482913, 482 913, 482-913. Not inside a Latin word or a longer number ("e0812945d" in a hex id),
// not a decimal (12.50); "is 778201." is fine. A Chinese character right before is fine.
static CANDIDATE: LazyLock<Regex> =
    LazyLock::new(|| re(r"(?<![A-Za-z0-9])(?<!\d[.,])(\d{3}[ -]\d{3}|\d{4,8})(?![A-Za-z0-9])(?![.,]\d)"));
// 7BF7C5, K7P2Q9: capitals and digits mixed, 5–10 long, on their own (not inside a word or an id).
static LETTERED: LazyLock<Regex> =
    LazyLock::new(|| re(r"(?<![A-Za-z0-9_/=.-])(?=[A-Z0-9]*[A-Z])(?=[A-Z0-9]*[0-9])[A-Z0-9]{5,10}(?![A-Za-z0-9_/-])"));
// Between the code word and a lettered code: a colon, "is", "lautet", nothing else.
static INTRODUCES: LazyLock<Regex> =
    LazyLock::new(|| re(&format!(r"^[\s:：\-–]*((is|ist|lautet|est|es|là|是)[\s:：]*)?{END}")));
// Shopping near a lettered token: a discount, not a sign-in code.
static SHOPPING: LazyLock<Regex> = LazyLock::new(|| {
    re(r"(%|\boff\b|rabatt|discount|checkout|kasse|gutschein|coupon|voucher|\bsave\b|spare|angebot|\bsale\b|shop)")
});
// Web addresses, blanked before looking: ids in links are never the code.
static LINK: LazyLock<Regex> = LazyLock::new(|| re(r"(?i)(https?://|www\.)\S+"));
// "Code: SAVE20", "code BF2026": the word names that token, not some number further on.
static NAMES_TOKEN: LazyLock<Regex> =
    LazyLock::new(|| re(r"^[:：\s]*(?=[a-z0-9]*[a-z])(?=[a-z0-9]*[0-9])[a-z0-9]{3,}"));
// "40219, code 552190": that word introduces the next number.
static NEXT_NUMBER: LazyLock<Regex> = LazyLock::new(|| re(r"^\W{0,4}\d{3,}"));
static IDENTIFIER: LazyLock<Regex> = LazyLock::new(|| re(&format!(r"(^|[^\p{{L}}])\p{{L}}-{END}")));
static RUN: LazyLock<Regex> = LazyLock::new(|| re(r"\d[ /]$"));
static COUNT: LazyLock<Regex> = LazyLock::new(|| re(r"^ ?([\p{L}%€$]+)"));
static POSTCODE_BEFORE: LazyLock<Regex> = LazyLock::new(|| re(&format!(r"(^|[^\p{{L}}])\p{{L}}{{1,3}}-{END}")));
static POSTCODE_AFTER: LazyLock<Regex> = LazyLock::new(|| re(r"^ \p{L}{3,}"));
static STRONG_WORDS: LazyLock<Regex> = LazyLock::new(|| words(STRONG, true));
static WEAK_WORDS: LazyLock<Regex> = LazyLock::new(|| words(WEAK, false));
// What a number is when it isn't a code. German compounds end in these (Kundennummer), so they match at a word's end too.
static OTHER_NUMBER: LazyLock<Regex> = LazyLock::new(|| {
    re(concat!(
        r"(nummer|number|nr\.?|no\.|#|order|bestellung|rechnung|invoice|kunden\w*|customer|konto|account no|tracking|sendung|paket|parcel|",
        r"\bref\b|referenz|reference|membership|mitglied\w*|phone|\btel\b|fax|\bcall\b|iban|\bbic\b|flight|\bflug|\bplz\b|ticket|gate|seat|hrb|ust-?id|",
        r"betrag|total|summe|preis|price|\bid\b|\bnif\b|\bcif\b|\bvat\b|steuer|\bkrs\b|\bnip\b|\bkvk\b|\buid\b)"
    ))
});

fn words(list: &[&str], compound_suffix: bool) -> Regex {
    // Chinese has no spaces: 验证码是392817. Those words stand without word ends.
    let ideographic = |w: &&str| w.chars().any(|c| matches!(c, '\u{3400}'..='\u{4DBF}' | '\u{4E00}'..='\u{9FFF}' | '\u{F900}'..='\u{FAFF}' | '\u{20000}'..='\u{3FFFF}'));
    let (cjk, latin): (Vec<&str>, Vec<&str>) = list.iter().copied().partition(ideographic);
    let alternatives: Vec<_> = latin.iter().map(|w| fancy_regex::escape(w)).collect();
    let left = if compound_suffix { "" } else { r"(?<![\p{L}])" };
    let latin = format!(r"{left}({})(?![\p{{L}}])", alternatives.join("|"));
    re(&if cjk.is_empty() { latin } else { format!("{latin}|({})", cjk.join("|")) })
}

type Range = (usize, usize);

/// A string with char positions: `at[i]` is the byte offset of char `i`.
struct Text<'a> {
    s: &'a str,
    chars: Vec<char>,
    at: Vec<usize>,
}

impl<'a> Text<'a> {
    fn new(s: &'a str) -> Self {
        let at = s.char_indices().map(|(i, _)| i).chain([s.len()]).collect();
        Text { s, chars: s.chars().collect(), at }
    }
    fn len(&self) -> usize {
        self.chars.len()
    }
    fn sub(&self, a: usize, b: usize) -> &'a str {
        &self.s[self.at[a]..self.at[b]]
    }
    fn index(&self, byte: usize) -> usize {
        self.at.binary_search(&byte).expect("match ends on a char boundary")
    }
    fn ranges(&self, re: &Regex) -> Vec<Range> {
        re.find_iter(self.s).filter_map(Result::ok).map(|m| (self.index(m.start()), self.index(m.end()))).collect()
    }
    /// Up to `n` chars after `i`.
    fn after(&self, i: usize, n: usize) -> &'a str {
        self.sub(i, (i + n).min(self.len()))
    }
    /// Up to `n` chars before `i`.
    fn before(&self, i: usize, n: usize) -> &'a str {
        self.sub(i.saturating_sub(n), i)
    }
    /// The line holding `i`, its break included (NSString.lineRange).
    fn line(&self, i: usize) -> Range {
        let c = &self.chars;
        let brk = |c: char| matches!(c, '\n' | '\r' | '\u{85}' | '\u{2028}' | '\u{2029}');
        let mut start = if i > 0 && c.get(i) == Some(&'\n') && c[i - 1] == '\r' { i - 1 } else { i };
        while start > 0 && !brk(c[start - 1]) {
            start -= 1;
        }
        let mut end = i;
        while end < c.len() && !brk(c[end]) {
            end += 1;
        }
        if end < c.len() {
            end += if c[end] == '\r' && c.get(end + 1) == Some(&'\n') { 2 } else { 1 };
        }
        (start, end)
    }
}

fn has(re: &Regex, s: &str) -> bool {
    re.is_match(s).unwrap_or(false)
}

/// The code, as written (spaces kept), or None. `bulk`: the mail came from a mailing list
/// (List-Unsubscribe); then the subject must say so.
pub fn find(subject: &str, body: &str, bulk: bool) -> Option<String> {
    let body = body.char_indices().nth(4000).map_or(body, |(i, _)| &body[..i]);
    let original = blank_links(&format!("{subject}\n{body}"));
    let mut text = original.to_lowercase();
    for phrase in NOT_CODES {
        text = text.replace(phrase, &"_".repeat(phrase.chars().count()));
    }
    for (signs, words) in CONTEXTUAL {
        if signs.iter().any(|s| text.contains(s)) {
            for word in *words {
                text = text.replace(word, &"_".repeat(word.chars().count()));
            }
        }
    }
    let t = Text::new(&text);
    let subject_end = subject.to_lowercase().chars().count();
    let strong_at: Vec<Range> =
        t.ranges(&STRONG_WORDS).into_iter().filter(|k| !has(&NAMES_TOKEN, t.after(k.1, 24))).collect();
    let weak_at = t.ranges(&WEAK_WORDS);
    if strong_at.is_empty() && weak_at.is_empty() {
        return None;
    }
    let keywords: Vec<Range> = strong_at.iter().chain(&weak_at).copied().collect();
    let subject_says = keywords.iter().any(|k| k.0 < subject_end);
    if bulk && !subject_says {
        return None;
    }
    let others = t.ranges(&OTHER_NUMBER);
    let weak_near: &[Range] = if subject_says { &weak_at } else { &[] };

    for caps in CANDIDATE.captures_iter(&text).filter_map(Result::ok) {
        let m = caps.get(1)?;
        let r = (t.index(m.start()), t.index(m.end()));
        let code = m.as_str();
        if looks_like_year(code)
            || looks_like_postcode(r, &t)
            || inside_link(r, &t)
            || in_run(r, &t)
            || is_count(r, &t)
            || is_identifier(r, &t)
        {
            continue;
        }
        // The small print at the end of a long mail: registers, addresses.
        if t.len() > 1500 && r.0 > t.len() * 7 / 10 {
            continue;
        }
        if !near(r, &strong_at, weak_near, &t) {
            continue;
        }
        // Named something else just before, on its line, with no code word in between:
        // "Kundennummer: 5512093", "Order 551209" (but "Order code: 1234" is a code).
        if others.iter().any(|o| {
            o.1 <= r.0
                && r.0 - o.1 < 30
                && same_line(o.0, r.0, &t)
                && !keywords.iter().any(|k| k.0 >= o.1 && k.1 <= r.0)
        }) {
            continue;
        }
        // The first that qualifies wins: codes come at the top, small print at the bottom.
        return Some(code.to_string());
    }
    lettered_code(&original, &t, bulk, subject_says, &weak_at, &others)
}

/// A code of letters and digits, on the stricter terms above, or None.
fn lettered_code(original: &str, t: &Text, bulk: bool, subject_says: bool, weak: &[Range], others: &[Range]) -> Option<String> {
    // The capitals are only in the text as written; the lowercased copy must line up with it.
    let o = Text::new(original);
    if o.len() != t.len() {
        return None;
    }
    // About signing in or verifying: a weak word anywhere, or the subject naming a code.
    if (weak.is_empty() && !subject_says) || (bulk && !subject_says) {
        return None;
    }
    let code_words = t.ranges(&STRONG_WORDS);
    for m in LETTERED.find_iter(original).filter_map(Result::ok) {
        let r = (o.index(m.start()), o.index(m.end()));
        if t.len() > 1500 && r.0 > t.len() * 7 / 10 {
            continue;
        }
        if inside_link(r, t) || is_identifier(r, t) {
            continue;
        }
        // Right after a code word: "code: 7BF7C5", "OTP is K7P2Q9", or "code:" then the code alone on its line.
        let right_after = code_words.iter().any(|k| {
            k.1 <= r.0
                && r.0 - k.1 <= 30
                && has(&INTRODUCES, t.sub(k.1, r.0))
                && (same_line(k.1, r.0, t) || alone_on_line(r, t))
        });
        if !right_after && !announced_above(r, &code_words, t) {
            continue;
        }
        // Named something else just before on its line (order, booking, flight…).
        if others.iter().any(|o| o.1 <= r.0 && r.0 - o.1 < 30 && same_line(o.0, r.0, t)) {
            continue;
        }
        // Shopping within a line or two around it: a discount code.
        if has(&SHOPPING, t.sub(r.0.saturating_sub(80), (r.1 + 80).min(t.len()))) {
            continue;
        }
        return Some(m.as_str().to_string());
    }
    None
}

/// A keyword in reach: strong ones 60 before or 40 after, weak ones 40 either way.
fn near(r: Range, strong: &[Range], weak: &[Range], t: &Text) -> bool {
    let reach = |k: &Range, before: usize, after: usize| {
        if k.1 <= r.0 {
            // From an earlier line, only a number standing alone on its own: "Your code:\n\n664 102".
            return r.0 - k.1 <= before && (same_line(k.1, r.0, t) || alone_on_line(r, t));
        }
        // After the number: "G-482913 is your Google verification code".
        if k.0 >= r.1 {
            // "40219, code 552190": that word introduces the next number, not this one.
            if has(&NEXT_NUMBER, t.after(k.1, 12)) {
                return false;
            }
            // Same sentence: "5000. Use your code at checkout" is about another code.
            return k.0 - r.1 <= after && !t.sub(r.1, k.0).contains(['.', '!', '?', '\n', '。']);
        }
        false
    };
    strong.iter().any(|k| reach(k, 60, 40)) || weak.iter().any(|k| reach(k, 40, 40))
}

/// "Enter this verification code to continue:" and the code alone on the next line with text.
fn announced_above(r: Range, code_words: &[Range], t: &Text) -> bool {
    if !alone_on_line(r, t) {
        return false;
    }
    let mut start = t.line(r.0).0;
    while start > 0 {
        let line = t.line(start - 1);
        let words = t.sub(line.0, line.1).trim();
        if words.is_empty() {
            start = line.0;
            continue;
        }
        return (words.ends_with(':') || words.ends_with('：')) && code_words.iter().any(|k| k.0 >= line.0 && k.0 < line.1);
    }
    false
}

/// Nothing but the number (and maybe a full stop, or Google's "G-") on its line.
fn alone_on_line(r: Range, t: &Text) -> bool {
    let (a, b) = t.line(r.0);
    let line = t.sub(a, b).trim_matches(|c: char| c.is_whitespace() || c == '.');
    let code = t.sub(r.0, r.1);
    line == code || line.strip_prefix("g-") == Some(code)
}

/// A letter and a hyphen before it: an identifier (NIF A-48265169, Hoja M-55684), not a code.
/// Google's "G-482913" is the one exception.
fn is_identifier(r: Range, t: &Text) -> bool {
    if r.0 < 2 {
        return false;
    }
    let before = t.before(r.0, 3);
    has(&IDENTIFIER, before) && !before.ends_with("g-")
}

fn same_line(a: usize, b: usize, t: &Text) -> bool {
    !t.sub(a.min(b), a.max(b)).contains('\n')
}

/// Part of a longer run of numbers: +49 30 1234567, 0800 123456, an IBAN in groups.
fn in_run(r: Range, t: &Text) -> bool {
    has(&RUN, t.before(r.0, 2))
}

/// A number with a word after it is a count, not a code: "10000 numbers", "1500 left", "7000 bonus".
fn is_count(r: Range, t: &Text) -> bool {
    match COUNT.find(t.after(r.1, 16)) {
        Ok(Some(m)) => !GOES_ON.contains(&m.as_str().trim()),
        _ => false,
    }
}

/// Each link replaced by as many spaces (char count kept).
fn blank_links(s: &str) -> String {
    LINK.replace_all(s, |c: &fancy_regex::Captures| " ".repeat(c[0].chars().count())).into_owned()
}

/// "91208 Erlangen", "D-40219", "LT-08130", "CH-8001": a postcode. "G-482913" is Google's code, not one.
fn looks_like_postcode(r: Range, t: &Text) -> bool {
    let before = t.before(r.0, 4);
    let len = r.1 - r.0;
    if (4..=5).contains(&len) && has(&POSTCODE_BEFORE, before) && !before.ends_with("g-") {
        return true;
    }
    len == 5 && has(&POSTCODE_AFTER, t.after(r.1, 24))
}

/// Part of a web address or an id in one ("…/job/91208", "?id=91208").
fn inside_link(r: Range, t: &Text) -> bool {
    if r.0 == 0 {
        return false;
    }
    "/=?&#_".contains(t.chars[r.0 - 1]) || t.chars.get(r.1).is_some_and(|&c| "/&_".contains(c))
}

fn looks_like_year(code: &str) -> bool {
    code.chars().count() == 4 && code.parse::<u32>().is_ok_and(|n| (1900..=2100).contains(&n))
}

#[cfg(test)]
mod tests {
    use super::find;

    /// (subject, body, bulk, expected code)
    type Mail = (&'static str, &'static str, bool, Option<&'static str>);

    fn check(mails: &[Mail]) {
        let wrong: Vec<String> = mails
            .iter()
            .filter_map(|&(subject, body, bulk, code)| {
                let got = find(subject, body, bulk);
                (got.as_deref() != code).then(|| format!("{subject} → {got:?}, wanted {code:?}"))
            })
            .collect();
        assert!(wrong.is_empty(), "{wrong:#?}");
    }

    // CodeCorpusTests.swift and CodeLettersTests.swift: real shapes of sign-in mails, and look-alikes.
    const CODES: &[Mail] = &[
        ("G-482913 is your Google verification code", "", false, Some("482913")),
        ("Your Apple Account code", "Your Apple Account code is: 718204\n\nDon't share it with anyone.", false, Some("718204")),
        ("Microsoft account security code", "Please use the following security code for the Microsoft account ab***@icloud.com.\n\nSecurity code: 3814207\n\nIf you don't recognize the Microsoft account, you can click here to remove your email address from that account.", false, Some("3814207")),
        ("[GitHub] Please verify your device", "Hey alex!\n\nA sign in attempt requires further verification because we did not recognize your device. To complete the sign in, enter the verification code on the unrecognized device.\n\nDevice: Safari on macOS\nVerification code: 52918403\n\nIf you did not attempt to sign in to your account, your password may be compromised.", false, Some("52918403")),
        ("Your Amazon one-time password", "To authenticate, please use the following One Time Password (OTP):\n\n209384\n\nDon't share this OTP with anyone.", false, Some("209384")),
        ("Your verification code", "Hi Alex,\n\nUse this code to verify your new device: 591 204\n\nThis code expires in 10 minutes.\n\nLinkedIn Corporation, 1000 W Maude Ave, Sunnyvale, CA 94085", false, Some("591 204")),
        ("Your ChatGPT code is 604932", "Your ChatGPT code is 604932\n\nEnter this temporary verification code to continue.", false, Some("604932")),
        ("Dein Bestätigungscode", "Hallo,\n\ndein Bestätigungscode lautet 830174. Er ist 15 Minuten gültig.\n\nDeine Sparkasse Berlin, Alexanderplatz 2, 10178 Berlin", false, Some("830174")),
        ("Anmeldung bei PayPal", "Ihr Sicherheitscode: 512 908\nGeben Sie diesen Code nicht weiter.", false, Some("512 908")),
        ("Код подтверждения", "Ваш код подтверждения: 4821\n\nНикому не сообщайте этот код.", false, Some("4821")),
        ("验证码", "您的验证码是 392817，10分钟内有效。", false, Some("392817")),
        ("Revolut", "Your Revolut verification code is 284 019. Never share it.", false, Some("284 019")),
        ("Steam Guard", "Here is the login code you need to sign in: 72910\n\nIf you are not trying to log in, change your password.", false, Some("72910")),
        ("Login code", "Your login code: 59302\n\nTelegram", false, Some("59302")),
        ("Confirm your email", "Welcome! Enter this code to confirm your email address:\n\n118 822\n\nThe Netflix team", false, Some("118 822")),
        ("Two-step verification", "Your PIN is 7741. It expires in 5 minutes.", false, Some("7741")),
        ("Sign in to Trade Republic", "Your code: 9035\n\nTrade Republic Bank GmbH, Brunnenstraße 19-21, 10119 Berlin. HRB 244347 B.", false, Some("9035")),
        ("Supercell ID Login [151 189]", "", false, Some("151 189")),
        ("Your Vercel security code: 944441", "", false, Some("944441")),
        ("872728 is your 6-digit code", "", false, Some("872728")),
    ];

    const NONE: &[Mail] = &[
        ("Your December: cashback overview", "Code: BF2026\nSee the deals ( https://woolsocks.eu/cashback?user_id=f9fb&template_id=d-2a93e1e0812945d6b67b6e60de0c417b )\nGet 20% discount code for the beauty collection until 31 December.", true, None),
        ("Alex, congrats on ordering your card", "View card\n\nRevolut Bank UAB, company code 304580906 and authorisation code of LB002119.\nRevolut Securities Europe UAB (company code: 305799582, address: Konstitucijos ave. 21B, Vilnius, LT-08130).", false, None),
        ("Deine Bestellung ist unterwegs", "Deine Bestellung mit der Nummer #9631553736 wurde versendet.\nHier ist die Sendungsnummer für deine Bestellung: 13309236733967\nRabattcode für deinen nächsten Einkauf: SPORT15", false, None),
        ("Ihre Rechnung", "Rechnungsnummer: 2026-48213\nKundennummer: 5512093\nBetrag: 49,90 €\nBei Fragen: Code der Rechnung angeben.", false, None),
        ("Order confirmation", "Thanks for your order 482913. Use code SAVE10 next time. Total: $59.99", true, None),
        ("Your flight LH 1234 is confirmed", "Booking code: XK9P2L. Flight LH 1234 departs at 10:45 from gate 23. Seat 14C.", false, None),
        ("Call us", "Need help with your code? Call +49 30 1234567 or 0800 123456 (free).", false, None),
        ("Newsletter", "Our dress code for the event on 12.12.2026: smart casual. Tickets 1500 left. Promo code WINTER: 25% off.", true, None),
        ("Lieferung", "Ihr Paket 00340434161094042 kommt heute. PLZ 10119 Berlin. Abholcode in der Filiale nicht nötig.", false, None),
        ("Bank transfer received", "IBAN DE89 3704 0044 0532 0130 00\nBIC COBADEFFXXX\nReference 201394 for your code of conduct training.", false, None),
        ("Security alert", "A new sign-in to your account from Chrome on Windows. Time: 2026-12-04 13:10. Location: Berlin 10115.\nIf this wasn't you, reset your password.", false, None),
        ("Mobalytics", "TFT Set 19 is live! Use creator code MOBA at checkout. 3500 players joined this week. © 2026 Mobalytics, 1234 Market St.", true, None),
        ("Your code of the week", "Weekly coding challenge #4821: write a function that sorts 10000 numbers.", true, None),
        ("Student? This one is for you!", "Get up to 7000 bonus Avios. Membership number 382910455. Code of the offer in your account.", true, None),
        ("Verify your new device", "Hi Alex, we noticed a new sign-in. Was it you? Yes, it was me / No, secure my account.\n\nLinkedIn Corporation, 1000 W Maude Ave, Sunnyvale, CA 94085. Unsubscribe.", false, None),
        ("Postcode change", "Your new postcode 94085 has been saved. Verification of your address happens by letter.", false, None),
        ("Rabatt", "Dein Gutscheincode: 4711 gilt bis 31.12. Mindestbestellwert 50 €.", true, None),
        ("Shipping update", "Tracking 1Z999AA10123456784. Your verification is complete. Order 551209 ships in 2 days.", false, None),
        ("Kontoauszug", "Ihr Kontoauszug Nr. 12 für Konto 4821093 ist da. PIN-Brief folgt separat.", false, None),
    ];

    const UNSEEN_CODES: &[Mail] = &[
        ("Verify your email", "Enter 482913 to verify your email address.", false, Some("482913")),
        ("Mã xác minh", "Mã xác minh của bạn là 482913. Mã có hiệu lực trong 10 phút.", false, Some("482913")),
        ("Ihre TAN", "Ihre TAN: 829104\nGültig für die Überweisung an Max Mustermann.", false, Some("829104")),
        ("Uber", "Your Uber code is 4821. Never share this code.", false, Some("4821")),
        ("Log in to Slack", "Use 829-104 to log in to your workspace.", false, Some("829-104")),
        ("Microsoft account", "Use 1234567 as your security code for the account.", false, Some("1234567")),
        ("Your code", "Here is your code:\n\n664 102\n\nIt expires in 15 minutes. If you didn't ask for it, ignore this mail.", false, Some("664 102")),
    ];

    const UNSEEN_NONE: &[Mail] = &[
        ("Shipped!", "Your order #482913 has shipped. Track it with the link below.", false, None),
        ("Black Friday", "Your code: SAVE20. Free shipping over 5000 points.", true, None),
        ("Your code: SAVE20", "Free shipping over 5000. Use your code at checkout.", false, None),
        ("Bonus", "Save 3000 points with code SAVE today.", true, None),
        ("Tickets", "Ticket price: 1234 CZK, booking code AB12CD.", false, None),
        ("Your PIN letter", "Never share your PIN. Questions? Call 030 1234 5678.", false, None),
        ("Order verified", "The verification of order 482913 is complete.", false, None),
        ("Welcome", "Welcome to the club! Your member code is in the app. Join 25000 members today.", true, None),
    ];

    const LETTERS: &[Mail] = &[
        ("Your requested validation information", "Verify Your Contact Information\n\nYour verification code:\n\n7BF7C5\n\nReturn to verification page\n\nUse the above verification code to validate the email address associated with your domain and/or account.", false, Some("7BF7C5")),
        ("Your sign-in code", "Your one-time code is: K7P2Q9\nIt expires in 10 minutes.", false, Some("K7P2Q9")),
        ("Bestätige deine Anmeldung", "Dein Code lautet 4XH7TQ. Gib ihn in der App ein.", false, Some("4XH7TQ")),
        ("Verify your email", "Enter this verification code to continue:\n\nAB12CD\n", false, Some("AB12CD")),
        ("Your verification code", "Your verification code is 482913.\nReference: XK29PL", false, Some("482913")),
        ("Winter sale", "Use code WINTER25 at checkout for 25% off.", false, None),
        ("Dein Gutschein", "Dein Code: SPAR20X für 20 % Rabatt im Shop.", false, None),
        ("Flugbuchungsbestätigung", "Pegasus Airlines PC1034 | Economy | Airbus A321\nBuchungscode der Fluggesellschaft: 2NMAW8", false, None),
        ("Your order", "Order code: AB12CD9\nThanks for shopping with us.", false, None),
        ("Welcome", "Your account ID is X7Y8Z9Q. Log in any time.", false, None),
        ("Weekly update", "The new M4 chip and the A18 Pro: what changed in 2026.", false, None),
        ("News from us", "Verification code: Q8W7E6\n", true, None),
        ("Party", "The dress at the door: code BLUE77 gets you in.", false, None),
    ];

    #[test]
    fn finds_real_codes() {
        check(CODES);
    }

    #[test]
    fn shows_no_code_where_there_is_none() {
        check(NONE);
    }

    #[test]
    fn holds_for_mails_it_was_not_tuned_on() {
        check(UNSEEN_CODES);
        check(UNSEEN_NONE);
    }

    #[test]
    fn lettered() {
        check(LETTERS);
    }

    /// 45 mails written by someone who never saw the detector: 15 with a code, 30 without.
    #[test]
    fn independent_set() {
        #[derive(serde::Deserialize)]
        struct Fixture {
            subject: String,
            body: String,
            bulk: bool,
            code: Option<String>,
        }
        let mails: Vec<Fixture> =
            serde_json::from_str(include_str!("../../../../Tests/InboxCoreTests/Fixtures/code-mails.json")).unwrap();
        assert_eq!(mails.len(), 45);
        let wrong: Vec<String> = mails
            .iter()
            .filter_map(|m| {
                let got = find(&m.subject, &m.body, m.bulk);
                (got != m.code).then(|| format!("{} → {got:?}, wanted {:?}", m.subject, m.code))
            })
            .collect();
        assert!(wrong.is_empty(), "{wrong:#?}");
    }

    // CoreTests.swift (CodeDetectorTests).
    #[test]
    fn finds_code_near_keyword() {
        check(&[("Your sign-in code", "Use 482913 to sign in. It expires in 10 minutes.", false, Some("482913"))]);
    }

    #[test]
    fn not_every_number_near_a_word() {
        check(&[
            // "pin" inside a word, a postcode, a job id in a link, a promo code.
            ("Shopping tips", "Your order ships to 91208 Erlangen.", false, None),
            ("New job", "Login to see it: https://jobs.example/job/91208 now", false, None),
            ("Sale", "Use promo code at checkout, ends 31.12. Order 482913", false, None),
            ("Your code", "Postcode 40219, code 552190", false, Some("552190")),
            // A newsletter needs "code" in its subject.
            ("Du passt perfekt", "Anmelden mit Code 91208 hier", true, None),
            ("Dein Anmeldecode", "Code: 448812", true, Some("448812")),
            // German compounds still count.
            ("Zugang", "Ihr Zugangscode lautet 774109", false, Some("774109")),
        ]);
    }

    #[test]
    fn keeps_spaced_codes() {
        check(&[("Verification", "Your code is 482 913", false, Some("482 913"))]);
    }

    #[test]
    fn russian_and_german() {
        check(&[
            ("Яндекс ID", "Ваш код подтверждения: 5521", false, Some("5521")),
            ("Anmeldung", "Dein Bestätigungscode lautet 778201.", false, Some("778201")),
        ]);
    }

    #[test]
    fn ignores_mail_without_keyword() {
        check(&[("Order 123456 shipped", "Total 49.90 EUR, tracking 99887766", false, None)]);
    }

    #[test]
    fn skips_years_and_prices() {
        check(&[("Your code", "© 2026 Example. Code: 3391. Price 12.50", false, Some("3391"))]);
    }

    /// A bank's legal footer: a company code, an authorisation code, a Lithuanian postcode.
    #[test]
    fn ignores_legal_footers() {
        check(&[
            (
                "Alex, congrats on ordering your card",
                "Alex, congrats on ordering your card. View card.\nRevolut Bank UAB, company code 304580906 and authorisation code of LB002119.\nRevolut Securities Europe UAB (company code: 305799582, address: Konstitucijos ave. 21B, Vilnius, LT-08130).",
                false,
                None,
            ),
            ("Your code", "Your sign-in code is 482913. Zürich, CH-8001", false, Some("482913")),
        ]);
    }

    /// A newsletter with a promo code and digits inside a hex tracking id: no sign-in code.
    #[test]
    fn ignores_ids_in_links_and_words() {
        check(&[
            (
                "Your December deals",
                "See the deals ( https://shop.example/cashback?user_id=f9fb&template_id=d-2a93e1e0812945d6b67b6e60de0c417b )\nBlack Friday Code: BF2026\nOrder ref A81234567B",
                false,
                None,
            ),
            ("Sign in", "Your code is 482913 ( https://x.example/?t=ab0812945cd )", false, Some("482913")),
        ]);
    }
}
