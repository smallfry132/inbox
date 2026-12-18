//! Keeps each account's inbox on this computer: signs in, fetches the newest mail into the store,
//! waits in IDLE for more, and tells the window when something changed. Runs on its own tokio
//! runtime so the window never waits on the network.

use crate::caldav;
use crate::db::{Body, MailDb};
use crate::imap::{ImapClient, ImapError};
use crate::oauth::{Http, OAuth};
use crate::secrets::SecretStore;
use crate::smtp::SmtpClient;
use chrono::{DateTime, Utc};
use inbox_core::account::Account;
use inbox_core::organize::rules::{MailRule, RuleAction, first_match};
use inbox_core::outgoing::{OutboxItem, OutgoingMessage};
use inbox_core::{MessageSummary, Role};
use std::collections::{HashMap, HashSet};
use std::error::Error;
use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

/// What the window hears from the engine.
#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    /// Mail in the store changed: read it again.
    Changed,
    /// An account's state for the sidebar: None when it's live, else what went wrong.
    Status { account: String, problem: Option<String> },
    /// The password or the Microsoft sign-in was refused for good: trying again would only lock it.
    SignInAgain { account: String },
    /// A new account signed in; its secret is in the keyring. The window keeps it and calls `watch`.
    Added(Account),
    /// Adding an account didn't work; what to tell the person.
    AddFailed(String),
    /// A mail left the outbox.
    Sent { subject: String },
    /// A mail couldn't go; `retrying` says whether Inbox tries again by itself.
    SendFailed { subject: String, text: String, retrying: bool },
    /// Something to tell the person in passing.
    Notice(String),
    /// An attachment saved where asked, to open.
    Saved(std::path::PathBuf),
    /// A rule said this sender's mail belongs in the Feed (the window keeps the Screener).
    RuleFeed(String),
    /// A draft from the server, read whole, to go on writing.
    Draft { account: String, message: OutgoingMessage },
    /// The accounts' calendars (account email, calendar) and their events in the range asked for
    /// (calendar url, event), with what couldn't be read.
    Calendar { calendars: Vec<(String, caldav::Calendar)>, events: Vec<(String, caldav::Event)>, problems: Vec<String> },
    /// An event was added or removed: ask for the range again.
    CalendarChanged,
    /// A company domain's mail servers are a provider's with its own sign-in (its MX: Microsoft 365,
    /// Zoho, Yandex 360): sign in with that (`OAuth::named(oauth)`), not a password.
    SignsInWith { domain: String, oauth: String },
    /// An own domain's mail servers (its MX) are a known provider's (Google Workspace, iCloud, …): its servers, not a guess.
    HostedBy { domain: String, provider: inbox_core::provider::Provider },
}

/// What the window can do to a mail.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Action {
    Seen(bool),
    Flag(bool),
    Archive,
    /// To the trash; in the trash itself, gone for good.
    Delete,
}

struct Shared {
    db: Mutex<MailDb>,
    secrets: Arc<dyn SecretStore>,
    events: Sender<Event>,
    /// The accounts being watched, by id: what the outbox sends from.
    accounts: Mutex<HashMap<String, Account>>,
    /// Your rules (Settings), applied to new mail as it comes.
    rules: Mutex<Vec<MailRule>>,
}

pub struct Engine {
    runtime: tokio::runtime::Runtime,
    shared: Arc<Shared>,
}

type Failure = Box<dyn Error + Send + Sync>;

/// The newest mail on a first fill, then what came since.
const FIRST_FILL: usize = 200;
const REFILL: usize = 50;
/// Servers drop IDLE after 30 minutes at most; renewed well before.
const IDLE_FOR: Duration = Duration::from_secs(9 * 60);

