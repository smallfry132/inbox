//! Where Inbox keeps its things on this computer: the account list (no secrets; those are in the
//! keyring) and the mail store. Demo mode (INBOX_DEMO=1) keeps everything in memory.

use inbox_core::account::Account;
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

/// The mail store; in demo mode an in-memory one filled with the made-up mail.
pub fn open_db() -> anyhow::Result<MailDb> {
    if !demo() {
        return MailDb::open(&data_folder().join("mail.sqlite").to_string_lossy());
    }
    let mut db = MailDb::open(":memory:")?;
    let mails = demo::mails();
    db.upsert(&mails.iter().map(|m| m.summary.clone()).collect::<Vec<_>>())?;
    for m in &mails {
        db.save_body(&Body { text: m.body.clone(), html: m.html.clone(), attachments: vec![] }, &m.summary)?;
    }
    Ok(db)
}
