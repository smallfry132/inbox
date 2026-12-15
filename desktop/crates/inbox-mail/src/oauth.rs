//! A provider's own sign-in (OAuth 2 with PKCE) for the mail it serves, the only way some let a
//! mail app in (port of OAuth.swift and MX.swift). The refresh token sits in the keyring where an
//! app password would; access tokens live an hour, in memory only. Another provider is one more
//! constructor here, in `all`.
//!
//! The Mac catches the sign-in page's redirect with its own URL scheme; Windows and Linux can't
//! register one easily, so here the page comes back to a one-shot listener on
//! `http://localhost:<port>` (Microsoft's loopback redirect for desktop apps).

use std::collections::{HashMap, HashSet};
use std::fmt;
use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant};

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use inbox_core::Provider;
use inbox_core::account::Account;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use url::Url;

use crate::imap::ImapError;
use crate::secrets::SecretStore;

/// One provider's sign-in.
#[derive(Clone, Debug)]
pub struct OAuth {
    pub id: &'static str,
    pub name: &'static str,
    /// Where /authorize and /token live.
    endpoint: &'static str,
    scopes: &'static str,
    /// The environment variable naming another app registration.
    client_id_env: &'static str,
    /// The app registration Inbox ships with, unless the environment names another.
    built_in_client_id: Option<&'static str>,
    /// Providers (Provider.id) whose addresses always sign in this way.
    provider_ids: &'static [&'static str],
    /// MX hosts that give away a domain this provider serves (a company's own domain).
    mx_suffixes: &'static [&'static str],
    /// The account, with its servers, for the address that signed in.
    account: fn(&str) -> Account,
}

/// One sign-in: the page to show, and what's needed to finish it.
#[derive(Clone, Debug)]
pub struct SignIn {
    pub url: String,
    client_id: String,
    verifier: String,
    state: String,
    redirect: String,
}

/// What a token endpoint answers (RFC 6749 §5.1).
#[derive(Clone, Debug, Deserialize)]
pub struct Token {
    pub access_token: String,
    pub expires_in: u64,
    pub refresh_token: Option<String>,
    pub id_token: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Failure {
    pub text: String,
    /// The provider no longer takes the refresh token (run out, revoked, needs MFA again): only
    /// signing in again helps.
    pub sign_in_again: bool,
    /// The provider's error and AADSTS number, without its text (which can name the user).
    pub code: String,
}

impl Failure {
    fn new(text: impl Into<String>) -> Self {
        Failure { text: text.into(), ..Default::default() }
    }
}

impl fmt::Display for Failure {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.text)
    }
}

impl std::error::Error for Failure {}

pub type PostFuture<'a> = Pin<Box<dyn Future<Output = Result<(u16, Vec<u8>), String>> + Send + 'a>>;