impl Engine {
    pub fn new(db: MailDb, secrets: Arc<dyn SecretStore>, events: Sender<Event>) -> std::io::Result<Self> {
        let runtime = tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().thread_name("inbox-sync").build()?;
        let shared = Arc::new(Shared { db: Mutex::new(db), secrets, events, accounts: Mutex::new(HashMap::new()), rules: Mutex::new(vec![]) });
        // The outbox goes on its own: whatever is due, every couple of seconds, kept across quits.
        let outbox = shared.clone();
        // So are drafts an assistant left (`Inbox --mcp`); after a failure, not again for a minute.
        runtime.spawn(async move {
            let mut drafts_after = tokio::time::Instant::now();
            loop {
                tokio::time::sleep(Duration::from_secs(2)).await;
                send_due(&outbox).await;
                if tokio::time::Instant::now() >= drafts_after && !save_assistant_drafts(&outbox).await {
                    drafts_after = tokio::time::Instant::now() + Duration::from_secs(60);
                }
            }
        });
        Ok(Self { runtime, shared })
    }

    /// The store, for the window to read the list and kept bodies.
    pub fn db(&self) -> MutexGuard<'_, MailDb> {
        self.shared.db.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// The rules to apply to mail that comes from now on.
    pub fn set_rules(&self, rules: Vec<MailRule>) {
        *self.shared.rules.lock().unwrap_or_else(|e| e.into_inner()) = rules;
    }

    /// The password accounts' CalDAV calendars and their events in `range`, as `Event::Calendar`.
    /// Microsoft and Google have no CalDAV with a password, so OAuth accounts are left out.
    /// shortcut: discovers again on every call (a few requests per account); keep the calendar list and use ctag when it shows.
    pub fn load_calendars(&self, range: std::ops::Range<DateTime<Utc>>) {
        let shared = self.shared.clone();
        let accounts: Vec<Account> =
            shared.accounts.lock().unwrap_or_else(|e| e.into_inner()).values().filter(|a| a.oauth.is_none()).cloned().collect();
        self.runtime.spawn_blocking(move || {
            let local = inbox_core::dates::local_zone();
            let (mut calendars, mut events, mut problems) = (vec![], vec![], vec![]);
            for a in accounts {
                let Some(client) = calendar_client(&shared, &a) else { continue };
                match client.discover(&caldav::server(&a)) {
                    Ok(list) => {
                        for c in list {
                            match client.events(&c.url, range.clone(), local) {
                                Ok(found) => events.extend(found.into_iter().map(|e| (c.url.clone(), e))),
                                Err(e) => problems.push(format!("{}: {e}", c.name)),
                            }
                            calendars.push((a.email.clone(), c));
                        }
                    }
                    // A mail server without calendars: nothing to show, nothing to say.
                    Err(caldav::Error::NotFound | caldav::Error::Network(_)) if a.provider_id == "custom" => {}
                    Err(e) => problems.push(format!("{}: {e}", a.email)),
                }
            }
            let _ = shared.events.send(Event::Calendar { calendars, events, problems });
        });
    }

    /// A new event in a calendar of this account; `Event::CalendarChanged` once it's there.
    pub fn add_event(&self, account: &str, calendar: String, draft: caldav::Draft) {
        let shared = self.shared.clone();
        let account = shared.accounts.lock().unwrap_or_else(|e| e.into_inner()).values().find(|a| a.email == account).cloned();
        self.runtime.spawn_blocking(move || {
            let Some(client) = account.as_ref().and_then(|a| calendar_client(&shared, a)) else { return };
            let event = match client.create(&calendar, &draft, inbox_core::dates::local_zone(), Utc::now()) {
                Ok(_) => Event::CalendarChanged,
                Err(e) => Event::Notice(format!("Couldn't add the event: {e}")),
            };
            let _ = shared.events.send(event);
        });
    }

    /// Removes an event (the whole series for a repeating one).
    pub fn delete_event(&self, account: &str, href: String, etag: String) {
        let shared = self.shared.clone();
        let account = shared.accounts.lock().unwrap_or_else(|e| e.into_inner()).values().find(|a| a.email == account).cloned();
        self.runtime.spawn_blocking(move || {
            let Some(client) = account.as_ref().and_then(|a| calendar_client(&shared, a)) else { return };
            let event = match client.delete(&href, &etag) {
                Ok(()) => Event::CalendarChanged,
                Err(e) => Event::Notice(format!("Couldn't delete the event: {e}")),
            };
            let _ = shared.events.send(event);
        });
    }

