//! Where Inbox keeps its things on this computer: the account list (no secrets; those are in the
//! keyring) and the mail store. Demo mode (INBOX_DEMO=1) keeps everything in memory.

use inbox_core::account::Account;
use inbox_core::organize::rules::{MailRule, RuleAction, RuleField};
use inbox_core::outgoing::{MailTemplate, Snippet};
use inbox_core::organize::screener::Screener;
use inbox_core::{Provider, demo};
use inbox_mail::{Body, MailDb};
use std::path::PathBuf;

pub fn demo() -> bool {
    std::env::var("INBOX_DEMO").is_ok_and(|v| v == "1")
}

/// "Inbox" on Windows and Linux. On a Mac (where this build is only developed) the Mac app owns
/// ~/Library/Application Support/Inbox and the keychain's "Inbox" items, so this one keeps apart.
pub const NAME: &str = if cfg!(target_os = "macos") { "Inbox Desktop" } else { "Inbox" };

/// %APPDATA%\Inbox on Windows, ~/.config/Inbox on Linux.
fn folder() -> PathBuf {
    dirs::config_dir().unwrap_or_else(std::env::temp_dir).join(NAME)
}

/// The data folder for the mail store: %LOCALAPPDATA%\Inbox, ~/.local/share/Inbox.
fn data_folder() -> PathBuf {
    dirs::data_local_dir().unwrap_or_else(std::env::temp_dir).join(NAME)
}

pub fn accounts() -> Vec<Account> {
    if demo() {
        // Made-up accounts for the made-up mail: never watched, nothing in the keyring.
        return demo::accounts().iter().filter_map(|a| Provider::detect(a.email).map(|p| Account::new(a.email, &p, ""))).collect();
    }
    std::fs::read(folder().join("accounts.json")).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default()
}

pub fn save_accounts(accounts: &[Account]) -> anyhow::Result<()> {
    if demo() {
        return Ok(());
    }
    std::fs::create_dir_all(folder())?;
    let path = folder().join("accounts.json");
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(accounts)?)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// A folder of its own for a draft's attachments, read back from the server.
pub fn draft_files() -> PathBuf {
    data_folder().join("Drafts").join(format!("{:x}", std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_nanos()))
}

/// Your Yes, Feed and No for new senders, and the VIPs (the Mac's JSON). A first launch starts it now,
/// so the mail already here counts as known and the Screener starts empty.
pub fn screener() -> Screener {
    if demo() {
        // The made-up senders are known, the newsletter is in the Feed, and Jo writes for the first time.
        let mut s = Screener::new(chrono::Utc::now() - chrono::Duration::days(30));
        for m in demo::mails() {
            let verdict = match m.summary.from.email.as_str() {
                "jo@okafor.example" => continue,
                "hello@fieldnotes.example" => inbox_core::organize::screener::Verdict::Feed,
                _ => inbox_core::organize::screener::Verdict::Yes,
            };
            s.verdicts.insert(m.summary.from.email.to_lowercase(), verdict);
        }
        return s;
    }
    let path = folder().join("screener.json");
    if let Some(kept) = std::fs::read(&path).ok().and_then(|d| serde_json::from_slice(&d).ok()) {
        return kept;
    }
    let fresh = Screener::new(chrono::Utc::now());
    let _ = save_screener(&fresh);
    fresh
}

pub fn save_screener(screener: &Screener) -> anyhow::Result<()> {
    if demo() {
        return Ok(());
    }
    std::fs::create_dir_all(folder())?;
    let path = folder().join("screener.json");
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(screener)?)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// Your rules, in order (the Mac's JSON); the first that matches a new mail acts.
pub fn rules() -> Vec<MailRule> {
    if demo() {
        return vec![MailRule::new(RuleField::From, "github", RuleAction::MarkRead, None)];
    }
    std::fs::read(folder().join("rules.json")).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default()
}

pub fn save_rules(rules: &[MailRule]) -> anyhow::Result<()> {
    if demo() {
        return Ok(());
    }
    std::fs::create_dir_all(folder())?;
    let path = folder().join("rules.json");
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(rules)?)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// Snoozed mails (id → when they come back) and the ones that came back (id → when), as on the Mac.
pub type Times = std::collections::HashMap<String, chrono::DateTime<chrono::Utc>>;

