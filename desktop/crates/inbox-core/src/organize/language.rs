//! Which language a mail is in, and whether that's one the reader has set their system to
//! (MailLanguage.swift; the Mac asks NaturalLanguage, here it's scripts and common words).

use crate::reading::preview;

/// "de", "ru", "vi", "zh-Hans"… or None when the text is too short or mixed to tell.
pub fn detect(text: &str) -> Option<String> {
    // Without the invisible padding newsletters carry: "&#847;&zwnj;" read as Slovak.
    let head: String = text.chars().take(6000).collect();
    let sample: String = preview::clean(&head).chars().take(2000).collect();
    if sample.split_whitespace().count() < 4 && sample.chars().count() < 12 {
        return None;
    }
    guess(&sample).map(str::to_string)
}

// shortcut: script counts plus a few common words per language, where the Mac has a trained model;
// a crate like whatlang would tell more languages apart.
fn guess(sample: &str) -> Option<&'static str> {
    let mut scripts = [0usize; 9]; // latin, cyrillic, greek, arabic, hebrew, han, kana, hangul, thai
    for c in sample.chars().filter(|c| c.is_alphabetic()) {
        let i = match c as u32 {
            0x0400..=0x052F => 1,
            0x0370..=0x03FF => 2,
            0x0600..=0x06FF => 3,
            0x0590..=0x05FF => 4,
            0x4E00..=0x9FFF | 0x3400..=0x4DBF => 5,
            0x3040..=0x30FF => 6,
            0xAC00..=0xD7AF | 0x1100..=0x11FF => 7,
            0x0E00..=0x0E7F => 8,
            _ if c.is_ascii_alphabetic() || ('\u{C0}'..='\u{24F}').contains(&c) || ('\u{1E00}'..='\u{1EFF}').contains(&c) => 0,
            _ => continue,
        };
        scripts[i] += 1;
    }
    let total: usize = scripts.iter().sum();
    if scripts[6] > 0 && (scripts[5] + scripts[6]) * 10 >= total * 6 {
        return Some("ja");
    }
    let (top, count) = scripts.iter().enumerate().max_by_key(|(_, n)| **n)?;
    if *count == 0 || count * 10 < total * 6 {
        return None;
    }
    match top {
        1 => Some(if sample.contains(['і', 'ї', 'є', 'ґ', 'І', 'Ї', 'Є', 'Ґ']) { "uk" } else { "ru" }),
        2 => Some("el"),
        3 => Some("ar"),
        4 => Some("he"),
        5 => Some("zh-Hans"),
        7 => Some("ko"),
        8 => Some("th"),
        _ => latin(sample),
    }
}

/// Vietnamese by its letters; others by words no other of them uses.
fn latin(sample: &str) -> Option<&'static str> {
    const VIETNAMESE: &str = "ăđơưạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ";
    let lower = sample.to_lowercase();
    if lower.chars().filter(|c| VIETNAMESE.contains(*c)).count() >= 3 {
        return Some("vi");
    }
    const WORDS: &[(&str, &[&str])] = &[
        ("en", &["the", "and", "you", "your", "is", "are", "was", "will", "to", "of", "for", "with", "this", "that", "have", "has", "be", "it", "we", "our", "how", "did", "could", "thanks", "please"]),
        ("de", &["und", "der", "die", "das", "ist", "nicht", "mit", "für", "sie", "ich", "du", "ein", "eine", "zu", "von", "auf", "wurde", "bei", "dir", "deine", "dein", "heute", "kommt", "wir", "uns", "ihr", "ihre", "auch"]),
        ("fr", &["le", "les", "et", "est", "vous", "votre", "nous", "pour", "dans", "une", "des", "du", "pas", "sur", "avec", "qui", "sont", "merci", "bonjour"]),
        ("es", &["el", "los", "las", "y", "usted", "para", "con", "por", "del", "hola", "gracias", "pedido", "muy", "pero", "como", "su", "sus"]),
        ("it", &["il", "gli", "della", "delle", "sono", "grazie", "ciao", "questo", "questa", "nel", "alla", "è", "ordine"]),
        ("pt", &["não", "você", "seu", "sua", "obrigado", "olá", "muito", "também", "são", "os", "uma"]),
        ("nl", &["het", "een", "niet", "zijn", "voor", "met", "wij", "jij", "bedankt", "ook", "bestelling"]),
    ];
    let words: Vec<&str> = lower.split(|c: char| !c.is_alphabetic()).filter(|w| !w.is_empty()).collect();
    let scores: Vec<(&str, usize)> =
        WORDS.iter().map(|(code, list)| (*code, words.iter().filter(|w| list.contains(w)).count())).collect();
    let hits: usize = scores.iter().map(|(_, n)| n).sum();
    let (code, best) = scores.into_iter().max_by_key(|(_, n)| *n)?;
    (best >= 2 && best * 10 >= hits * 6).then_some(code)
}

/// Not one of the reader's languages ("en-US", "vi-VN", "zh-Hans-CN"…), compared by language only.
pub fn is_foreign(code: &str, preferred: &[&str]) -> bool {
    let base = base(code);
    !preferred.iter().any(|p| self::base(p) == base)
}

/// The same language, region and script aside: "zh-Hans" and "zh", "en-US" and "en".
pub fn same(a: &str, b: &str) -> bool {
    base(a) == base(b)
}

/// "zh-Hans-CN" → "zh", "en-US" → "en".
fn base(code: &str) -> String {
    code.to_lowercase().split(['-', '_']).find(|s| !s.is_empty()).unwrap_or("").to_string()
}

/// Paragraphs to translate one by one (keeps the layout), and how to put them back.
pub fn paragraphs(text: &str) -> Vec<String> {
    text.replace("\r\n", "\n").split("\n\n").map(str::to_string).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    // MailLanguageTests.swift
    #[test]
    fn tells_languages_apart() {
        assert_eq!(detect("Hallo Quang, deine Bestellung wurde heute versandt und kommt morgen bei dir an.").as_deref(), Some("de"));
        assert_eq!(detect("Здравствуйте! Ваш заказ отправлен и будет доставлен завтра.").as_deref(), Some("ru"));
        assert_eq!(detect("Xin chào, đơn hàng của bạn đã được gửi và sẽ đến vào ngày mai.").as_deref(), Some("vi"));
        assert_eq!(detect("Your order has shipped and will arrive tomorrow, thanks for shopping.").as_deref(), Some("en"));
        assert_eq!(detect("OK"), None);
    }

    #[test]
    fn foreign_means_not_one_of_the_readers_languages() {
        let mine = ["en-US", "vi-US"];
        assert!(is_foreign("de", &mine));
        assert!(!is_foreign("vi", &mine));
        assert!(!is_foreign("en", &mine));
        assert!(!is_foreign("zh-Hans", &["zh-Hans-CN"]));
        assert_eq!(paragraphs("A\r\n\r\nB\n\nC"), ["A", "B", "C"]);
        assert!(same("zh", "zh-Hans"));
        // A newsletter's invisible padding isn't Slovak.
        let padded = format!(
            "Hello, lets review how you did last week. We spotted cashback you could have earned. {}",
            "&#847;&zwnj; ".repeat(200)
        );
        assert_eq!(detect(&padded).as_deref(), Some("en"));
        assert!(!same("en", "vi"));
    }
}