    /// Starts keeping this account's inbox; runs until the app quits or the sign-in is refused.
    pub fn watch(&self, account: Account) {
        self.shared.accounts.lock().unwrap_or_else(|e| e.into_inner()).insert(account.id().to_string(), account.clone());
        let shared = self.shared.clone();
        self.runtime.spawn(async move { keep(account, shared).await });
    }

    /// Into the outbox: it goes after `delay` (the time Undo Send has), or later if the network is away.
    pub fn send(&self, account: &Account, message: OutgoingMessage, delay: Duration) -> anyhow::Result<()> {
        message.validate().map_err(|p| anyhow::anyhow!(p.to_string()))?;
        let after = Utc::now() + chrono::Duration::from_std(delay).unwrap_or_default();
        self.db().enqueue(&OutboxItem::new(account.id(), message, after))
    }

    /// Into the account's Drafts folder, replacing an earlier copy of the same draft (same Message-ID).
    pub fn save_draft(&self, account: &Account, message: OutgoingMessage) {
        let Some(drafts) = self.folder_for(account, Role::Drafts) else {
            let _ = self.shared.events.send(Event::Status { account: account.id().into(), problem: Some("This account has no Drafts folder.".into()) });
            return;
        };
        let (account, shared) = (account.clone(), self.shared.clone());
        self.runtime.spawn(async move {
            if let Err(e) = put_draft(&account, &message, &drafts, &shared).await {
                let _ = shared.events.send(Event::Status { account: account.id().into(), problem: Some(format!("Couldn't save the draft: {e}")) });
            }
        });
    }

    /// A mail in Drafts, written here or on another device, read whole (Cc, Bcc, attachments, what it
    /// answers) to go on writing; `Event::Draft` follows. Its attachments are kept in `files`.
    pub fn continue_draft(&self, account: &Account, message: &MessageSummary, files: std::path::PathBuf) {
        let (account, message, shared) = (account.clone(), message.clone(), self.shared.clone());
        self.runtime.spawn(async move {
            let done = async {
                let mut client = signed_in(&account, &shared).await?;
                client.select(&message.mailbox).await?;
                let raw = client.fetch_raw(message.uid, true).await?;
                client.logout().await;
                let (mut draft, names) = inbox_core::outgoing::Draft::from_server(&raw, &inbox_core::Address::new("", account.email.clone()));
                std::fs::create_dir_all(&files)?;
                let mut kept = vec![];
                for name in names {
                    if let Some(data) = inbox_core::mime::attachment(&name, &raw) {
                        let file = files.join(inbox_core::mime::safe_file_name(&name));
                        std::fs::write(&file, data)?;
                        kept.push(file);
                    }
                }
                draft.attachments = (!kept.is_empty()).then_some(kept);
                Ok::<OutgoingMessage, Failure>(draft)
            };
            let event = match done.await {
                Ok(draft) => Event::Draft { account: account.id().into(), message: draft },
                Err(e) => Event::Status { account: account.id().into(), problem: Some(format!("Couldn't open the draft: {e}")) },
            };
            let _ = shared.events.send(event);
        });
    }

    /// An attachment of a mail written into `folder` under a name every system accepts; `Saved` follows.
    pub fn save_attachment(&self, account: &Account, message: &MessageSummary, name: String, folder: std::path::PathBuf) {
        let (account, message, shared) = (account.clone(), message.clone(), self.shared.clone());
        self.runtime.spawn(async move {
            let done = async {
                let mut client = signed_in(&account, &shared).await?;
                client.select(&message.mailbox).await?;
                let raw = client.fetch_raw(message.uid, true).await?;
                client.logout().await;
                let data = inbox_core::mime::attachment(&name, &raw).ok_or_else(|| -> Failure { format!("{name} isn't in this mail any more.").into() })?;
                std::fs::create_dir_all(&folder)?;
                let file = free_name(&folder, &inbox_core::mime::safe_file_name(&name));
                std::fs::write(&file, data)?;
                Ok::<std::path::PathBuf, Failure>(file)
            };
            let event = match done.await {
                Ok(file) => Event::Saved(file),
                Err(e) => Event::Status { account: account.id().into(), problem: Some(format!("Couldn't save {name}: {e}")) },
            };
            let _ = shared.events.send(event);
        });
    }