/// Where a form is POSTed: the provider's /token over HTTPS, or a scripted answer in tests.
pub trait TokenEndpoint: Send + Sync {
    /// The status and body, or why nothing came back.
    fn post<'a>(&'a self, url: &'a str, form: &'a [(&'a str, String)]) -> PostFuture<'a>;
}

/// The real thing: ureq over rustls (ring, Mozilla's roots, as IMAP), on a blocking thread.
pub struct Http;

impl TokenEndpoint for Http {
    fn post<'a>(&'a self, url: &'a str, form: &'a [(&'a str, String)]) -> PostFuture<'a> {
        let url = url.to_string();
        let form: Vec<(String, String)> = form.iter().map(|(k, v)| (k.to_string(), v.clone())).collect();
        Box::pin(async move {
            tokio::task::spawn_blocking(move || {
                static AGENT: LazyLock<ureq::Agent> = LazyLock::new(|| {
                    // ring as IMAP has it: no cmake or NASM; its post-quantum gap is why it's deprecated.
                    #[allow(deprecated)]
                    let tls = ureq::tls::TlsConfig::builder()
                        .provider(ureq::tls::TlsProvider::Rustls)
                        .unversioned_rustls_crypto_provider(Arc::new(tokio_rustls::rustls::crypto::ring::default_provider()))
                        .build();
                    ureq::Agent::config_builder()
                        .tls_config(tls)
                        .http_status_as_error(false)
                        .timeout_global(Some(Duration::from_secs(30)))
                        .build()
                        .into()
                });
                let mut response = AGENT.post(&url).send_form(form).map_err(|e| e.to_string())?;
                let status = response.status().as_u16();
                let body = response.body_mut().read_to_vec().map_err(|e| e.to_string())?;
                Ok((status, body))
            })
            .await
            .map_err(|e| e.to_string())?
        })
    }
}

impl OAuth {
    /// Microsoft Entra, "personal and work accounts", a public client with `http://localhost` under
    /// "Mobile and desktop applications". Outlook.com and Microsoft 365 share the servers.
    pub fn microsoft() -> Self {
        OAuth {
            id: "microsoft",
            name: "Microsoft",
            endpoint: "https://login.microsoftonline.com/common/oauth2/v2.0/",
            scopes: "offline_access openid email https://outlook.office.com/IMAP.AccessAsUser.All https://outlook.office.com/SMTP.Send",
            client_id_env: "INBOX_MICROSOFT_CLIENT_ID",
            built_in_client_id: Some("f1027c76-203c-4f6a-b684-d1e350ce1b5e"),
            provider_ids: &["outlook"],
            mx_suffixes: &["mail.protection.outlook.com", "mx.microsoft"],
            account: |email| {
                let mut a = Account::new(email, &Provider::outlook(), "");
                a.smtp_host = "smtp.office365.com".into();
                a.smtp_port = 587;
                a.oauth = Some("microsoft".into());
                a
            },
        }
    }

    pub fn all() -> [OAuth; 1] {
        [Self::microsoft()]
    }

    /// The environment's app registration, else the built-in one.
    pub fn client_id(&self) -> Option<String> {
        std::env::var(self.client_id_env).ok().filter(|s| !s.is_empty()).or(self.built_in_client_id.map(Into::into))
    }

    /// The sign-in for a provider's addresses (Outlook.com), if this copy of Inbox has one.
    pub fn for_provider(provider_id: &str) -> Option<OAuth> {
        Self::all().into_iter().find(|o| o.provider_ids.contains(&provider_id) && o.client_id().is_some())
    }

    /// The sign-in for a domain whose mail servers (MX) are a provider's, if this copy has one.
    pub fn for_mx(hosts: &[String]) -> Option<OAuth> {
        Self::all().into_iter().find(|o| o.client_id().is_some() && o.serves(hosts))
    }

    pub fn serves(&self, hosts: &[String]) -> bool {
        hosts.iter().any(|host| self.mx_suffixes.iter().any(|s| host == s || host.ends_with(&format!(".{s}"))))
    }

    /// The account for an address, with this provider's servers.
    pub fn account(&self, email: &str) -> Account {
        (self.account)(email)
    }

    /// `address`, if typed already, fills in the provider's page; `redirect` is where it comes back.
    pub fn start(&self, client_id: &str, address: &str, redirect: &str) -> SignIn {
        let verifier = random();
        let state = random();
        let mut query = vec![
            ("client_id", client_id),
            ("response_type", "code"),
            ("redirect_uri", redirect),
            ("scope", self.scopes),
            ("code_challenge", &challenge(&verifier)),
            ("code_challenge_method", "S256"),
            ("state", &state),
            ("prompt", "select_account"),
        ]
        .into_iter()
        .map(|(k, v)| (k, v.to_string()))
        .collect::<Vec<_>>();
        if address.contains('@') {
            query.push(("login_hint", address.trim().into()));
        }
        let url = Url::parse_with_params(&format!("{}authorize", self.endpoint), &query).expect("a fixed endpoint");
        SignIn { url: url.into(), client_id: client_id.into(), verifier, state, redirect: redirect.into() }
    }

    /// The page came back to the redirect (`callback`, the whole URL): trades its code for tokens.
    /// Returns the account and the refresh token, which is what Inbox keeps. The account is the
    /// address typed, if one was: the token's (a work account's sign-in name, an Outlook.com
    /// account's first address) may not be the one mail goes out from. It signs in as the
    /// token's address, the mailbox it's for.
    pub async fn finish(&self, s: &SignIn, callback: &str, address: &str, endpoint: &dyn TokenEndpoint) -> Result<(Account, String), Failure> {
        let items: HashMap<String, String> = Url::parse(callback).map(|u| u.query_pairs().into_owned().collect()).unwrap_or_default();
        if let Some(error) = items.get("error_description").or(items.get("error")) {
            return Err(self.failure(error));
        }
        let (Some(code), true) = (items.get("code"), items.get("state") == Some(&s.state)) else {
            return Err(self.failure("The sign-in page came back without a code."));
        };
        let t = self
            .token(endpoint, &[
                ("client_id", s.client_id.clone()),
                ("grant_type", "authorization_code".into()),
                ("code", code.clone()),
                ("redirect_uri", s.redirect.clone()),
                ("code_verifier", s.verifier.clone()),
                ("scope", self.scopes.into()),
            ])
            .await?;
        let (Some(refresh), Some(email)) = (t.refresh_token, t.id_token.as_deref().and_then(address_in)) else {
            return Err(self.failure(format!("{} didn't say which address signed in.", self.name)));
        };
        let typed = address.trim();
        let mut account = self.account(if typed.contains('@') { typed } else { &email });
        account.username = email;
        CACHE.keep(account.id(), &t.access_token, t.expires_in, Some(&refresh));
        Ok((account, refresh))
    }

    /// The whole sign-in, for adding an account or signing in to one again: the provider's page in
    /// the system's browser, back to a listener on localhost, then the tokens. Gives up after 10
    /// minutes without an answer.
    pub async fn sign_in(&self, address: &str, endpoint: &dyn TokenEndpoint) -> Result<(Account, String), Failure> {
        let Some(client_id) = self.client_id() else {
            return Err(self.failure(format!("This copy of Inbox has no {} sign-in.", self.name)));
        };
        // shortcut: IPv4 only; browsers fall back to it when localhost's ::1 refuses, bind ::1 too if one doesn't.
        let listener = TcpListener::bind("127.0.0.1:0").await.map_err(|e| self.failure(e.to_string()))?;
        let port = listener.local_addr().map_err(|e| self.failure(e.to_string()))?.port();
        let s = self.start(&client_id, address, &format!("http://localhost:{port}"));
        open_browser(&s.url).map_err(|e| self.failure(format!("The browser didn't open ({e}).")))?;
        let callback = match tokio::time::timeout(Duration::from_secs(600), callback(&listener)).await {
            Ok(Ok(url)) => url,
            Ok(Err(e)) => return Err(self.failure(e.to_string())),
            Err(_) => return Err(self.failure("The sign-in page didn't come back.")),
        };
        drop(listener);
        self.finish(&s, &callback, address, endpoint).await
    }

    /// Signing in to an account again: its new refresh token, if the same address signed in as when
    /// it was added (its username; the typed address is the account's either way). Another
    /// address's token would quietly turn this account into that one.
    pub fn refresh_token_for(account: &Account, signed_in: (&Account, &str)) -> Result<String, Failure> {
        if signed_in.0.username.to_lowercase() != account.username.to_lowercase() {
            return Err(Failure::new("That was a different address. Sign in again with this account's address."));
        }
        Ok(signed_in.1.into())
    }

    /// A valid access token for an OAuth account, refreshed when it's within five minutes of
    /// running out. A rotated refresh token replaces the old one in `secrets`.
    pub async fn access_token(account: &Account, refresh_token: &str, endpoint: &dyn TokenEndpoint, secrets: &dyn SecretStore) -> Result<String, Failure> {
        let Some(o) = Self::all().into_iter().find(|o| Some(o.id) == account.oauth.as_deref()) else {
            return Err(Failure::new(format!("Unknown sign-in for {}.", account.email)));
        };
        if let Some(fresh) = CACHE.access(account.id()) {
            return Ok(fresh);
        }
        let Some(client_id) = o.client_id() else {
            return Err(o.failure(format!("This copy of Inbox has no {} sign-in.", o.name)));
        };
        CACHE
            .fresh(account.id(), refresh_token, secrets, move |old| async move {
                o.token(endpoint, &[
                    ("client_id", client_id),
                    ("grant_type", "refresh_token".into()),
                    ("scope", o.scopes.into()),
                    ("refresh_token", old),
                ])
                .await
            })
            .await
    }

    /// A removed account's tokens, so nothing renews them or puts one back in the keyring.
    pub fn forget(account: &str) {
        CACHE.forget(account)
    }

    /// An access token the server refused may only be stale (revoked early): the next sign-in
    /// fetches a fresh one. The refresh token stays, and so does a newer access token.
    pub fn drop_access_token(account: &str, token: &str) {
        CACHE.drop_access(account, token)
    }

    /// How a log shows an error in public: a provider's own text can name the signed-in user, so
    /// of that only its code.
    pub fn loggable(error: &(dyn std::error::Error + 'static)) -> String {
        match error.downcast_ref::<Failure>() {
            Some(f) => format!("OAuth.Failure({})", f.code),
            None => format!("{error:?}"),
        }
    }

    fn failure(&self, text: impl fmt::Display) -> Failure {
        Failure::new(format!("{} sign-in: {text}", self.name))
    }

    async fn token(&self, endpoint: &dyn TokenEndpoint, form: &[(&str, String)]) -> Result<Token, Failure> {
        let url = format!("{}token", self.endpoint);
        let (status, body) = endpoint.post(&url, form).await.map_err(|e| self.failure(e))?;
        if status != 200 {
            return Err(self.refusal(&body));
        }
        serde_json::from_slice(&body).map_err(|_| self.failure("the token answer couldn't be read."))
    }

    /// A token endpoint's error answer (RFC 6749 §5.2). Only `invalid_grant` and
    /// `interaction_required` mean signing in again; anything else (Exchange's bad moments) passes.
    fn refusal(&self, body: &[u8]) -> Failure {
        let json: serde_json::Value = serde_json::from_slice(body).unwrap_or_default();
        let error = json["error"].as_str();
        // The first line is the reason; the rest are trace and correlation ids.
        let said = json["error_description"].as_str().and_then(|d| d.split(['\r', '\n']).next());
        let mut f = self.failure(said.unwrap_or("the token request failed."));
        f.sign_in_again = matches!(error, Some("invalid_grant" | "interaction_required"));
        f.code = [error.map(String::from), said.and_then(aadsts)].into_iter().flatten().collect::<Vec<_>>().join(" ");
        f
    }
}

/// "AADSTS" and its number, the first in `text` that has one.
fn aadsts(text: &str) -> Option<String> {
    text.match_indices("AADSTS").find_map(|(i, _)| {
        let digits: String = text[i + 6..].chars().take_while(char::is_ascii_digit).collect();
        (!digits.is_empty()).then(|| format!("AADSTS{digits}"))
    })
}

/// The address in an ID token: "email", else the sign-in name (work accounts). Not verified: it
/// came straight from the provider over TLS, in answer to our own request.
fn address_in(id_token: &str) -> Option<String> {
    let parts: Vec<&str> = id_token.split('.').collect();
    if parts.len() != 3 {
        return None;
    }
    let claims: serde_json::Value = serde_json::from_slice(&URL_SAFE_NO_PAD.decode(parts[1].trim_end_matches('=')).ok()?).ok()?;
    let email = claims.get("email").or(claims.get("preferred_username"))?.as_str()?;
    email.contains('@').then(|| email.to_lowercase())
}

fn random() -> String {
    URL_SAFE_NO_PAD.encode(rand::random::<[u8; 32]>())
}

fn challenge(verifier: &str) -> String {
    URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
}

fn open_browser(url: &str) -> std::io::Result<()> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // Quoted for cmd, whose `&` would otherwise end the command halfway through the address.
        std::process::Command::new("cmd").raw_arg(format!("/c start \"\" \"{url}\"")).spawn()?;
    }
    #[cfg(target_os = "macos")]
    std::process::Command::new("open").arg(url).spawn()?;
    #[cfg(all(unix, not(target_os = "macos")))]
    std::process::Command::new("xdg-open").arg(url).spawn()?;
    Ok(())
}

const PAGE: &str = "<!doctype html><meta charset=utf-8><title>Inbox</title>\
    <body style=\"font:16px system-ui;margin:4em;text-align:center\"><p>You can close this tab and go back to Inbox.</p>";

/// Waits for the sign-in page to come back: the first request with a `state` or an `error` gets
/// the closing page and is the callback URL; anything else (a favicon) gets a 404.
async fn callback(listener: &TcpListener) -> std::io::Result<String> {
    loop {
        let (mut stream, _) = listener.accept().await?;
        let mut request = Vec::new();
        let mut buf = [0u8; 2048];
        // Only the request line matters; a connection that says nothing isn't waited on for long.
        while !request.windows(2).any(|w| w == b"\r\n") && request.len() < 16384 {
            match tokio::time::timeout(Duration::from_secs(5), stream.read(&mut buf)).await {
                Ok(Ok(n)) if n > 0 => request.extend_from_slice(&buf[..n]),
                _ => break,
            }
        }
        let line = String::from_utf8_lossy(&request);
        let url = format!("http://localhost{}", line.split(' ').nth(1).unwrap_or("/"));
        let answered = Url::parse(&url).is_ok_and(|u| u.query_pairs().any(|(k, _)| k == "state" || k == "error"));
        let (status, body) = if answered { ("200 OK", PAGE) } else { ("404 Not Found", "") };
        let head = format!("HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
        let _ = stream.write_all(format!("{head}{body}").as_bytes()).await;
        let _ = stream.shutdown().await;
        if answered {
            return Ok(url);
        }
    }
}

/// A domain's mail servers (MX records), asked of the system's own resolver. An unknown domain or
/// no answer is no hosts.
pub async fn mx_hosts(domain: &str) -> Vec<String> {
    let Ok(builder) = hickory_resolver::Resolver::builder_tokio() else { return vec![] };
    match tokio::time::timeout(Duration::from_secs(3), builder.build().mx_lookup(domain)).await {
        Ok(Ok(found)) => found.iter().map(|mx| mx.exchange().to_ascii().trim_end_matches('.').to_lowercase()).collect(),
        _ => vec![],
    }
}

static CACHE: LazyLock<Cache> = LazyLock::new(Cache::default);

struct Held {
    access: String,
    until: Instant,
    refresh: Option<String>,
}

/// Access tokens in memory, and one refresh at a time per account.
#[derive(Default)]
pub struct Cache {
    tokens: Mutex<HashMap<String, Held>>,
    /// Counts an account's removals: a refresh under way then keeps nothing.
    generation: Mutex<HashMap<String, u64>>,
    /// Held while an account's refresh is under way: everyone asking meanwhile (watcher, refresh,
    /// sync) waits and then takes its token. One /token call, and a rotated refresh token can't
    /// race another.
    refreshing: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
}

impl Cache {
    pub fn access(&self, account: &str) -> Option<String> {
        self.tokens.lock().unwrap().get(account).filter(|h| h.until > Instant::now()).map(|h| h.access.clone())
    }

    pub fn refresh(&self, account: &str) -> Option<String> {
        self.tokens.lock().unwrap().get(account).and_then(|h| h.refresh.clone())
    }

    pub fn forget(&self, account: &str) {
        self.tokens.lock().unwrap().remove(account);
        *self.generation.lock().unwrap().entry(account.into()).or_default() += 1;
    }

    pub fn drop_access(&self, account: &str, token: &str) {
        if let Some(h) = self.tokens.lock().unwrap().get_mut(account).filter(|h| h.access == token) {
            h.until = Instant::now();
        }
    }

    pub fn keep(&self, account: &str, access: &str, expires_in: u64, refresh: Option<&str>) {
        let mut tokens = self.tokens.lock().unwrap();
        let refresh = refresh.map(String::from).or_else(|| tokens.get(account).and_then(|h| h.refresh.clone()));
        let until = Instant::now() + Duration::from_secs(expires_in.saturating_sub(300));
        tokens.insert(account.into(), Held { access: access.into(), until, refresh });
    }

    /// A new access token from `fetch` (given the refresh token to use). The rotated refresh token
    /// goes to `secrets`, unless the account was removed meanwhile: that would bring its item back.
    /// shortcut: a failed refresh isn't shared; each waiter then tries once itself, share the result if a dead token's retries show up at /token.
    pub async fn fresh<F, Fut>(&self, account: &str, refresh_token: &str, secrets: &dyn SecretStore, fetch: F) -> Result<String, Failure>
    where
        F: FnOnce(String) -> Fut,
        Fut: Future<Output = Result<Token, Failure>>,
    {
        if let Some(fresh) = self.access(account) {
            return Ok(fresh);
        }
        let lock = self.refreshing.lock().unwrap().entry(account.into()).or_default().clone();
        let _under_way = lock.lock().await;
        if let Some(fresh) = self.access(account) {
            return Ok(fresh);
        }
        let generation = || self.generation.lock().unwrap().get(account).copied().unwrap_or(0);
        let started = generation();
        let old = self.refresh(account).unwrap_or_else(|| refresh_token.into());
        let t = fetch(old.clone()).await?;
        if generation() != started {
            return Ok(t.access_token);
        }
        if let Some(new) = t.refresh_token.as_deref().filter(|new| *new != old) {
            // The old one goes on working for a while: a failed save costs nothing yet.
            let _ = secrets.save(account, new);
        }
        self.keep(account, &t.access_token, t.expires_in, t.refresh_token.as_deref());
        Ok(t.access_token)
    }
}

/// Whether a failed sign-in is passing, worth one more try at once, or refused for good, so
/// nothing should try again until the account signs in again (OAuth) or gets a new app password.
/// An OAuth refusal counts only once a freshly fetched token is refused as well: an access token
/// can be withdrawn early while the refresh token still works.
#[derive(Debug, Default)]
pub struct SignInRefusals {
    /// OAuth accounts whose access token was refused and dropped: that token. Another connection
    /// refused with it too (watcher and refresh after a wake) isn't the fresh token being refused.
    dropped: HashMap<String, String>,
    /// Accounts whose sign-in is refused for good: an OAuth one shows Sign in again.
    pub refused: HashSet<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Verdict {
    /// A bad moment (a dropped connection, Exchange's "authenticated but not connected").
    Passing,
    /// Drop the access token and sign in again at once.
    Retry,
    ForGood,
}

impl SignInRefusals {
    /// `token`: what the refused sign-in used.
    pub fn judge(&mut self, account: &Account, error: &(dyn std::error::Error + 'static), token: &str) -> Verdict {
        if !ImapError::refuses_sign_in(error) {
            return Verdict::Passing;
        }
        let id = account.id();
        if account.oauth.is_some() && !error.is::<Failure>() && self.dropped.get(id).is_none_or(|t| t == token) {
            self.dropped.insert(id.into(), token.into());
            return Verdict::Retry;
        }
        self.refused.insert(id.into());
        Verdict::ForGood
    }

    /// The account signed in: refusals start over.
    pub fn signed_in(&mut self, id: &str) {
        self.dropped.remove(id);
        self.refused.remove(id);
    }

    /// What the account says once its sign-in is refused for good; for OAuth with what the server
    /// said, which may be another reason (IMAP turned off for the mailbox looks the same to Inbox).
    /// shortcut: SMTP's refusal shows as its Display; Swift shows "code text", match it when smtp.rs lands.
    pub fn text(account: &Account, error: &dyn std::error::Error) -> String {
        if account.oauth.is_none() {
            return error.to_string();
        }
        format!("This sign-in has run out or was withdrawn. Sign in again to go on.\n{error}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::secrets::MemoryStore;
    use std::sync::atomic::{AtomicUsize, Ordering};

    /// Answers every POST with one status and body, and keeps the forms.
    struct Scripted(u16, &'static str, Mutex<Vec<Vec<(String, String)>>>);

    impl TokenEndpoint for Scripted {
        fn post<'a>(&'a self, _: &'a str, form: &'a [(&'a str, String)]) -> PostFuture<'a> {
            self.2.lock().unwrap().push(form.iter().map(|(k, v)| (k.to_string(), v.clone())).collect());
            Box::pin(async move { Ok((self.0, self.1.as_bytes().to_vec())) })
        }
    }

    fn id_token(claims: &str) -> String {
        format!("x.{}.sig", URL_SAFE_NO_PAD.encode(claims))
    }

    fn query(url: &str) -> HashMap<String, String> {
        Url::parse(url).unwrap().query_pairs().into_owned().collect()
    }

    fn outlook() -> Account {
        OAuth::microsoft().account("me@outlook.com")
    }

    fn token(access: &str, refresh: Option<&str>) -> Token {
        Token { access_token: access.into(), expires_in: 3600, refresh_token: refresh.map(Into::into), id_token: None }
    }

    #[test]
    fn address_from_the_id_token() {
        assert_eq!(address_in(&id_token(r#"{"email":"Me@Outlook.com","preferred_username":"+4915112345678"}"#)).as_deref(), Some("me@outlook.com"));
        assert_eq!(address_in(&id_token(r#"{"preferred_username":"anna@contoso.com"}"#)).as_deref(), Some("anna@contoso.com"));
        assert_eq!(address_in(&id_token(r#"{"preferred_username":"+4915112345678"}"#)), None);
        assert_eq!(address_in("not a token"), None);
    }

    #[test]
    fn sign_in_page_asks_for_mail_with_pkce() {
        let s = OAuth::microsoft().start("abc", "anna@contoso.com", "http://localhost:1234");
        let items = query(&s.url);
        assert!(s.url.starts_with("https://login.microsoftonline.com/common/oauth2/v2.0/authorize?"));
        assert_eq!(items["client_id"], "abc");
        assert_eq!(items["code_challenge_method"], "S256");
        assert_eq!(items["code_challenge"], URL_SAFE_NO_PAD.encode(Sha256::digest(s.verifier.as_bytes())));
        assert!(items["scope"].contains("IMAP.AccessAsUser.All"));
        assert_eq!(items["redirect_uri"], "http://localhost:1234");
        assert_eq!(items["login_hint"], "anna@contoso.com");
        assert_eq!(items["state"], s.state);
        assert!(!query(&OAuth::microsoft().start("abc", "", "http://localhost:1").url).contains_key("login_hint"));
    }

    #[tokio::test]
    async fn finish_refuses_a_foreign_state_and_a_refused_page() {
        let o = OAuth::microsoft();
        let s = o.start("abc", "", "http://localhost:1");
        let never = Scripted(500, "", Mutex::default());
        assert!(o.finish(&s, "http://localhost:1/?code=x&state=other", "", &never).await.is_err());
        let e = o.finish(&s, "http://localhost:1/?error=access_denied&error_description=The+user+said+no", "", &never).await.unwrap_err();
        assert_eq!(e.text, "Microsoft sign-in: The user said no");
        assert!(never.2.lock().unwrap().is_empty());
    }

    /// The code goes in with the verifier and the same redirect; the account is the typed address,
    /// signing in as the token's.
    #[tokio::test]
    async fn finish_trades_the_code_for_the_typed_account() {
        let o = OAuth::microsoft();
        let s = o.start("abc", "anna@contoso.com", "http://localhost:9");
        let body = format!(
            r#"{{"access_token":"a","expires_in":3600,"refresh_token":"r","id_token":"{}"}}"#,
            id_token(r#"{"preferred_username":"Anna.B@contoso.onmicrosoft.com"}"#)
        );
        let endpoint = Scripted(200, Box::leak(body.into_boxed_str()), Mutex::default());
        let callback = format!("http://localhost:9/?code=c0de&state={}", s.state);
        let (account, refresh) = o.finish(&s, &callback, " Anna@Contoso.com ", &endpoint).await.unwrap();
        assert_eq!((account.email.as_str(), account.username.as_str(), refresh.as_str()), ("anna@contoso.com", "anna.b@contoso.onmicrosoft.com", "r"));
        let form: HashMap<_, _> = endpoint.2.lock().unwrap()[0].iter().cloned().collect();
        assert_eq!((form["grant_type"].as_str(), form["code"].as_str(), form["redirect_uri"].as_str()), ("authorization_code", "c0de", "http://localhost:9"));
        assert_eq!(form["code_verifier"], s.verifier);
        assert_eq!(CACHE.access("anna@contoso.com").as_deref(), Some("a"));
        OAuth::forget("anna@contoso.com");

        // No refresh token or address: nothing to keep.
        let bare = Scripted(200, r#"{"access_token":"a","expires_in":3600}"#, Mutex::default());
        let callback = format!("http://localhost:9/?code=c0de&state={}", s.state);
        assert_eq!(o.finish(&s, &callback, "", &bare).await.unwrap_err().text, "Microsoft sign-in: Microsoft didn't say which address signed in.");
    }

    #[tokio::test]
    async fn the_page_comes_back_to_localhost_once() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let browser = tokio::spawn(async move {
            let mut said = Vec::new();
            for path in ["/favicon.ico", "/?code=c&state=s"] {
                let mut c = tokio::net::TcpStream::connect(("127.0.0.1", port)).await.unwrap();
                c.write_all(format!("GET {path} HTTP/1.1\r\nHost: localhost\r\n\r\n").as_bytes()).await.unwrap();
                let mut answer = String::new();
                c.read_to_string(&mut answer).await.unwrap();
                said.push(answer);
            }
            said
        });
        assert_eq!(callback(&listener).await.unwrap(), "http://localhost/?code=c&state=s");
        let said = browser.await.unwrap();
        assert!(said[0].starts_with("HTTP/1.1 404"));
        assert!(said[1].starts_with("HTTP/1.1 200") && said[1].contains("close this tab"));
    }

    #[test]
    fn accounts_signed_in_with_microsoft() {
        let ms = OAuth::microsoft().account("anna@contoso.com");
        assert!(ms.oauth.as_deref() == Some("microsoft") && ms.smtp_host == "smtp.office365.com" && ms.server_keeps_sent_copy());
        assert_eq!(serde_json::from_str::<Account>(&serde_json::to_string(&ms).unwrap()).unwrap(), ms);
        let old = r#"{"email":"a@b.de","providerID":"custom","imapHost":"i","imapPort":993,"smtpHost":"s","smtpPort":465}"#;
        assert_eq!(serde_json::from_str::<Account>(old).unwrap().oauth, None);
    }

    #[test]
    fn removed_accounts_tokens_are_forgotten() {
        CACHE.keep("gone@outlook.com", "a", 3600, Some("r"));
        OAuth::forget("gone@outlook.com");
        assert_eq!(CACHE.access("gone@outlook.com"), None);
        assert_eq!(CACHE.refresh("gone@outlook.com"), None);
    }

    #[test]
    fn mail_servers_give_away_microsoft_365() {
        let hosts = |h: &[&str]| h.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        let o = OAuth::microsoft();
        assert!(o.serves(&hosts(&["contoso-com.mail.protection.outlook.com"])));
        assert!(o.serves(&hosts(&["contoso-com.l-v1.mx.microsoft"])));
        assert!(!o.serves(&hosts(&["mx.contoso.com", "aspmx.l.google.com"])));
        assert!(!o.serves(&hosts(&["evil-mx.microsoft.example.com", "notmail.protection.outlook.com.evil"])));
    }

    /// No environment override here: the built-in registration.
    #[test]
    fn microsoft_is_offered_with_the_built_in_registration() {
        if std::env::var("INBOX_MICROSOFT_CLIENT_ID").is_ok() {
            return;
        }
        assert_eq!(OAuth::microsoft().client_id().as_deref(), Some("f1027c76-203c-4f6a-b684-d1e350ce1b5e"));
        assert_eq!(OAuth::for_provider("outlook").map(|o| o.id), Some("microsoft"));
        assert!(OAuth::for_provider("gmail").is_none());
        assert_eq!(OAuth::for_mx(&["contoso-com.mail.protection.outlook.com".into()]).map(|o| o.id), Some("microsoft"));
        assert!(OAuth::for_mx(&["aspmx.l.google.com".into()]).is_none());
    }

    /// INBOX_NETWORK_TESTS: cargo test -p inbox-mail -- --ignored microsofts_own_domain
    #[tokio::test]
    #[ignore = "asks the network"]
    async fn microsofts_own_domain_is_microsoft_365() {
        let hosts = mx_hosts("microsoft.com").await;
        assert!(OAuth::microsoft().serves(&hosts), "{hosts:?}");
        assert!(mx_hosts("no-such-domain-a1b2c3d4.invalid").await.is_empty());
    }

    /// An OAuth refusal gets one more try with a fresh token; a refused fresh token or a dead
    /// refresh token is for good; Exchange's passing "not connected" never is. Signing in clears it.
    #[test]
    fn sign_in_refusals_retry_once_then_sign_in_again() {
        let outlook = Account { oauth: Some("microsoft".into()), ..Account::new("me@outlook.com", &Provider::outlook(), "") };
        let icloud = Account::new("me@icloud.com", &Provider::icloud(), "");
        let mut r = SignInRefusals::default();
        let refused = ImapError::Refused("NO AUTHENTICATE failed.".into());
        assert_eq!(r.judge(&outlook, &ImapError::Rejected("NO User is authenticated but not connected.".into()), "a"), Verdict::Passing);
        assert_eq!(r.judge(&outlook, &ImapError::TimedOut, "a"), Verdict::Passing);
        assert!(r.refused.is_empty());
        assert_eq!(r.judge(&outlook, &refused, "a"), Verdict::Retry);
        // Watcher and refresh both tried the stale token after a wake: the second isn't the fresh one refused.
        assert_eq!(r.judge(&outlook, &refused, "a"), Verdict::Retry);
        assert!(r.refused.is_empty());
        assert_eq!(r.judge(&outlook, &refused, "b"), Verdict::ForGood);
        assert_eq!(r.refused, HashSet::from([outlook.id().to_string()]));
        r.signed_in(outlook.id());
        assert!(r.refused.is_empty());
        assert_eq!(r.judge(&outlook, &refused, "b"), Verdict::Retry);

        let dead = Failure { sign_in_again: true, ..Failure::new("Microsoft sign-in: expired") };
        let mut fresh = SignInRefusals::default();
        assert_eq!(fresh.judge(&outlook, &dead, ""), Verdict::ForGood);
        assert_eq!(fresh.judge(&outlook, &Failure::new("offline"), ""), Verdict::Passing);
        assert_eq!(fresh.judge(&outlook, &std::io::Error::from(std::io::ErrorKind::NotConnected), ""), Verdict::Passing);
        // An app password gets no second try: that only gets the account locked.
        assert_eq!(fresh.judge(&icloud, &refused, "pw"), Verdict::ForGood);
        assert_eq!(SignInRefusals::text(&icloud, &refused), refused.to_string());
        // What the server said stays in view: it may be another reason than a sign-in run out.
        assert_eq!(SignInRefusals::text(&outlook, &dead), "This sign-in has run out or was withdrawn. Sign in again to go on.\nMicrosoft sign-in: expired");
    }

    /// Signing in again takes the new token only from the same address as when it was added: the
    /// one signed in (username), as the typed one (email) is the account's whoever signs in.
    #[test]
    fn signing_in_again_must_be_the_same_address() {
        let account = outlook();
        assert_eq!(OAuth::refresh_token_for(&account, (&OAuth::microsoft().account("Me@Outlook.com"), "new")).unwrap(), "new");
        assert!(OAuth::refresh_token_for(&account, (&OAuth::microsoft().account("other@outlook.com"), "new")).is_err());
        let work = Account { username: "anna.b@contoso.onmicrosoft.com".into(), ..OAuth::microsoft().account("anna@contoso.com") };
        let mut same = OAuth::microsoft().account("anna@contoso.com");
        same.username = "Anna.B@contoso.onmicrosoft.com".into();
        assert_eq!(OAuth::refresh_token_for(&work, (&same, "new")).unwrap(), "new");
        let other = Account { username: "bob@contoso.onmicrosoft.com".into(), ..same };
        assert!(OAuth::refresh_token_for(&work, (&other, "new")).is_err());
    }

    /// Everyone asking while a refresh is under way shares it: one /token call.
    #[tokio::test]
    async fn one_refresh_at_a_time() {
        let cache = Cache::default();
        let secrets = MemoryStore::default();
        let calls = &AtomicUsize::new(0);
        let fetch = move |old: String| async move {
            assert_eq!(old, "r");
            calls.fetch_add(1, Ordering::SeqCst);
            tokio::time::sleep(Duration::from_millis(100)).await;
            Ok(token("a1", None))
        };
        let (one, two) = tokio::join!(cache.fresh("me@outlook.com", "r", &secrets, fetch), cache.fresh("me@outlook.com", "r", &secrets, fetch));
        assert_eq!((one.unwrap(), two.unwrap()), ("a1".into(), "a1".into()));
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        assert_eq!(cache.access("me@outlook.com").as_deref(), Some("a1"));
        assert_eq!(secrets.secret("me@outlook.com"), None);
    }

    /// A rotated refresh token replaces the old one in the keyring, and is the one used next.
    #[tokio::test]
    async fn a_rotated_refresh_token_is_saved_over_the_old() {
        let cache = Cache::default();
        let secrets = MemoryStore::default();
        secrets.save("me@outlook.com", "r1").unwrap();
        cache.fresh("me@outlook.com", "r1", &secrets, |_| async { Ok(token("a1", Some("r2"))) }).await.unwrap();
        assert_eq!(secrets.secret("me@outlook.com").as_deref(), Some("r2"));
        cache.drop_access("me@outlook.com", "a1");
        let used = cache.fresh("me@outlook.com", "r1", &secrets, |old| async move { Ok(token(&format!("for {old}"), None)) }).await.unwrap();
        assert_eq!(used, "for r2");
    }

    /// An account removed while its token was being refreshed: nothing of it is kept, and it can come back.
    #[tokio::test]
    async fn a_refresh_finishing_after_removal_keeps_nothing() {
        let cache = Cache::default();
        let secrets = MemoryStore::default();
        let slow = |_| async {
            tokio::time::sleep(Duration::from_millis(100)).await;
            Ok(token("a1", Some("r-new")))
        };
        let remove = async {
            tokio::time::sleep(Duration::from_millis(20)).await;
            cache.forget("gone@outlook.com");
        };
        let (got, ()) = tokio::join!(cache.fresh("gone@outlook.com", "r", &secrets, slow), remove);
        assert_eq!(got.unwrap(), "a1");
        assert_eq!(cache.access("gone@outlook.com"), None);
        assert_eq!(cache.refresh("gone@outlook.com"), None);
        assert_eq!(secrets.secret("gone@outlook.com"), None);
        // Added again.
        assert_eq!(cache.fresh("gone@outlook.com", "r2", &secrets, |_| async { Ok(token("a1", None)) }).await.unwrap(), "a1");
        assert_eq!(cache.access("gone@outlook.com").as_deref(), Some("a1"));
    }

    #[test]
    fn only_a_dead_refresh_token_means_sign_in_again() {
        let refusal = |json: &str| OAuth::microsoft().refusal(json.as_bytes());
        let dead = refusal(r#"{"error":"invalid_grant","error_description":"AADSTS700082: The refresh token has expired.\r\nTrace ID: x"}"#);
        assert!(dead.sign_in_again && ImapError::refuses_sign_in(&dead));
        assert_eq!(dead.to_string(), "Microsoft sign-in: AADSTS700082: The refresh token has expired.");
        assert!(refusal(r#"{"error":"interaction_required"}"#).sign_in_again);
        let passing = refusal(r#"{"error":"temporarily_unavailable"}"#);
        assert!(!passing.sign_in_again && !ImapError::refuses_sign_in(&passing));
        assert!(!refusal("<html>502</html>").sign_in_again);
    }

    /// The token endpoint's refusal comes through `access_token`, not swallowed.
    #[tokio::test]
    async fn a_refused_refresh_comes_back_as_the_refusal() {
        let account = OAuth::microsoft().account("refused@outlook.com");
        let endpoint = Scripted(400, r#"{"error":"invalid_grant","error_description":"AADSTS50173: gone"}"#, Mutex::default());
        let e = OAuth::access_token(&account, "r", &endpoint, &MemoryStore::default()).await.unwrap_err();
        assert!(e.sign_in_again);
        let form: HashMap<_, _> = endpoint.2.lock().unwrap()[0].iter().cloned().collect();
        assert_eq!((form["grant_type"].as_str(), form["refresh_token"].as_str()), ("refresh_token", "r"));
    }

    #[test]
    fn a_refused_access_token_is_dropped_but_the_refresh_token_kept() {
        CACHE.keep("stale@outlook.com", "a", 3600, Some("r"));
        // Only the token refused: a newer one fetched meanwhile stays.
        OAuth::drop_access_token("stale@outlook.com", "older");
        assert_eq!(CACHE.access("stale@outlook.com").as_deref(), Some("a"));
        OAuth::drop_access_token("stale@outlook.com", "a");
        assert_eq!(CACHE.access("stale@outlook.com"), None);
        assert_eq!(CACHE.refresh("stale@outlook.com").as_deref(), Some("r"));
    }

    /// Microsoft's text can name the user: a log shows only its codes in public.
    #[test]
    fn logs_show_only_the_code() {
        let f = OAuth::microsoft().refusal(br#"{"error":"invalid_grant","error_description":"AADSTS50173: The grant for anna@contoso.com expired."}"#);
        assert_eq!(OAuth::loggable(&f), "OAuth.Failure(invalid_grant AADSTS50173)");
        assert_eq!(OAuth::loggable(&ImapError::TimedOut), "TimedOut");
    }
}