pub fn times(name: &str) -> Times {
    if demo() {
        return Times::new();
    }
    std::fs::read(folder().join(format!("{name}.json"))).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default()
}

pub fn save_times(name: &str, times: &Times) -> anyhow::Result<()> {
    if demo() {
        return Ok(());
    }
    std::fs::create_dir_all(folder())?;
    let path = folder().join(format!("{name}.json"));
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(times)?)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// Snippets (;;key → text) and templates (whole mails to start from), in the Mac's JSON.
pub fn snippets() -> Vec<Snippet> {
    if demo() {
        return vec![
            Snippet::new("Studio address", "addr", "Studio Rivera, Harbour Street 4, 20457 Hamburg"),
            Snippet::new("Thanks", "ty", "Thanks a lot, that helps!"),
        ];
    }
    load_json("snippets.json")
}

pub fn templates() -> Vec<MailTemplate> {
    if demo() {
        return vec![MailTemplate::new("Meeting follow-up", "Following up on our meeting", "Hi {name},\n\nthanks for the time on {date}. Here's what we agreed:\n\n")];
    }
    load_json("templates.json")
}

pub fn save_snippets(list: &[Snippet]) -> anyhow::Result<()> {
    save_json("snippets.json", list)
}

pub fn save_templates(list: &[MailTemplate]) -> anyhow::Result<()> {
    save_json("templates.json", list)
}

fn load_json<T: serde::de::DeserializeOwned + Default>(name: &str) -> T {
    std::fs::read(folder().join(name)).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default()
}

fn save_json<T: serde::Serialize + ?Sized>(name: &str, value: &T) -> anyhow::Result<()> {
    if demo() {
        return Ok(());
    }
    std::fs::create_dir_all(folder())?;
    let path = folder().join(name);
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(value)?)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// What the person chose in Settings (the Mac's General, Opening mail and Your name).
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(default)]
pub struct Settings {
    /// Shown with the address in From.
    pub name: String,
    /// Added under a new mail and above a reply's quote.
    pub signature: String,
    /// Undo Send's time; 0 sends at once.
    pub undo_seconds: u64,
    /// Load images from the web in every mail (off: senders can't see when you opened it).
    pub web_images: bool,
    /// Let AI assistants (MCP apps) search and read mail and leave drafts. Off unless turned on.
    pub assistants: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Settings { name: String::new(), signature: String::new(), undo_seconds: 5, web_images: false, assistants: false }
    }
}

pub fn settings() -> Settings {
    if demo() {
        // Made-up mail only, so the assistant interface is on here, to try it.
        return Settings { name: "Alex Rivera".into(), assistants: true, ..Settings::default() };
    }
    std::fs::read(folder().join("settings.json")).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default()
}

pub fn save_settings(settings: &Settings) -> anyhow::Result<()> {
    if demo() {
        return Ok(());
    }
    std::fs::create_dir_all(folder())?;
    let path = folder().join("settings.json");
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(settings)?)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// The mail store; in demo mode an in-memory one filled with the made-up mail.
pub fn open_db() -> anyhow::Result<MailDb> {
    if !demo() {
        return MailDb::open(&data_folder().join("mail.sqlite").to_string_lossy());
    }
    let mut db = MailDb::open(":memory:")?;
    let mails = demo::mails();
    db.upsert(&mails.iter().map(|m| m.summary.clone()).collect::<Vec<_>>())?;
    for m in &mails {
        db.save_body(&Body { text: m.body.clone(), html: m.html.clone(), attachments: vec![], calendar: m.calendar.clone(),
            // The newsletter's sender checks out and it can be left in one click; the rest says nothing.
            auth: (m.summary.uid == 6).then(|| inbox_core::mime::AuthResult { verdict: Some(inbox_core::mime::Verdict::Verified), ..Default::default() }),
            unsubscribe: (m.summary.uid == 6).then(|| inbox_core::mime::Unsubscribe { one_click: Some("https://fieldnotes.example/u/1".into()), ..Default::default() }) }, &m.summary)?;
    }
    Ok(db)
}