    /// Leaves a mailing list in one step (RFC 8058): a POST to its address, nothing to visit or confirm.
    pub fn unsubscribe_one_click(&self, url: String) {
        let shared = self.shared.clone();
        self.runtime.spawn(async move {
            // The form body RFC 8058 asks for, through the same HTTPS agent as Microsoft's sign-in.
            use crate::oauth::TokenEndpoint;
            let text = match Http.post(&url, &[("List-Unsubscribe", "One-Click".to_string())]).await {
                Ok((status, _)) if (200..300).contains(&status) => "Unsubscribed. The list should stop within a few days.".to_string(),
                Ok((status, _)) => format!("The list didn't take it (HTTP {status}). Its own page may work: look for Unsubscribe in the mail."),
                Err(e) => format!("Couldn't unsubscribe: {e}"),
            };
            let _ = shared.events.send(Event::Notice(text));
        });
    }

    /// Takes a mail back out of the outbox if it hasn't gone yet (Undo Send).
    pub fn unsend(&self, id: &str) -> Option<OutgoingMessage> {
        let db = self.db();
        let item = db.outbox().ok()?.into_iter().find(|i| i.id == id && i.send_after > Utc::now())?;
        db.remove_from_outbox(id).ok()?;
        Some(item.message)
    }

    /// Asks the domain's MX records whose its mail is: `Event::SignsInWith` for a provider with its
    /// own sign-in (Microsoft 365, Zoho, Yandex 360), else `Event::HostedBy` for another provider
    /// Inbox knows. Only the domain is asked about, of the system's own resolver.
    pub fn check_domain(&self, domain: String) {
        let shared = self.shared.clone();
        self.runtime.spawn(async move {
            let hosts = crate::oauth::mx_hosts(&domain).await;
            if let Some(o) = OAuth::for_mx(&hosts) {
                let _ = shared.events.send(Event::SignsInWith { domain, oauth: o.id.into() });
            } else if let Some(provider) = inbox_core::provider::Provider::for_mx(&hosts) {
                let _ = shared.events.send(Event::HostedBy { domain, provider });
            }
        });
    }

    /// Signs in with the provider in the browser; `Added` or `AddFailed` follows.
    pub fn add_signed_in(&self, oauth: OAuth, address: String) {
        let shared = self.shared.clone();
        self.runtime.spawn(async move {
            let event = match oauth.sign_in(&address, &Http).await {
                Ok((account, refresh)) => match shared.secrets.save(account.id(), &refresh) {
                    Ok(()) => Event::Added(account),
                    Err(e) => Event::AddFailed(format!("Couldn't keep the sign-in in the keyring: {e}")),
                },
                Err(e) => Event::AddFailed(e.to_string()),
            };
            let _ = shared.events.send(event);
        });
    }

    /// Tries the app password once; only a sign-in that works is kept. `Added` or `AddFailed` follows.
    pub fn add_with_password(&self, account: Account, password: String) {
        let shared = self.shared.clone();
        self.runtime.spawn(async move {
            let mut client = ImapClient::new(&account.imap_host, account.imap_port, account.security, false);
            let tried = async {
                client.connect().await?;
                client.login(&account.username, &password).await?;
                client.logout().await;
                Ok::<(), ImapError>(())
            };
            let event = match tried.await {
                Ok(()) => match shared.secrets.save(account.id(), &password) {
                    Ok(()) => Event::Added(account),
                    Err(e) => Event::AddFailed(format!("Couldn't keep the password in the keyring: {e}")),
                },
                Err(e) => Event::AddFailed(e.to_string()),
            };
            let _ = shared.events.send(event);
        });
    }

    /// Everything of an account leaves this computer: its mail, its secret, its tokens.
    pub fn remove(&self, account: &Account) {
        let _ = self.db().remove_account(account.id());
        self.shared.secrets.delete(account.id());
        OAuth::forget(account.id());
    }

