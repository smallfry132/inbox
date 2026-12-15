//! Keeps each account's inbox on this computer: signs in, fetches the newest mail into the store,
//! waits in IDLE for more, and tells the window when something changed. Runs on its own tokio
//! runtime so the window never waits on the network.

use crate::db::{Body, MailDb};
use crate::imap::{ImapClient, ImapError};
use crate::oauth::{Http, OAuth};
use crate::secrets::SecretStore;
use inbox_core::{MessageSummary, Role};
use inbox_core::account::Account;
use std::collections::HashSet;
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
        Ok(Self { runtime, shared: Arc::new(Shared { db: Mutex::new(db), secrets, events }) })
    }

    /// The store, for the window to read the list and kept bodies.
    pub fn db(&self) -> MutexGuard<'_, MailDb> {
        self.shared.db.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Starts keeping this account's inbox; runs until the app quits or the sign-in is refused.
    pub fn watch(&self, account: Account) {
        let shared = self.shared.clone();
        self.runtime.spawn(async move { keep(account, shared).await });
    }

    /// Signs in with Microsoft in the browser; `Added` or `AddFailed` follows.
    pub fn add_microsoft(&self, address: String) {
        let shared = self.shared.clone();
        self.runtime.spawn(async move {
            let event = match OAuth::microsoft().sign_in(&address, &Http).await {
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
    let body = Body { text: read.text, html: read.html, attachments: read.attachments };
    db(shared).save_body(&body, message)?;
    Ok(())
}