    /// Does something to a mail: here at once, on the server right after. A failure on the server
    /// shows in the account's status; the next sync puts the list back as the server has it.
    pub fn act(&self, account: Account, message: MessageSummary, action: Action) {
        let target = match action {
            Action::Archive => self.folder_for(&account, Role::Archive),
            Action::Delete => self.folder_for(&account, Role::Trash),
            _ => None,
        };
        {
            let mut db = self.db();
            let _ = match action {
                Action::Seen(on) => db.set_seen(&message, on),
                Action::Flag(on) => db.set_flagged(&message, on),
                Action::Archive | Action::Delete => db.remove(&message),
            };
        }
        let _ = self.shared.events.send(Event::Changed);
        let shared = self.shared.clone();
        self.runtime.spawn(async move {
            let done = async {
                let mut client = signed_in(&account, &shared).await?;
                client.select(&message.mailbox).await?;
                match action {
                    Action::Seen(on) => client.mark_seen(message.uid, on).await?,
                    Action::Flag(on) => client.set_flagged(message.uid, on).await?,
                    // Archive without an archive folder, or delete in the trash itself: gone for good.
                    Action::Archive | Action::Delete => match target.filter(|t| *t != message.mailbox) {
                        Some(t) => client.move_to(message.uid, &t).await?,
                        None => client.delete_permanently(message.uid).await?,
                    },
                }
                client.logout().await;
                Ok::<(), Failure>(())
            };
            if let Err(e) = done.await {
                let _ = shared.events.send(Event::Status { account: account.id().into(), problem: Some(e.to_string()) });
            }
        });
    }

    /// Fetches a folder's newest mail into the store (opened in the sidebar); `Changed` follows.
    /// The inbox is kept live by IDLE; the other folders are read when looked at, as on the Mac.
    pub fn refresh_folder(&self, account: Account, role: Role) {
        let Some(mailbox) = self.folder_for(&account, role) else { return };
        let shared = self.shared.clone();
        self.runtime.spawn(async move {
            let done = async {
                let mut client = signed_in(&account, &shared).await?;
                let total = client.select(&mailbox).await?;
                if let Some(validity) = client.uid_validity() {
                    db(&shared).reset_if_changed(account.id(), &mailbox, validity)?;
                }
                let fetched = client.fetch_recent(REFILL * 2, total, account.id()).await?;
                client.logout().await;
                let mut store = db(&shared);
                store.upsert(&fetched)?;
                let present: HashSet<u32> = fetched.iter().map(|m| m.uid).collect();
                store.delete_missing(account.id(), &mailbox, fetched.iter().map(|m| m.uid).min().unwrap_or(0), &present)?;
                Ok::<(), Failure>(())
            };
            match done.await {
                Ok(()) => { let _ = shared.events.send(Event::Changed); }
                Err(e) => { let _ = shared.events.send(Event::Status { account: account.id().into(), problem: Some(e.to_string()) }); }
            }
        });
    }

    /// The account's folder for a role (Archive, Trash), as the server listed it.
    fn folder_for(&self, account: &Account, role: Role) -> Option<String> {
        self.db().folders().ok()?.into_iter().find(|f| f.account == account.id() && f.role == Some(role)).map(|f| f.name)
    }

    /// Fetches a mail's body if it isn't kept yet; `Changed` follows when it's in the store.
    pub fn open(&self, account: Account, message: MessageSummary) {
        if self.db().body(&message).ok().flatten().is_some() {
            return;
        }
        let shared = self.shared.clone();
        self.runtime.spawn(async move {
            match fetch_body(&account, &message, &shared).await {
                Ok(()) => {
                    let _ = shared.events.send(Event::Changed);
                }
                Err(e) => {
                    let _ = shared.events.send(Event::Status { account: account.id().into(), problem: Some(e.to_string()) });
                }
            }
        });
    }
}

fn db(shared: &Shared) -> MutexGuard<'_, MailDb> {
    shared.db.lock().unwrap_or_else(|e| e.into_inner())
}

/// The account's sign-in: its app password, or a fresh Microsoft access token from the kept refresh token.
async fn credential(account: &Account, shared: &Shared) -> Result<String, Failure> {
    let Some(secret) = shared.secrets.secret(account.id()) else {
        return Err(Box::new(ImapError::Refused("No password in the keyring.".into())));
    };
    if account.oauth.is_some() {
        Ok(OAuth::access_token(account, &secret, &Http, shared.secrets.as_ref()).await?)
    } else {
        Ok(secret)
    }
}

async fn signed_in(account: &Account, shared: &Shared) -> Result<ImapClient, Failure> {
    let mut client = ImapClient::new(&account.imap_host, account.imap_port, account.security, account.oauth.is_some());
    client.connect().await?;
    let secret = credential(account, shared).await?;
    if let Err(e) = client.login(&account.username, &secret).await {
        // A refused access token isn't kept; the next try asks Microsoft for a new one.
        if account.oauth.is_some() {
            OAuth::drop_access_token(account.id(), &secret);
        }
        return Err(Box::new(e));
    }
    Ok(client)
}

/// One account, for as long as the app runs: a session, and after a failure another, waiting
/// longer each time (5 s up to 5 min). A refused sign-in stops it until the person signs in again.
async fn keep(account: Account, shared: Arc<Shared>) {
    let mut wait = Duration::from_secs(5);
    loop {
        let result = session(&account, &shared).await;
        let Err(e) = result else { continue };
        if ImapError::refuses_sign_in(e.as_ref()) {
            let _ = shared.events.send(Event::SignInAgain { account: account.id().into() });
            return;
        }
        let _ = shared.events.send(Event::Status { account: account.id().into(), problem: Some(e.to_string()) });
        tokio::time::sleep(wait).await;
        wait = (wait * 2).min(Duration::from_secs(300));
    }
}

/// Signed in once: folders, then the inbox filled and kept fresh with IDLE until the connection drops.
async fn session(account: &Account, shared: &Shared) -> Result<(), Failure> {
    let mut client = signed_in(account, shared).await?;
    let id = account.id().to_string();
    let folders = client.folders(&id).await?;
    db(shared).save_folders(&folders, &id)?;
    let _ = shared.events.send(Event::Status { account: id.clone(), problem: None });
    loop {
        let total = client.select("INBOX").await?;
        if let Some(validity) = client.uid_validity() {
            db(shared).reset_if_changed(&id, "INBOX", validity)?;
        }
        let first = db(shared).count(&id, "INBOX")? == 0;
        let had = db(shared).uids(&id, "INBOX")?;
        let fetched = client.fetch_recent(if first { FIRST_FILL } else { REFILL }, total, &id).await?;
        {
            let mut store = db(shared);
            store.upsert(&fetched)?;
            // The fetch covers every UID from its lowest up: any kept in that range and not fetched is gone.
            if let Some(lowest) = fetched.iter().map(|m| m.uid).min() {
                let present: HashSet<u32> = fetched.iter().map(|m| m.uid).collect();
                store.delete_missing(&id, "INBOX", lowest, &present)?;
            } else if total == 0 {
                store.delete_missing(&id, "INBOX", 0, &HashSet::new())?;
            }
        }
        // Rules act on mail that's new since the last look; a first fill is left as it is.
        if !first {
            let new: Vec<&MessageSummary> = fetched.iter().filter(|m| !had.contains(&m.uid)).collect();
            apply_rules(&mut client, account, &new, shared).await;
        }
        let _ = shared.events.send(Event::Changed);
        client.idle(IDLE_FOR, None).await?;
    }
}

async fn fetch_body(account: &Account, message: &MessageSummary, shared: &Shared) -> Result<(), Failure> {
    // shortcut: a connection per opened mail; share the session's when opening feels slow.
    let mut client = signed_in(account, shared).await?;
    client.select(&message.mailbox).await?;
    let raw = client.fetch_raw(message.uid, false).await?;
    client.logout().await;
    let read = inbox_core::mime::body(&raw);
    let body = Body { text: read.text, html: read.html, attachments: read.attachments, calendar: read.calendar,
                      auth: read.auth, unsubscribe: read.unsubscribe };
    db(shared).save_body(&body, message)?;
    Ok(())
}

async fn put_draft(account: &Account, message: &OutgoingMessage, drafts: &str, shared: &Shared) -> Result<(), Failure> {
    let raw = message.rfc822(Utc::now(), true).map_err(|p| -> Failure { p.to_string().into() })?;
    let mut client = signed_in(account, shared).await?;
    client.select(drafts).await?;
    client.save_draft(&raw, &message.message_id, drafts).await?;
    client.logout().await;
    Ok(())
}

/// Drafts an assistant queued, into their account's Drafts; each leaves the queue only once it's there.
/// False when one couldn't be saved (it stays queued). Accounts not watched (yet) wait.
async fn save_assistant_drafts(shared: &Shared) -> bool {
    let Ok(queued) = db(shared).assistant_drafts() else { return true };
    for (id, account, message) in queued {
        let account = shared.accounts.lock().unwrap_or_else(|e| e.into_inner()).get(&account).cloned();
        let Some(account) = account else { continue };
        let folders = db(shared).folders().unwrap_or_default();
        let Some(drafts) = folders.into_iter().find(|f| f.account == account.id() && f.role == Some(Role::Drafts)).map(|f| f.name) else {
            continue;
        };
        if let Err(e) = put_draft(&account, &message, &drafts, shared).await {
            let _ = shared.events.send(Event::Status { account: account.id().into(), problem: Some(format!("Couldn't save the assistant's draft: {e}")) });
            return false;
        }
        let _ = db(shared).remove_assistant_draft(&id);
        let _ = shared.events.send(Event::Changed);
    }
    true
}

/// Every outbox mail that's due and not stopped, one by one.
async fn send_due(shared: &Shared) {
    let due: Vec<OutboxItem> = match db(shared).outbox() {
        Ok(items) => items.into_iter().filter(|i| !i.failed && i.send_after <= Utc::now()).collect(),
        Err(_) => return,
    };
    for item in due {
        let account = shared.accounts.lock().unwrap_or_else(|e| e.into_inner()).get(&item.account).cloned();
        let Some(account) = account else { continue };
        let subject = item.message.subject.clone();
        match deliver(&account, &item.message, shared).await {
            Ok(()) => {
                let _ = db(shared).remove_from_outbox(&item.id);
                forget_draft(&account, &item.message.message_id, shared).await;
                let _ = shared.events.send(Event::Sent { subject });
            }
            Err(e) => {
                // A refusal that retrying won't fix waits for the person; anything else tries again later.
                let permanent = e.downcast_ref::<crate::smtp::SmtpError>().is_some_and(|s| s.is_permanent())
                    || ImapError::refuses_sign_in(e.as_ref());
                let wait = chrono::Duration::seconds(60 * (1 << item.attempts.min(5)) as i64);
                let _ = db(shared).record_failure(&item.id, &e.to_string(), Utc::now() + wait, permanent);
                let _ = shared.events.send(Event::SendFailed { subject, text: e.to_string(), retrying: !permanent });
            }
        }
        let _ = shared.events.send(Event::Changed);
    }
}

/// Over SMTP; then a copy in Sent where the provider doesn't file one itself.
async fn deliver(account: &Account, message: &OutgoingMessage, shared: &Shared) -> Result<(), Failure> {
    let raw = message.rfc822(Utc::now(), false).map_err(|p| -> Failure { p.to_string().into() })?;
    let mut smtp = SmtpClient::new(&account.smtp_host, account.smtp_port, account.smtp_security(), account.oauth.is_some());
    smtp.connect().await?;
    let secret = credential(account, shared).await?;
    smtp.login(&account.username, &secret).await?;
    smtp.send(&message.from.email, &message.recipients(), &raw).await?;
    smtp.quit().await;
    if !account.server_keeps_sent_copy() {
        // shortcut: a failed copy to Sent isn't retried (the mail itself went); the Mac does the same.
        if let Ok(mut client) = signed_in(account, shared).await
            && let Ok(Some(sent)) = client.sent_mailbox().await
        {
            let _ = client.append(&raw, &sent, "\\Seen").await;
            client.logout().await;
        }
    }
    Ok(())
}

/// Sent: a copy of it in Drafts (saved earlier, here or elsewhere) is removed. Best effort.
async fn forget_draft(account: &Account, message_id: &str, shared: &Shared) {
    let drafts = db(shared).folders().ok().and_then(|f| f.into_iter().find(|f| f.account == account.id() && f.role == Some(Role::Drafts)));
    let Some(drafts) = drafts else { return };
    if let Ok(mut client) = signed_in(account, shared).await {
        if client.select(&drafts.name).await.is_ok() {
            let _ = client.delete_drafts(message_id).await;
        }
        client.logout().await;
    }
}

/// "plan.pdf", or "plan 2.pdf" when that's taken: a download never replaces a file.
fn free_name(folder: &std::path::Path, name: &str) -> std::path::PathBuf {
    let first = folder.join(name);
    if !first.exists() {
        return first;
    }
    let (stem, ext) = match name.rsplit_once('.') {
        Some((stem, ext)) if !stem.is_empty() => (stem, format!(".{ext}")),
        _ => (name, String::new()),
    };
    (2..).map(|n| folder.join(format!("{stem} {n}{ext}"))).find(|p| !p.exists()).unwrap_or(first)
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_download_never_replaces_a_file() {
        let dir = std::env::temp_dir().join(format!("inbox-free-name-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        assert_eq!(super::free_name(&dir, "plan.pdf"), dir.join("plan.pdf"));
        std::fs::write(dir.join("plan.pdf"), b"x").unwrap();
        assert_eq!(super::free_name(&dir, "plan.pdf"), dir.join("plan 2.pdf"));
        std::fs::write(dir.join("plan 2.pdf"), b"x").unwrap();
        assert_eq!(super::free_name(&dir, "plan.pdf"), dir.join("plan 3.pdf"));
        assert_eq!(super::free_name(&dir, "README"), dir.join("README"));
        let _ = std::fs::remove_dir_all(dir);
    }
}

/// The first rule that matches each new mail, done on the selected INBOX connection. A Move to a folder
/// the account doesn't have does nothing (as on the Mac); a failure is shown, the mail stays.
async fn apply_rules(client: &mut ImapClient, account: &Account, new: &[&MessageSummary], shared: &Shared) {
    let rules = shared.rules.lock().unwrap_or_else(|e| e.into_inner()).clone();
    if rules.is_empty() || new.is_empty() {
        return;
    }
    let folders: Vec<inbox_core::Folder> =
        db(shared).folders().unwrap_or_default().into_iter().filter(|f| f.account == account.id()).collect();
    for m in new {
        let Some(rule) = first_match(&rules, m) else { continue };
        let done = match rule.action {
            RuleAction::MarkRead if !m.seen => client.mark_seen(m.uid, true).await.map(|_| db(shared).set_seen(m, true).ok()),
            RuleAction::MarkRead => continue,
            RuleAction::Feed => {
                let _ = shared.events.send(Event::RuleFeed(m.from.email.clone()));
                continue;
            }
            RuleAction::Archive | RuleAction::Move => {
                let target = match rule.action {
                    RuleAction::Archive => folders.iter().find(|f| f.role == Some(Role::Archive)),
                    _ => folders.iter().find(|f| rule.folder.as_deref().is_some_and(|name| f.display.eq_ignore_ascii_case(name))),
                };
                let Some(target) = target else { continue };
                client.move_to(m.uid, &target.name).await.map(|_| db(shared).remove(m).ok())
            }
        };
        if let Err(e) = done {
            let _ = shared.events.send(Event::Status { account: account.id().into(), problem: Some(format!("A rule couldn't act: {e}")) });
        }
    }
}

/// A CalDAV client signed in with the account's app password, if it has one.
fn calendar_client(shared: &Shared, account: &Account) -> Option<caldav::Client> {
    if account.oauth.is_some() {
        return None;
    }
    let password = shared.secrets.secret(account.id())?;
    Some(caldav::Client::new(caldav::Auth::Basic { user: account.username.clone(), password }))
}
