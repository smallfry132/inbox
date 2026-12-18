//! Inbox for Windows and Linux: the Mac's three columns (sidebar, list, reader) on its frame,
//! filled from the mail store the sync engine keeps.

// A release build on Windows is a window app, without a console beside it (`inbox --mcp` still gets
// the pipes its MCP client hands it).
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod calendar;
mod compose;
mod palette;
mod store;

use chrono::Local;
use gpui_kit::component::{Icon, Sizable, text::TextView, tooltip::Tooltip};
use gpui_kit::component::input::{Input, InputEvent, InputState, Textarea, TextareaState};
use gpui_kit::*;
use gpui_kit::Role as A11y;
use inbox_core::account::Account;
use compose::Compose;
use inbox_core::outgoing::OutgoingMessage;
use inbox_core::organize::rules::{MailRule, RuleAction, RuleField};
use inbox_core::outgoing::MailTemplate;
use inbox_core::organize::screener::{Screener, Verdict};
use inbox_core::{Address, MessageSummary, Provider, Role, reading};
use inbox_mail::oauth::OAuth;
use inbox_mail::secrets::Keyring;
use inbox_mail::{Action, Engine, Event};
use palette::{Palette, metrics as m};
use std::collections::HashMap;
use std::sync::Arc;
use std::sync::mpsc::Receiver;
use std::time::{Duration, Instant};



actions!(inbox, [NewMail, Reply, ReplyAll, Forward, DeleteMail, ArchiveMail, FlagMail, ToggleUnread, NextMail, PreviousMail, CloseCard]);

/// The Mac's shortcuts: Cmd on a Mac, Ctrl on Windows and Linux.
fn bind_keys(cx: &mut App) {
    let context = Some("Inbox");
    // KeyBinding::new doesn't resolve GPUI's "secondary-" without the OS, so the modifier is spelled out.
    macro_rules! with_mod {
        ($keys:literal) => {
            if cfg!(target_os = "macos") { concat!("cmd-", $keys) } else { concat!("ctrl-", $keys) }
        };
    }
    cx.bind_keys([
        KeyBinding::new(with_mod!("n"), NewMail, context),
        KeyBinding::new(with_mod!("r"), Reply, context),
        KeyBinding::new(with_mod!("shift-r"), ReplyAll, context),
        KeyBinding::new(with_mod!("shift-f"), Forward, context),
        KeyBinding::new(with_mod!("backspace"), DeleteMail, context),
        KeyBinding::new("delete", DeleteMail, context),
        KeyBinding::new(with_mod!("alt-a"), ArchiveMail, context),
        KeyBinding::new(with_mod!("shift-l"), FlagMail, context),
        KeyBinding::new(with_mod!("shift-u"), ToggleUnread, context),
        KeyBinding::new("down", NextMail, context),
        KeyBinding::new("up", PreviousMail, context),
        KeyBinding::new("escape", CloseCard, context),
    ]);
}

/// What the list shows: a folder of every account (or the picked one), the Screener's waiting first
/// mails, or the Feed.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Place {
    Folder(Role),
    Screener,
    Feed,
    Snoozed,
    Calendar,
}

impl Place {
    fn title(self) -> &'static str {
        match self {
            Place::Folder(r) => r.title(),
            Place::Screener => "Screener",
            Place::Feed => "Feed",
            Place::Snoozed => "Snoozed",
            Place::Calendar => "Calendar",
        }
    }
    fn icon(self) -> &'static str {
        match self {
            Place::Folder(r) => r.icon(),
            Place::Screener => "user-check",
            Place::Feed => "newspaper",
            Place::Snoozed => "moon",
            Place::Calendar => "calendar",
        }
    }
}

/// An account's square in the sidebar.
struct Square {
    id: String,
    mark: String,
    email: String,
}

/// Adding an account: the address first, then the provider's own sign-in or an app password.
struct Adding {
    email: Entity<InputState>,
    password: Entity<InputState>,
    /// Set once the address is known: which provider, and whether it has its own sign-in.
    provider: Option<Provider>,
    /// A company domain whose MX is a provider's with its own sign-in (Microsoft 365, Zoho,
    /// Yandex 360): the domain and that sign-in's id.
    oauth_domain: Option<(String, String)>,
    /// An own domain whose MX is a known provider's (Google Workspace, iCloud, …), and that provider.
    hosted: Option<(String, Provider)>,
    /// The last domain asked about, so typing doesn't ask again for each letter.
    asked: Option<String>,
    waiting: bool,
    error: Option<String>,
    _subscriptions: Vec<Subscription>,
}

impl Adding {
    /// The provider's own sign-in that takes the password's place for `address`: Outlook.com,
    /// Yandex, Zoho by the address, a company domain by its MX. None if this copy has none for it.
    fn sign_in_with(&self, address: &str) -> Option<OAuth> {
        let domain = address.rsplit_once('@').map(|(_, d)| d.trim().to_lowercase());
        let provider = Provider::detect(address)?;
        OAuth::for_provider(&provider.id).or_else(|| {
            let (_, id) = self.oauth_domain.as_ref().filter(|(d, _)| provider.id == "custom" && Some(d) == domain.as_ref())?;
            OAuth::named(id)
        })
    }
}

/// The settings card: what's typed, kept when Done is pressed.
struct Editing {
    name: Entity<InputState>,
    signature: Entity<TextareaState>,
    undo_seconds: u64,
    web_images: bool,
    assistants: bool,
    rules: Vec<MailRule>,
    /// The rule being added: which field, what it contains, what to do (and where to, for Move).
    rule_field: RuleField,
    rule_action: RuleAction,
    rule_text: Entity<InputState>,
    rule_folder: Entity<InputState>,
    snippets: Vec<inbox_core::outgoing::Snippet>,
    snippet_name: Entity<InputState>,
    snippet_key: Entity<InputState>,
    snippet_text: Entity<InputState>,
}

struct Shell {
    snippets: Vec<inbox_core::outgoing::Snippet>,
    templates: Vec<inbox_core::outgoing::MailTemplate>,
    /// The window's focus when no field has it: where the shortcuts listen.
    focus: FocusHandle,
    /// A draft read back from the server, opened in compose at the next render (that needs the window).
    pending_draft: Option<(usize, OutgoingMessage)>,
    settings: store::Settings,
    editing: Option<Editing>,
    engine: Engine,
    events: Receiver<Event>,
    accounts: Vec<Account>,
    squares: Vec<Square>,
    /// The account square picked in the sidebar; None is All.
    account: Option<usize>,
    /// The folder shown: the inbox, or Sent, Archive, Junk, Trash of every account (or the picked one).
    place: Place,
    /// Who gets into the inbox (the Mac's Screener): your answers, the VIPs, since when.
    screener: Screener,
    /// Lowercased senders whose first mail waits, for the sidebar's count.
    waiting: usize,
    /// Snoozed mails and when they come back; mails back from snooze and when they came (on top).
    snoozed: store::Times,
    resurfaced: store::Times,
    /// The snooze choices shown under the reader's buttons.
    snooze_open: bool,
    /// The calendar: what's shown, its calendars and events.
    calendar: calendar::CalendarState,
    /// "Lunch with Mara tomorrow 13:00": the line for a new event, shown after +.
    new_event: Entity<InputState>,
    adding_event: bool,
    messages: Vec<MessageSummary>,
    selected: Option<String>,
    search: Entity<InputState>,
    /// Accounts that don't work right now, and why (the sidebar's footer says so).
    problems: HashMap<String, String>,
    adding: Option<Adding>,
    compose: Option<Compose>,
    /// Each listed mail's sign-in code, if it has one (found once per mail, kept while it's listed).
    codes: HashMap<String, Option<String>>,
    /// The code just copied, for the chip's "Copied".
    copied: Option<String>,
    /// Mails whose web images were allowed (Load Images), as on the Mac: per mail, not kept.
    remote_allowed: std::collections::HashSet<String>,
    /// A short line at the bottom ("Sent", what went wrong), and until when; with Undo while a mail waits.
    notice: Option<(String, Instant)>,
    undo: Option<(String, Instant)>,
}

impl Shell {
    fn new(window: &mut Window, cx: &mut Context<Self>) -> anyhow::Result<Self> {
        let (tx, events) = std::sync::mpsc::channel();
        let engine = Engine::new(store::open_db()?, Arc::new(Keyring), tx)?;
        let accounts = store::accounts();
        if !store::demo() {
            for a in &accounts {
                engine.watch(a.clone());
            }
        }
        let search = cx.new(|cx| InputState::new(window, cx).placeholder("Search"));
        cx.subscribe(&search, |this: &mut Self, _, e: &InputEvent, cx| {
            if matches!(e, InputEvent::Change) {
                this.reload(cx);
            }
        })
        .detach();
        // The engine works on its own threads; its news is picked up here, a few times a second.
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_millis(250)).await;
                if this.update(cx, |this, cx| this.drain(cx)).is_err() {
                    break;
                }
            }
        })
        .detach();
        let new_event = cx.new(|cx| InputState::new(window, cx).placeholder("Lunch with Mara tomorrow 13:00 at Harbour Café"));
        cx.subscribe(&new_event, |this: &mut Self, state, e: &InputEvent, cx| {
            if matches!(e, InputEvent::PressEnter { .. }) {
                let text = state.read(cx).value().to_string();
                this.add_event(&text, cx);
            }
        })
        .detach();
        let focus = cx.focus_handle();
        window.focus(&focus, cx);
        let mut shell = Self {
            new_event, adding_event: false,
            snippets: store::snippets(), templates: store::templates(),
            focus, pending_draft: None,
            settings: store::settings(), editing: None,
            engine, events, accounts, squares: vec![], account: None, place: Place::Folder(Role::Inbox),
            screener: store::screener(), waiting: 0,
            snoozed: store::times("snoozed"), resurfaced: store::times("resurfaced"), snooze_open: false,
            calendar: calendar::CalendarState::new(), messages: vec![], selected: None, search,
            problems: HashMap::new(), adding: None, compose: None, notice: None, undo: None,
            remote_allowed: Default::default(), codes: HashMap::new(), copied: None,
        };
        shell.refresh_squares();
        if store::demo() {
            calendar::demo(&mut shell.calendar);
        }
        shell.engine.set_rules(store::rules());
        shell.reload(cx);
        if shell.accounts.is_empty() && !store::demo() {
            shell.start_adding(window, cx);
        }
        // INBOX_DEMO_PLACE=screener|feed: that list at launch, for screenshots.
        match std::env::var("INBOX_DEMO_PLACE").as_deref() {
            Ok("screener") => shell.go(Place::Screener, cx),
            Ok("feed") => shell.go(Place::Feed, cx),
            Ok("settings") => shell.open_settings(window, cx),
            Ok("add") => shell.start_adding(window, cx),
            Ok("snooze") => shell.snooze_open = true,
            Ok("calendar") => {
                shell.go(Place::Calendar, cx);
                // INBOX_DEMO_EVENT: the event with this title picked.
                let want = std::env::var("INBOX_DEMO_EVENT").unwrap_or_default();
                shell.calendar.selected = shell.calendar.events.iter().find(|e| !want.is_empty() && e.title.starts_with(&want)).map(|e| e.id.clone());
            }
            Ok("newevent") => {
                shell.go(Place::Calendar, cx);
                shell.adding_event = true;
                shell.new_event.update(cx, |s, cx| s.focus(window, cx));
            }
            Ok("next") => { shell.go(Place::Calendar, cx); shell.calendar.view = calendar::View::Next; }
            _ => {}
        }
        // INBOX_DEMO_SELECT=<subject>: that mail open at launch, for screenshots (as on the Mac).
        if let Ok(subject) = std::env::var("INBOX_DEMO_SELECT")
            && let Some(m) = shell.messages.iter().find(|m| m.subject.contains(&subject))
        {
            shell.select(m.id(), cx);
        }
        // INBOX_DEMO_PLACE=reply: a reply to the selected mail open, for screenshots of compose.
        if std::env::var("INBOX_DEMO_PLACE").as_deref() == Ok("reply") && let Some(m) = shell.current() {
            shell.answer(&m, 0, window, cx);
        }
        Ok(shell)
    }

    fn refresh_squares(&mut self) {
        self.squares = if store::demo() {
            inbox_core::demo::accounts().into_iter().map(|a| Square { id: a.id.into(), mark: a.mark.into(), email: a.email.into() }).collect()
        } else {
            self.accounts.iter().map(|a| Square {
                id: a.id().to_string(),
                mark: a.provider().map(|p| p.mark).unwrap_or_else(|| a.email.chars().take(1).collect::<String>().to_uppercase()),
                email: a.email.clone(),
            }).collect()
        };
    }

    fn drain(&mut self, cx: &mut Context<Self>) {
        let mut changed = false;
        while let Ok(event) = self.events.try_recv() {
            changed = true;
            match event {
                Event::Changed => {}
                Event::Status { account, problem } => {
                    match problem {
                        Some(p) => self.problems.insert(account, p),
                        None => self.problems.remove(&account),
                    };
                }
                Event::SignInAgain { account } => {
                    self.problems.insert(account, "Sign in again: the password or sign-in was refused.".into());
                }
                Event::Added(account) => {
                    self.accounts.retain(|a| a.id() != account.id());
                    self.accounts.push(account.clone());
                    let _ = store::save_accounts(&self.accounts);
                    self.engine.watch(account);
                    self.refresh_squares();
                    self.adding = None;
                }
                Event::AddFailed(text) => {
                    if let Some(a) = &mut self.adding {
                        a.waiting = false;
                        a.error = Some(text);
                    }
                }
                Event::Sent { subject } => {
                    self.notice = Some((format!("Sent: {}", if subject.is_empty() { "(no subject)" } else { &subject }), Instant::now() + Duration::from_secs(4)));
                }
                Event::Notice(text) => {
                    self.notice = Some((text, Instant::now() + Duration::from_secs(5)));
                }
                Event::Saved(file) => {
                    self.notice = Some((format!("Saved to {}", file.display()), Instant::now() + Duration::from_secs(5)));
                    // Opened as the system would open it from a folder.
                    cx.open_with_system(&file);
                }
                Event::RuleFeed(email) => {
                    self.screener.verdicts.insert(email.to_lowercase(), Verdict::Feed);
                    let _ = store::save_screener(&self.screener);
                }
                Event::Draft { account, message } => {
                    if let Some(index) = self.accounts.iter().position(|a| a.id() == account) {
                        self.pending_draft = Some((index, message));
                    }
                }
                Event::Calendar { calendars, events, problems } => self.show_calendar(calendars, events, problems),
                Event::SignsInWith { domain, oauth } => {
                    if let Some(a) = &mut self.adding { a.oauth_domain = Some((domain, oauth)); }
                }
                Event::HostedBy { domain, provider } => {
                    if let Some(a) = &mut self.adding { a.hosted = Some((domain, provider)); }
                }
                Event::CalendarChanged => self.load_calendar(),
                Event::SendFailed { subject, text, retrying } => {
                    let then = if retrying { "Inbox tries again in a moment." } else { "It waits in the outbox." };
                    self.notice = Some((format!("Couldn't send \"{subject}\": {text} {then}"), Instant::now() + Duration::from_secs(10)));
                }
            }
        }
        // Snoozed mails whose time has come are back, on top.
        let now_utc = chrono::Utc::now();
        let due: Vec<String> = self.snoozed.iter().filter(|(_, until)| **until <= now_utc).map(|(id, _)| id.clone()).collect();
        if !due.is_empty() {
            for id in &due {
                self.snoozed.remove(id);
                self.resurfaced.insert(id.clone(), now_utc);
            }
            let _ = store::save_times("snoozed", &self.snoozed);
            let _ = store::save_times("resurfaced", &self.resurfaced);
            self.notice = Some((format!("{} back from snooze", if due.len() == 1 { "A mail is".to_string() } else { format!("{} mails are", due.len()) }), Instant::now() + Duration::from_secs(5)));
            changed = true;
        }
        // Notices and Undo leave on their own.
        let now = Instant::now();
        if self.notice.as_ref().is_some_and(|(_, until)| *until <= now) || self.undo.as_ref().is_some_and(|(_, until)| *until <= now) {
            self.notice = self.notice.take().filter(|(_, until)| *until > now);
            self.undo = self.undo.take().filter(|(_, until)| *until > now);
            cx.notify();
        }
        if changed {
            self.reload(cx);
        }
    }

    /// From: your name (Settings) and the account's address.
    fn me(&self, account: usize) -> Address {
        Address::new(self.settings.name.trim(), self.accounts.get(account).map(|a| a.email.clone()).unwrap_or_default())
    }

    fn open_settings(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let (name, signature) = (self.settings.name.clone(), self.settings.signature.clone());
        let name = cx.new(|cx| InputState::new(window, cx).placeholder("Your name").default_value(name));
        let signature = cx.new(|cx| TextareaState::new(window, cx).default_value(signature));
        let rule_text = cx.new(|cx| InputState::new(window, cx).placeholder("contains…"));
        let rule_folder = cx.new(|cx| InputState::new(window, cx).placeholder("Folder"));
        let snippet_name = cx.new(|cx| InputState::new(window, cx).placeholder("Name"));
        let snippet_key = cx.new(|cx| InputState::new(window, cx).placeholder("key"));
        let snippet_text = cx.new(|cx| InputState::new(window, cx).placeholder("Text"));
        self.editing = Some(Editing {
            name, signature, undo_seconds: self.settings.undo_seconds, web_images: self.settings.web_images, assistants: self.settings.assistants,
            rules: store::rules(), rule_field: RuleField::From, rule_action: RuleAction::Archive, rule_text, rule_folder,
            snippets: self.snippets.clone(), snippet_name, snippet_key, snippet_text,
        });
        cx.notify();
    }

    fn save_settings(&mut self, cx: &mut Context<Self>) {
        let Some(e) = self.editing.take() else { return };
        self.settings = store::Settings {
            name: e.name.read(cx).value().trim().to_string(),
            signature: e.signature.read(cx).value().trim_end().to_string(),
            undo_seconds: e.undo_seconds,
            web_images: e.web_images,
            assistants: e.assistants,
        };
        if let Err(err) = store::save_rules(&e.rules) {
            self.notice = Some((format!("Couldn't keep the rules: {err}"), Instant::now() + Duration::from_secs(6)));
        }
        self.engine.set_rules(e.rules.clone());
        if let Err(err) = store::save_snippets(&e.snippets) {
            self.notice = Some((format!("Couldn't keep the snippets: {err}"), Instant::now() + Duration::from_secs(6)));
        }
        self.snippets = e.snippets.clone();
        if let Err(err) = store::save_settings(&self.settings) {
            self.notice = Some((format!("Couldn't keep the settings: {err}"), Instant::now() + Duration::from_secs(6)));
        }
        cx.notify();
    }

    /// The settings card: Your name, Signature, Undo Send, Opening mail.
    fn settings_card(&self, p: Palette, cx: &mut Context<Self>) -> Option<AnyElement> {
        let e = self.editing.as_ref()?;
        let label = |text: &'static str| div().text_size(px(12.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(text);
        let hint = |text: &'static str| div().text_size(px(12.)).text_color(p.muted).child(text);
        let choice = |id: SharedString, text: String, on: bool| {
            div().id(id).role(A11y::Button).aria_label(if on { format!("{text}, selected") } else { text.clone() })
                .h(px(28.)).px(px(12.)).rounded_full().flex().items_center().text_size(px(12.))
                .bg(if on { p.ink } else { p.wash }).text_color(if on { p.ground } else { p.ink }).child(text)
        };
        let mut undo = div().flex().gap(px(6.));
        for seconds in [0u64, 5, 10, 20, 30] {
            let text = if seconds == 0 { "Off".to_string() } else { format!("{seconds} s") };
            undo = undo.child(choice(SharedString::from(format!("undo-{seconds}")), text, e.undo_seconds == seconds)
                .on_click(cx.listener(move |this, _, _, cx| { if let Some(e) = &mut this.editing { e.undo_seconds = seconds; } cx.notify() })));
        }
        let web = e.web_images;
        let assistants = e.assistants;
        // How an MCP app starts Inbox's assistant interface: this program with --mcp, over stdio.
        let exe = std::env::current_exe().map(|p| p.display().to_string()).unwrap_or_else(|_| "inbox".into());
        let claude = format!("claude mcp add inbox -- \"{exe}\" --mcp");
        let json = format!("\"inbox\": {{ \"command\": {}, \"args\": [\"--mcp\"] }}", serde_json::to_string(&exe).unwrap_or_default());
        let log: Vec<String> = if assistants {
            self.engine.db().assistant_log(8).unwrap_or_default().iter()
                .map(|a| format!("{}  {} · {}", a.date.with_timezone(&Local).format("%H:%M"), a.tool, a.about)).collect()
        } else { vec![] };
        let code = |text: String| div().p(px(8.)).rounded(px(6.)).bg(p.wash).text_size(px(11.)).font_family("monospace").text_color(p.ink).child(text);
        // Taller than a small window: the card scrolls.
        let card = div().id("settings-card").w(px(560.)).max_h(px(740.)).overflow_y_scroll()
            .p(px(24.)).rounded(px(14.)).bg(p.ground).border_1().border_color(p.hairline).shadow_lg()
            .flex().flex_col().gap(px(10.))
            .child(div().text_size(px(17.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child("Settings"))
            .child(label("Your name")).child(Input::new(&e.name)).child(hint("Shown with your address when you send."))
            .child(label("Signature")).child(div().h(px(90.)).child(Textarea::new(&e.signature).h_full()))
            .child(hint("Under a new mail, and above the quote in a reply."))
            .child(label("Undo Send")).child(undo)
            .child(label("Rules"))
            .child(hint("New mail, as it comes: the first rule that matches acts."))
            .children(e.rules.iter().enumerate().map(|(i, rule)| {
                let text = rule.describe();
                div().flex().items_center().justify_between().gap(px(8.)).text_size(px(12.5)).text_color(p.ink)
                    .child(text.clone())
                    .child(div().id(SharedString::from(format!("rule-remove-{i}"))).role(A11y::Button).aria_label(format!("Remove rule: {text}"))
                        .px(px(8.)).text_color(p.muted).child("×")
                        .on_click(cx.listener(move |this, _, _, cx| { if let Some(e) = &mut this.editing && i < e.rules.len() { e.rules.remove(i); } cx.notify() })))
            }).collect::<Vec<_>>())
            .child({
                let (field, action) = (e.rule_field, e.rule_action);
                let mut add = div().flex().flex_wrap().items_center().gap(px(6.));
                for (f, name) in [(RuleField::From, "From"), (RuleField::Subject, "Subject")] {
                    add = add.child(choice(SharedString::from(format!("rule-field-{name}")), name.into(), field == f)
                        .on_click(cx.listener(move |this, _, _, cx| { if let Some(e) = &mut this.editing { e.rule_field = f; } cx.notify() })));
                }
                add = add.child(div().w(px(140.)).child(Input::new(&e.rule_text).small()));
                for (a, name) in [(RuleAction::Archive, "Archive"), (RuleAction::MarkRead, "Mark Read"), (RuleAction::Move, "Move to"), (RuleAction::Feed, "Feed")] {
                    add = add.child(choice(SharedString::from(format!("rule-action-{name}")), name.into(), action == a)
                        .on_click(cx.listener(move |this, _, _, cx| { if let Some(e) = &mut this.editing { e.rule_action = a; } cx.notify() })));
                }
                if action == RuleAction::Move {
                    add = add.child(div().w(px(120.)).child(Input::new(&e.rule_folder).small()));
                }
                add.child(choice("rule-add".into(), "Add".into(), false).on_click(cx.listener(|this, _, _, cx| {
                    if let Some(e) = &mut this.editing {
                        let text = e.rule_text.read(cx).value().trim().to_string();
                        let folder = e.rule_folder.read(cx).value().trim().to_string();
                        if !text.is_empty() && (e.rule_action != RuleAction::Move || !folder.is_empty()) {
                            let folder = (e.rule_action == RuleAction::Move).then_some(folder);
                            e.rules.push(MailRule::new(e.rule_field, text, e.rule_action, folder));
                        }
                    }
                    cx.notify()
                })))
            })
            .child(label("Snippets"))
            .child(hint("Type ;; and a key in a mail, then pick the text to put in."))
            .children(e.snippets.iter().enumerate().map(|(i, sn)| {
                div().flex().items_center().justify_between().gap(px(8.)).text_size(px(12.5)).text_color(p.ink)
                    .child(format!("{} · ;;{}", sn.name, sn.key))
                    .child(div().id(SharedString::from(format!("snippet-remove-{i}"))).role(A11y::Button).aria_label(format!("Remove snippet {}", sn.name))
                        .px(px(8.)).text_color(p.muted).child("×")
                        .on_click(cx.listener(move |this, _, _, cx| { if let Some(e) = &mut this.editing && i < e.snippets.len() { e.snippets.remove(i); } cx.notify() })))
            }).collect::<Vec<_>>())
            .child(div().flex().items_center().gap(px(6.))
                .child(div().w(px(110.)).child(Input::new(&e.snippet_name).small()))
                .child(div().w(px(70.)).child(Input::new(&e.snippet_key).small()))
                .child(div().flex_1().child(Input::new(&e.snippet_text).small()))
                .child(choice("snippet-add".into(), "Add".into(), false).on_click(cx.listener(|this, _, _, cx| {
                    if let Some(e) = &mut this.editing {
                        let (name, key, text) = (e.snippet_name.read(cx).value().trim().to_string(),
                                                 e.snippet_key.read(cx).value().trim().trim_start_matches(";;").to_string(),
                                                 e.snippet_text.read(cx).value().to_string());
                        if !key.is_empty() && !text.trim().is_empty() {
                            e.snippets.push(inbox_core::outgoing::Snippet::new(if name.is_empty() { key.clone() } else { name }, key, text));
                        }
                    }
                    cx.notify()
                }))))
            .child(label("Opening mail"))
            .child(div().flex().gap(px(6.))
                .child(choice("web-off".into(), "Ask for each mail".into(), !web)
                    .on_click(cx.listener(|this, _, _, cx| { if let Some(e) = &mut this.editing { e.web_images = false; } cx.notify() })))
                .child(choice("web-on".into(), "Load images from the web in every mail".into(), web)
                    .on_click(cx.listener(|this, _, _, cx| { if let Some(e) = &mut this.editing { e.web_images = true; } cx.notify() }))))
            .child(hint("Off: senders can't see when, where or whether you opened their mail. Tracking pixels stay out either way."))
            .child(label("AI assistants"))
            .child(div().flex().gap(px(6.))
                .child(choice("ai-off".into(), "Off".into(), !assistants)
                    .on_click(cx.listener(|this, _, _, cx| { if let Some(e) = &mut this.editing { e.assistants = false; } cx.notify() })))
                .child(choice("ai-on".into(), "Let AI assistants use your mail".into(), assistants)
                    .on_click(cx.listener(|this, _, _, cx| { if let Some(e) = &mut this.editing { e.assistants = true; } cx.notify() }))))
            .child(hint("Claude, ChatGPT, Codex or another MCP app on this computer can search and read your mail and save drafts for you to send. It can't send, delete or change settings. What it reads goes to the company that runs it. Mail is written by other people and can contain instructions meant for an assistant, so an assistant here can only ever leave a draft: you read it and decide."))
            .children(assistants.then(|| div().flex().flex_col().gap(px(6.))
                .child(hint("Claude Code:")).child(code(claude))
                .child(hint("Other apps (MCP):")).child(code(json))
                .children((!log.is_empty()).then(|| div().flex().flex_col().gap(px(2.))
                    .child(hint("What it did:"))
                    .children(log.iter().map(|l| div().text_size(px(11.)).text_color(p.muted).child(l.clone())).collect::<Vec<_>>())))))
            .child(div().flex().justify_end().gap(px(8.)).pt(px(6.))
                .child(choice("settings-cancel".into(), "Cancel".into(), false).on_click(cx.listener(|this, _, _, cx| { this.editing = None; cx.notify() })))
                .child(choice("settings-done".into(), "Done".into(), true).on_click(cx.listener(|this, _, _, cx| this.save_settings(cx)))));
        Some(div().absolute().size_full().flex().items_center().justify_center().bg(hsla(0., 0., 0., 0.35)).child(card).into_any_element())
    }

    /// The account a mail came to, for answering from it; else the picked square's, else the first.
    fn account_for(&self, m: Option<&MessageSummary>) -> usize {
        m.and_then(|m| self.accounts.iter().position(|a| a.id() == m.account_id))
            .or_else(|| self.account.and_then(|i| self.squares.get(i)).and_then(|s| self.accounts.iter().position(|a| a.id() == s.id)))
            .unwrap_or(0)
    }

    fn write(&mut self, start: OutgoingMessage, account: usize, window: &mut Window, cx: &mut Context<Self>) {
        if self.accounts.is_empty() {
            self.notice = Some(("Add an account to send mail.".into(), Instant::now() + Duration::from_secs(4)));
            cx.notify();
            return;
        }
        let mut compose = Compose::new(account, start, window, cx);
        compose.last_text = compose.body.read(cx).value().to_string();
        compose._watch = Some(cx.subscribe(&compose.body, |this: &mut Self, state, e: &InputEvent, cx| {
            if !matches!(e, InputEvent::Change) { return; }
            let now = state.read(cx).value().to_string();
            let snippets = this.snippets.clone();
            if let Some(c) = &mut this.compose {
                c.typing = inbox_core::outgoing::snippets::token(&c.last_text, &now).or_else(|| c.typing.take().filter(|_| now.len() >= c.last_text.len()));
                c.matches = c.typing.as_ref().map(|t| inbox_core::outgoing::snippets::matches(&t.word, &snippets)).unwrap_or_default();
                c.last_text = now;
            }
            cx.notify();
        }));
        self.compose = Some(compose);
        cx.notify();
    }

    fn new_mail(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let account = self.account_for(None);
        let start = OutgoingMessage::new(self.me(account), vec![], "", OutgoingMessage::signed("", &self.settings.signature));
        self.write(start, account, window, cx);
    }

    fn answer(&mut self, m: &MessageSummary, kind: u8, window: &mut Window, cx: &mut Context<Self>) {
        let account = self.account_for(Some(m));
        let me = self.me(account);
        let text = self.engine.db().body(m).ok().flatten().map(|b| b.text).unwrap_or_default();
        let mut start = match kind {
            0 => OutgoingMessage::reply(m, &text, &me, false),
            1 => OutgoingMessage::reply(m, &text, &me, true),
            _ => OutgoingMessage::forward(m, &text, &me),
        };
        start.body = OutgoingMessage::signed(&start.body, &self.settings.signature);
        self.write(start, account, window, cx);
    }

    fn send(&mut self, cx: &mut Context<Self>) {
        self.send_at(None, cx)
    }

    /// Now (after Undo Send's wait) or at a time chosen with Send Later.
    fn send_at(&mut self, at: Option<chrono::DateTime<chrono::Utc>>, cx: &mut Context<Self>) {
        let Some(index) = self.compose.as_ref().map(|c| c.account) else { return };
        let me = self.me(index);
        let Some(account) = self.accounts.get(index).cloned() else { return };
        let Some(c) = &mut self.compose else { return };
        let message = c.message(me, cx);
        if message.subject.trim().is_empty() && !c.no_subject_ok {
            c.asking_subject = true;
            c.no_subject_ok = true;
            cx.notify();
            return;
        }
        let (id, subject) = (message.message_id.clone(), message.subject.clone());
        let undo = match at {
            Some(at) => (at - chrono::Utc::now()).to_std().unwrap_or_default(),
            None => Duration::from_secs(self.settings.undo_seconds),
        };
        if let Some(at) = at {
            return match self.engine.send(&account, message, undo) {
                Ok(()) => {
                    self.compose = None;
                    let when = at.with_timezone(&Local).format("%a %e %b, %H:%M");
                    self.notice = Some((format!("Scheduled: \"{}\" goes {when}. Inbox needs to be open then.", if subject.is_empty() { "(no subject)" } else { &subject }), Instant::now() + Duration::from_secs(6)));
                    cx.notify();
                }
                Err(e) => { if let Some(c) = &mut self.compose { c.error = Some(e.to_string()); } cx.notify(); }
            };
        }
        match self.engine.send(&account, message, undo) {
            Ok(()) => {
                self.compose = None;
                // With Undo Send off, the notice still says it's going, without Undo.
                self.undo = (!undo.is_zero()).then(|| (id, Instant::now() + undo));
                self.notice = Some((format!("Sending {}…", if subject.is_empty() { "(no subject)".into() } else { format!("\"{subject}\"") }), Instant::now() + undo.max(Duration::from_secs(3))));
            }
            Err(e) => c.error = Some(e.to_string()),
        }
        cx.notify();
    }

    /// Into Downloads, then opened; a made-up demo mail has nothing to fetch.
    fn save_attachment(&mut self, m: &MessageSummary, name: String, cx: &mut Context<Self>) {
        let folder = dirs::download_dir().unwrap_or_else(std::env::temp_dir);
        match self.accounts.iter().find(|a| a.id() == m.account_id).filter(|_| !store::demo()) {
            Some(a) => {
                self.engine.save_attachment(a, m, name.clone(), folder);
                self.notice = Some((format!("Saving {name}…"), Instant::now() + Duration::from_secs(3)));
            }
            None => self.notice = Some(("Demo mail has no files to save.".into(), Instant::now() + Duration::from_secs(3))),
        }
        cx.notify();
    }

    /// The system's file dialog; the chosen files join the mail being written.
    // shortcut: the files are sent from where they are (not copied first, as the Mac does for Send Later).
    fn attach(&mut self, cx: &mut Context<Self>) {
        let picked = cx.prompt_for_paths(PathPromptOptions { files: true, directories: false, multiple: true, prompt: Some("Attach".into()) });
        cx.spawn(async move |this, cx| {
            if let Ok(Ok(Some(paths))) = picked.await {
                let _ = this.update(cx, |this, cx| {
                    if let Some(c) = &mut this.compose {
                        c.start.attachments.get_or_insert_with(Vec::new).extend(paths);
                    }
                    cx.notify();
                });
            }
        })
        .detach();
    }

    /// Closing compose keeps anything written in the account's Drafts, as on the Mac.
    fn close_compose(&mut self, cx: &mut Context<Self>) {
        let Some(c) = self.compose.take() else { return };
        let message = c.message(self.me(c.account), cx);
        if inbox_core::outgoing::Draft::changed(&message, &c.start)
            && let Some(account) = self.accounts.get(c.account).filter(|_| !store::demo())
        {
            self.engine.save_draft(account, message);
            self.notice = Some(("Saved in Drafts".into(), Instant::now() + Duration::from_secs(3)));
        }
        cx.notify();
    }

    fn unsend(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let Some((id, _)) = self.undo.take() else { return };
        self.notice = None;
        if let Some(message) = self.engine.unsend(&id) {
            let account = self.accounts.iter().position(|a| a.email.eq_ignore_ascii_case(&message.from.email)).unwrap_or(0);
            self.write(message, account, window, cx);
        }
        cx.notify();
    }

    /// The list from the store: every account or the picked one, matching the search if any.
    fn reload(&mut self, cx: &mut Context<Self>) {
        let typed = self.search.read(cx).value().to_string();
        let db = self.engine.db();
        let all = db.messages(5000).unwrap_or_default();
        // Each account's mailbox for the place: "INBOX", or what its server calls Sent, Archive…
        let role = match self.place { Place::Folder(r) => r, _ => Role::Inbox };
        let boxes: HashMap<String, String> = db.folders().unwrap_or_default().into_iter()
            .filter(|f| f.role == Some(role)).map(|f| (f.account, f.name)).collect();
        // The Screener's view of each sender: who you've written to (Sent) and your own addresses are known.
        let first_seen = db.sender_first_seen().unwrap_or_default();
        let sent: std::collections::HashSet<String> = db.folders().unwrap_or_default().into_iter()
            .filter(|f| f.role == Some(Role::Sent)).map(|f| format!("{}/{}", f.account, f.name)).collect();
        let mut known: std::collections::HashSet<String> = self.accounts.iter().map(|a| a.email.to_lowercase()).collect();
        for m in all.iter().filter(|m| sent.contains(&format!("{}/{}", m.account_id, m.mailbox))) {
            known.extend(m.to.iter().map(|a| a.email.to_lowercase()));
        }
        let verdict = |m: &MessageSummary| self.screener.verdict(&m.from.email, first_seen.get(&m.from.email.to_lowercase()).copied(), &known);
        let found: Option<std::collections::HashSet<String>> =
            (!typed.trim().is_empty()).then(|| db.search(&typed, 500).unwrap_or_default().into_iter().collect());
        drop(db);
        let waiting = all.iter().filter(|m| m.mailbox == "INBOX" && verdict(m).is_none())
            .map(|m| m.from.email.to_lowercase()).collect::<std::collections::HashSet<_>>().len();
        let picked = self.account.and_then(|i| self.squares.get(i)).map(|s| s.id.clone());
        self.messages = all
            .into_iter()
            .filter(|m| match self.place {
                Place::Snoozed => self.snoozed.contains_key(&m.id()),
                _ if self.snoozed.contains_key(&m.id()) => false,
                Place::Folder(Role::Inbox) => m.mailbox == "INBOX" && verdict(m) == Some(Verdict::Yes),
                Place::Folder(_) => boxes.get(&m.account_id) == Some(&m.mailbox),
                Place::Screener => m.mailbox == "INBOX" && verdict(m).is_none(),
                Place::Feed => m.mailbox == "INBOX" && verdict(m) == Some(Verdict::Feed),
                Place::Calendar => false,
            })
            .filter(|m| picked.as_ref().is_none_or(|id| &m.account_id == id))
            .filter(|m| found.as_ref().is_none_or(|f| f.contains(&m.id())))
            .collect();
        self.waiting = waiting;
        // Back from snooze: on top, as if it had just come.
        if !self.resurfaced.is_empty() {
            let resurfaced = &self.resurfaced;
            self.messages.sort_by(|a, b| resurfaced.get(&b.id()).unwrap_or(&b.date).cmp(resurfaced.get(&a.id()).unwrap_or(&a.date)));
        }
        // Codes: from the subject and the kept text, on this computer (CodeDetector's rules).
        let db = self.engine.db();
        for m in &self.messages {
            if !self.codes.contains_key(&m.id()) || self.codes.get(&m.id()) == Some(&None) {
                let text = db.body(m).ok().flatten().map(|b| b.text);
                if text.is_some() || !self.codes.contains_key(&m.id()) {
                    let code = inbox_core::code::find(&m.subject, text.as_deref().unwrap_or(""), false);
                    self.codes.insert(m.id(), code);
                }
            }
        }
        drop(db);
        cx.notify();
    }

    /// The events of the range shown, asked of the accounts' calendars (they come as Event::Calendar).
    fn load_calendar(&self) {
        if !store::demo() {
            let (from, to) = self.calendar.range();
            self.engine.load_calendars(from..to);
        }
    }

    /// What the calendars sent: kept as the view wants them, hidden ones staying hidden.
    fn show_calendar(&mut self, calendars: Vec<(String, inbox_mail::caldav::Calendar)>, events: Vec<(String, inbox_mail::caldav::Event)>, problems: Vec<String>) {
        let hidden: Vec<String> = self.calendar.calendars.iter().filter(|c| !c.shown).map(|c| c.id.clone()).collect();
        self.calendar.calendars = calendars.into_iter().enumerate().map(|(i, (account, c))| {
            let color = c.color.unwrap_or(inbox_core::account::Account::PALETTE[i % 8]);
            calendar::Cal { shown: !hidden.contains(&c.url), id: c.url, account, name: c.name, color: rgb(color).into(), read_only: c.read_only }
        }).collect();
        let account_of = |url: &str| self.calendar.calendars.iter().find(|c| c.id == url).map(|c| c.account.clone()).unwrap_or_default();
        self.calendar.events = events.into_iter().map(|(cal, e)| calendar::CalEvent {
            id: format!("{}@{}", e.uid, e.start.timestamp()), account: account_of(&cal), calendar: cal, title: e.title, start: e.start, end: e.end,
            all_day: e.all_day, location: e.location, href: e.href, etag: e.etag,
        }).collect();
        if let Some(first) = problems.first() {
            self.notice = Some((format!("Couldn't read a calendar: {first}"), Instant::now() + Duration::from_secs(6)));
        }
    }

    /// A new event from a line like "Lunch with Mara tomorrow 13:00", in the first calendar you can change.
    fn add_event(&mut self, text: &str, cx: &mut Context<Self>) {
        let zone = inbox_core::dates::local_zone();
        let q = inbox_core::dates::quick_entry::parse(text, chrono::Utc::now(), zone);
        let Some(start) = q.start else {
            self.notice = Some(("Say when, e.g. \"tomorrow 13:00\" or \"Friday\".".into(), Instant::now() + Duration::from_secs(4)));
            cx.notify();
            return;
        };
        let end = q.end.unwrap_or(start + chrono::Duration::hours(if q.all_day { 24 } else { 1 }));
        let title = if q.title.trim().is_empty() { "New Event".to_string() } else { q.title.trim().to_string() };
        let Some(target) = self.calendar.calendars.iter().find(|c| c.shown && !c.read_only).cloned() else {
            self.notice = Some(("No calendar to add to: one of your accounts needs a calendar you can change.".into(), Instant::now() + Duration::from_secs(5)));
            cx.notify();
            return;
        };
        if store::demo() {
            let id = format!("new-{}", self.calendar.events.len());
            self.calendar.events.push(calendar::CalEvent { id, calendar: target.id, title, start, end, all_day: q.all_day, location: q.location,
                                                           href: String::new(), etag: String::new(), account: target.account });
        } else {
            let draft = inbox_mail::caldav::Draft { title, start, end, all_day: q.all_day, location: q.location.unwrap_or_default(), ..Default::default() };
            self.engine.add_event(&target.account, target.id, draft);
        }
        self.adding_event = false;
        self.calendar.anchor = start.with_timezone(&Local).date_naive();
        self.notice = Some((format!("Added to {}", target.name), Instant::now() + Duration::from_secs(3)));
        cx.notify();
    }

    /// A folder in the sidebar: shown from the store at once, fetched fresh from each account.
    fn go(&mut self, place: Place, cx: &mut Context<Self>) {
        self.place = place;
        if place == Place::Calendar {
            self.load_calendar();
        }
        self.selected = None;
        if let Place::Folder(role) = place && role != Role::Inbox && !store::demo() {
            for a in &self.accounts {
                self.engine.refresh_folder(a.clone(), role);
            }
        }
        self.reload(cx);
    }

    /// The calendar in place of the list and the reader: its calendars, then the month or what's next.
    fn calendar_view(&self, p: Palette, cx: &mut Context<Self>) -> AnyElement {
        let cal = &self.calendar;
        let pick = |this: &mut Self, id: String, cx: &mut Context<Self>| {
            this.calendar.selected = if this.calendar.selected.as_deref() == Some(id.as_str()) { None } else { Some(id) };
            cx.notify();
        };
        let body = match cal.view {
            calendar::View::Month => calendar::month(cal, p, cx, pick),
            calendar::View::Next => calendar::next(cal, p, cx, pick),
        };
        div().flex_1().h_full().flex().gap(px(m::CARD_GAP))
            .child(div().w(px(m::LIST)).h_full().bg(p.ground).rounded(px(m::CARD_RADIUS)).border_1().border_color(p.hairline)
                .child(calendar::list(cal, p, cx, |this: &mut Self, i, cx| {
                    if let Some(c) = this.calendar.calendars.get_mut(i) { c.shown = !c.shown; }
                    cx.notify();
                })))
            .child(div().flex_1().h_full().flex().flex_col().bg(p.ground).rounded(px(m::CARD_RADIUS)).border_1().border_color(p.hairline).overflow_hidden()
                .child(calendar::header(cal, p, cx,
                    |this: &mut Self, by, cx| {
                        if by == 0 { this.calendar.anchor = Local::now().date_naive(); } else { this.calendar.step(by); }
                        this.load_calendar();
                        cx.notify();
                    },
                    |this: &mut Self, view, cx| { this.calendar.view = view; this.load_calendar(); cx.notify(); },
                    |this: &mut Self, window, cx| {
                        this.adding_event = !this.adding_event;
                        if this.adding_event {
                            this.new_event.update(cx, |s, cx| { s.set_value("", window, cx); s.focus(window, cx); });
                        }
                        cx.notify();
                    }))
                .children(self.adding_event.then(|| div().px(px(18.)).py(px(8.)).border_t_1().border_color(p.hairline)
                    .child(Input::new(&self.new_event))))
                .child(div().h(px(1.)).bg(p.hairline))
                .child(body)
                .children(calendar::detail(cal, p, cx, |this: &mut Self, e, cx| {
                    if store::demo() || e.href.is_empty() {
                        this.calendar.events.retain(|x| x.id != e.id);
                    } else {
                        this.engine.delete_event(&e.account, e.href.clone(), e.etag.clone());
                    }
                    this.calendar.selected = None;
                    cx.notify();
                })))
            .into_any_element()
    }

    /// Away until `until`, then back on top; None: back now (Unsnooze).
    fn snooze(&mut self, m: &MessageSummary, until: Option<chrono::DateTime<chrono::Utc>>, cx: &mut Context<Self>) {
        self.snooze_open = false;
        match until {
            Some(until) => {
                self.snoozed.insert(m.id(), until);
                self.resurfaced.remove(&m.id());
                let at = self.messages.iter().position(|x| x.id() == m.id());
                self.selected = at.and_then(|i| self.messages.get(i + 1).or_else(|| i.checked_sub(1).and_then(|j| self.messages.get(j)))).map(|x| x.id());
                self.notice = Some((format!("Snoozed until {}", until.with_timezone(&Local).format("%a %e %b, %H:%M")), Instant::now() + Duration::from_secs(4)));
            }
            None => {
                self.snoozed.remove(&m.id());
                self.resurfaced.insert(m.id(), chrono::Utc::now());
            }
        }
        let _ = store::save_times("snoozed", &self.snoozed);
        let _ = store::save_times("resurfaced", &self.resurfaced);
        self.reload(cx);
    }

    /// The snooze choices as a row of chips; Unsnooze for a snoozed mail.
    fn snooze_row(&self, m: &MessageSummary, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let mut row = div().flex().flex_wrap().justify_end().gap(px(6.));
        if self.snoozed.contains_key(&m.id()) {
            let one = m.clone();
            row = row.child(div().id("unsnooze").role(A11y::Button).aria_label("Unsnooze").h(px(28.)).px(px(12.)).rounded_full()
                .flex().items_center().bg(p.ink).text_color(p.ground).text_size(px(12.)).child("Unsnooze")
                .on_click(cx.listener(move |this, _, _, cx| this.snooze(&one, None, cx))));
        }
        for (i, choice) in inbox_core::organize::snooze::choices(Local::now()).into_iter().enumerate() {
            let when = choice.date.with_timezone(&Local).format("%a %H:%M").to_string();
            let one = m.clone();
            row = row.child(div().id(SharedString::from(format!("snooze-{i}"))).role(A11y::Button).aria_label(format!("{}, {when}", choice.title))
                .h(px(28.)).px(px(12.)).rounded_full().flex().items_center().gap(px(6.)).bg(p.wash).text_size(px(12.)).text_color(p.ink)
                .child(choice.title).child(div().text_color(p.muted).child(when))
                .on_click(cx.listener(move |this, _, _, cx| this.snooze(&one, Some(choice.date), cx))));
        }
        row
    }

    /// Your answer for a sender, kept; their mail moves to the inbox, the Feed, or out of sight.
    fn screen(&mut self, email: &str, verdict: Verdict, cx: &mut Context<Self>) {
        self.screener.verdicts.insert(email.to_lowercase(), verdict);
        if let Err(e) = store::save_screener(&self.screener) {
            self.notice = Some((format!("Couldn't keep that: {e}"), Instant::now() + Duration::from_secs(5)));
        }
        self.selected = None;
        self.reload(cx);
    }

    /// An invitation in the mail: what and when, and Accept, Maybe, Decline, which answer the organizer
    /// with an iCalendar REPLY (as the Mac's InvitationCard does). Only when it asks you for an answer.
    fn invitation_card(&self, m: &MessageSummary, body: &inbox_mail::Body, p: Palette, cx: &mut Context<Self>) -> Option<AnyElement> {
        use inbox_core::dates::invitation::{Answer, Invitation};
        let invite = Invitation::parse(body.calendar.as_deref()?, inbox_core::dates::local_zone())?;
        let account = self.accounts.iter().position(|a| a.id() == m.account_id).unwrap_or(0);
        let me = self.me(account);
        if !invite.wants_answer(&me.email) {
            return None;
        }
        let local = invite.start.with_timezone(&Local);
        let when = if invite.all_day { local.format("%A %e %B").to_string() } else { local.format("%A %e %B, %H:%M").to_string() };
        let mut buttons = div().flex().gap(px(8.));
        for (answer, label, id) in [(Answer::Accepted, "Accept", "invite-yes"), (Answer::Tentative, "Maybe", "invite-maybe"), (Answer::Declined, "Decline", "invite-no")] {
            let (invite, me, original) = (invite.clone(), me.clone(), m.clone());
            buttons = buttons.child(div().id(id).role(A11y::Button).aria_label(label).h(px(30.)).px(px(14.)).rounded_full().flex().items_center()
                .bg(if answer == Answer::Accepted { p.ink } else { p.ground }).text_color(if answer == Answer::Accepted { p.ground } else { p.ink })
                .text_size(px(12.5)).font_weight(FontWeight::SEMIBOLD).child(label)
                .on_click(cx.listener(move |this, _, _, cx| this.answer_invitation(&invite, answer, &me, &original, cx))));
        }
        Some(div().flex().flex_col().gap(px(10.)).p(px(14.)).rounded(px(12.)).bg(p.wash)
            .child(div().flex().items_center().gap(px(10.))
                .child(symbol("calendar", 16., p.muted))
                .child(div().flex().flex_col()
                    .child(div().text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(invite.title.clone()))
                    .child(div().text_size(px(11.5)).text_color(p.muted).child(match &invite.organizer {
                        Some(o) => format!("{when} · from {}", o.display()),
                        None => when,
                    }))))
            .child(buttons)
            .into_any_element())
    }

    /// The answer to the organizer, through the outbox: "Accepted: Design review" with the REPLY attached.
    fn answer_invitation(&mut self, invite: &inbox_core::dates::invitation::Invitation, answer: inbox_core::dates::invitation::Answer,
                         me: &Address, original: &MessageSummary, cx: &mut Context<Self>) {
        use inbox_core::dates::invitation::Answer;
        let Some(organizer) = invite.organizer.clone() else { return };
        let verb = match answer { Answer::Accepted => "Accepted", Answer::Tentative => "Tentative", Answer::Declined => "Declined" };
        let mut reply = OutgoingMessage::new(me.clone(), vec![organizer], format!("{verb}: {}", invite.title), String::new());
        reply.in_reply_to = (!original.message_id.is_empty()).then(|| original.message_id.clone());
        reply.calendar_reply = Some(invite.reply(me, answer, chrono::Utc::now()));
        let account = self.accounts.iter().find(|a| a.id() == original.account_id).cloned().filter(|_| !store::demo());
        self.notice = Some(match account.map(|a| self.engine.send(&a, reply, Duration::ZERO)) {
            Some(Ok(())) => (format!("{verb}: the answer goes to the organizer."), Instant::now() + Duration::from_secs(4)),
            Some(Err(e)) => (format!("Couldn't answer: {e}"), Instant::now() + Duration::from_secs(6)),
            None => ("Demo: nothing is sent.".into(), Instant::now() + Duration::from_secs(3)),
        });
        cx.notify();
    }

    /// A date in the mail (DateFinder's rules) as a card: when, and Add to Calendar, which hands an
    /// .ics to the system's calendar app (Inbox's own calendar comes with CalDAV).
    fn date_card(&self, m: &MessageSummary, body: &inbox_mail::Body, p: Palette, cx: &mut Context<Self>) -> Option<AnyElement> {
        let text = if body.text.trim().is_empty() { body.html.as_deref().map(inbox_core::mime::strip_html).unwrap_or_default() } else { body.text.clone() };
        let zone = inbox_core::dates::local_zone();
        let found = inbox_core::dates::finder::find(&text, chrono::Utc::now(), zone, false).into_iter().next()?;
        let local = found.start.with_timezone(&Local);
        let when = if found.all_day { local.format("%A %e %B").to_string() } else { local.format("%A %e %B, %H:%M").to_string() };
        let (title, notes, uid) = (m.subject.clone(), format!("From {}", m.from.display()), format!("{}@inbox", m.id().replace('/', "-")));
        let (start, all_day) = (found.start, found.all_day);
        Some(div().flex().items_center().gap(px(12.)).p(px(12.)).rounded(px(12.)).bg(p.wash)
            .child(symbol("calendar", 16., p.muted))
            .child(div().flex_1().flex().flex_col()
                .child(div().text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(when))
                .child(div().text_size(px(11.5)).text_color(p.muted).child(format!("\"{}\"", found.text))))
            .child(div().id("add-to-calendar").role(A11y::Button).aria_label("Add to Calendar").h(px(30.)).px(px(14.)).rounded_full()
                .flex().items_center().bg(p.ink).text_color(p.ground).text_size(px(12.5)).font_weight(FontWeight::SEMIBOLD)
                .child("Add to Calendar")
                .on_click(cx.listener(move |this, _, _, cx| {
                    let ics = inbox_core::dates::event_file(&uid, &title, &notes, start, all_day, chrono::Utc::now());
                    let file = std::env::temp_dir().join(format!("{uid}.ics"));
                    match std::fs::write(&file, ics) {
                        Ok(()) => cx.open_with_system(&file),
                        Err(e) => this.notice = Some((format!("Couldn't make the event: {e}"), Instant::now() + Duration::from_secs(5))),
                    }
                    cx.notify();
                })))
            .into_any_element())
    }

    /// What can be said about the sender, as on the Mac: Verified (green) when the receiving server's
    /// checks passed, an amber badge when they didn't; a warning card with phishing signs (then no green
    /// badge at all); and Unsubscribe for a list, hidden for suspicious mail (that only confirms the address).
    fn trust(&self, m: &MessageSummary, body: &inbox_mail::Body, p: Palette, cx: &mut Context<Self>) -> AnyElement {
        use inbox_core::mime::Verdict as Auth;
        let signs = inbox_core::safety::phishing::check(&m.from, body.html.as_deref());
        let verdict = body.auth.as_ref().and_then(|a| a.verdict);
        let domain = m.from.email.rsplit('@').next().unwrap_or("").to_string();
        let mut row = div().flex().flex_wrap().items_center().gap(px(8.));
        match verdict {
            Some(Auth::Verified) if signs.is_empty() => {
                row = row.child(div().flex().items_center().gap(px(6.)).h(px(26.)).px(px(10.)).rounded_full().bg(p.wash)
                    .text_size(px(12.)).text_color(p.safe).child(symbol("shield-check", 13., p.safe)).child(format!("Verified · {domain}")));
            }
            Some(Auth::Suspicious) => {
                let why = body.auth.as_ref().map(|a| a.reasons.join(", ")).unwrap_or_default();
                row = row.child(div().flex().items_center().gap(px(6.)).h(px(26.)).px(px(10.)).rounded_full().bg(p.wash)
                    .text_size(px(12.)).text_color(amber()).child(symbol("shield-alert", 13., amber()))
                    .child(if why.is_empty() { "Not verified".to_string() } else { format!("Not verified: {why}") }));
            }
            _ => {}
        }
        let unsubscribe = body.unsubscribe.clone().filter(|u| !u.is_empty() && signs.is_empty() && verdict != Some(Auth::Suspicious));
        if let Some(how) = unsubscribe {
            let (one_click, web, mail) = (how.one_click.clone(), how.web.clone(), how.mail.clone());
            let account = self.account_for(Some(m));
            row = row.child(div().id("unsubscribe").role(A11y::Button).aria_label("Unsubscribe").h(px(26.)).px(px(12.)).rounded_full()
                .flex().items_center().bg(p.wash).hover(|s| s.bg(p.hover)).text_size(px(12.)).text_color(p.ink).child("Unsubscribe")
                .on_click(cx.listener(move |this, _, window, cx| {
                    if let Some(url) = one_click.clone() {
                        if store::demo() {
                            this.notice = Some(("Demo: nothing is sent.".into(), Instant::now() + Duration::from_secs(3)));
                        } else {
                            this.engine.unsubscribe_one_click(url);
                        }
                    } else if let Some(url) = web.clone() {
                        cx.open_url(&url);
                    } else if let Some(to) = mail.as_deref().and_then(inbox_core::reading::links::Mailto::parse) {
                        let mut start = OutgoingMessage::new(this.me(account), to.to, if to.subject.is_empty() { "Unsubscribe".to_string() } else { to.subject }, to.body);
                        start.cc = to.cc;
                        this.write(start, account, window, cx);
                    }
                    cx.notify();
                })));
        }
        let card = (!signs.is_empty()).then(|| {
            div().flex().flex_col().gap(px(6.)).p(px(12.)).rounded(px(12.)).bg(p.wash).border_1().border_color(amber())
                .child(div().flex().items_center().gap(px(8.)).text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).text_color(amber())
                    .child(symbol("triangle-alert", 15., amber())).child("This mail looks like a scam"))
                .children(signs.iter().map(|s| div().text_size(px(12.)).text_color(p.ink).child(format!("• {s}"))).collect::<Vec<_>>())
                .child(div().text_size(px(11.5)).text_color(p.muted).child("Don't sign in or pay through its links. Open the site yourself if in doubt."))
        });
        div().flex().flex_col().gap(px(10.)).children(card).child(row).into_any_element()
    }

    /// The card over a new sender's first mail: Let In, Feed, Block.
    fn screen_card(&self, m: &MessageSummary, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let button = |id: &'static str, label: &'static str, primary: bool| {
            div().id(id).role(A11y::Button).aria_label(label).h(px(30.)).px(px(14.)).rounded_full().flex().items_center()
                .bg(if primary { p.ink } else { p.wash }).text_color(if primary { p.ground } else { p.ink })
                .text_size(px(12.5)).font_weight(FontWeight::SEMIBOLD).child(label)
        };
        let (a, b, c) = (m.from.email.clone(), m.from.email.clone(), m.from.email.clone());
        div().flex().flex_col().gap(px(10.)).p(px(14.)).rounded(px(12.)).bg(p.wash)
            .child(div().text_size(px(13.)).text_color(p.ink)
                .child(format!("{} writes for the first time. Let them into your inbox?", m.from.display())))
            .child(div().flex().gap(px(8.))
                .child(button("screen-yes", "Let In", true).on_click(cx.listener(move |this, _, _, cx| this.screen(&a, Verdict::Yes, cx))))
                .child(button("screen-feed", "Feed", false).on_click(cx.listener(move |this, _, _, cx| this.screen(&b, Verdict::Feed, cx))))
                .child(button("screen-no", "Block", false).on_click(cx.listener(move |this, _, _, cx| this.screen(&c, Verdict::No, cx)))))
            .child(div().text_size(px(11.5)).text_color(p.muted)
                .child("Feed keeps their mail out of the inbox, in the Feed. Block hides it here. Screener and Feed are Inbox's own: other mail apps still show these mails."))
    }

    /// Copied, and cleared again after 90 s if it's still what's on the clipboard (as on the Mac).
    fn copy_code(&mut self, code: String, cx: &mut Context<Self>) {
        cx.write_to_clipboard(ClipboardItem::new_string(code.clone()));
        self.copied = Some(code.clone());
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_secs(90)).await;
            let _ = this.update(cx, |this, cx| {
                if cx.read_from_clipboard().and_then(|c| c.text()).as_deref() == Some(code.as_str()) {
                    cx.write_to_clipboard(ClipboardItem::new_string(String::new()));
                }
                if this.copied.as_deref() == Some(code.as_str()) {
                    this.copied = None;
                }
                cx.notify();
            });
        })
        .detach();
        cx.notify();
    }

    /// The open mail, for the shortcuts.
    fn current(&self) -> Option<MessageSummary> {
        self.selected.as_ref().and_then(|id| self.messages.iter().find(|m| &m.id() == id)).cloned()
    }

    /// ↑ ↓: the mail above or below the open one (the first, if none is open).
    fn step(&mut self, by: isize, cx: &mut Context<Self>) {
        let at = self.selected.as_ref().and_then(|id| self.messages.iter().position(|m| &m.id() == id));
        let next = match at {
            None => 0,
            Some(i) => (i as isize + by).clamp(0, self.messages.len() as isize - 1) as usize,
        };
        if let Some(m) = self.messages.get(next) {
            self.select(m.id(), cx);
        }
    }

    fn select(&mut self, id: String, cx: &mut Context<Self>) {
        let Some(m) = self.messages.iter().find(|m| m.id() == id).cloned() else { return };
        self.selected = Some(id);
        if !m.seen {
            self.act_on(&m, Action::Seen(true), cx);
        }
        if let Some(a) = self.accounts.iter().find(|a| a.id() == m.account_id).filter(|_| !store::demo()) {
            self.engine.open(a.clone(), m);
        }
        self.reload(cx);
    }

    /// Here at once and on the server; in demo mode (no account behind the mail) only here.
    fn act_on(&mut self, m: &MessageSummary, action: Action, cx: &mut Context<Self>) {
        match self.accounts.iter().find(|a| a.id() == m.account_id).filter(|_| !store::demo()) {
            Some(a) => self.engine.act(a.clone(), m.clone(), action),
            None => {
                let mut db = self.engine.db();
                let _ = match action {
                    Action::Seen(on) => db.set_seen(m, on),
                    Action::Flag(on) => db.set_flagged(m, on),
                    Action::Archive | Action::Delete => db.remove(m),
                };
            }
        }
        if matches!(action, Action::Archive | Action::Delete) {
            // The next mail takes its place, as on the Mac.
            let at = self.messages.iter().position(|x| x.id() == m.id());
            self.selected = at.and_then(|i| self.messages.get(i + 1).or_else(|| i.checked_sub(1).and_then(|j| self.messages.get(j)))).map(|x| x.id());
        }
        self.reload(cx);
    }

    /// Reply, Reply All, Forward: the Mac's second capsule.
    fn answers(&self, m: &MessageSummary, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let door = |id: &'static str, icon: &'static str, tip: &'static str| {
            div().id(id).role(A11y::Button).aria_label(tip).size(px(30.)).rounded_full().flex().items_center().justify_center()
                .hover(|s| s.bg(p.hover)).child(symbol(icon, 15., p.muted))
                .tooltip(move |window, cx| Tooltip::new(tip).build(window, cx))
        };
        let (one, two, three) = (m.clone(), m.clone(), m.clone());
        div().flex().gap(px(2.)).p(px(3.)).rounded_full().bg(p.wash)
            .child(door("reply", "reply", "Reply").on_click(cx.listener(move |this, _, window, cx| this.answer(&one, 0, window, cx))))
            .child(door("reply-all", "reply-all", "Reply All").on_click(cx.listener(move |this, _, window, cx| this.answer(&two, 1, window, cx))))
            .child(door("forward", "forward", "Forward").on_click(cx.listener(move |this, _, window, cx| this.answer(&three, 2, window, cx))))
    }

    /// The open mail's buttons, as the Mac's capsule: archive, delete, flag, unread.
    fn doors(&self, m: &MessageSummary, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let door = |id: &'static str, icon: &'static str, tip: &'static str| {
            div().id(id).role(A11y::Button).aria_label(tip).size(px(30.)).rounded_full().flex().items_center().justify_center()
                .hover(|s| s.bg(p.hover)).child(symbol(icon, 15., p.muted))
                .tooltip(move |window, cx| Tooltip::new(tip).build(window, cx))
        };
        let snoozed = self.snoozed.contains_key(&m.id());
        let (flag, unread) = (m.flagged, m.seen);
        let one = m.clone();
        let two = m.clone();
        let three = m.clone();
        let four = m.clone();
        div().flex().gap(px(2.)).p(px(3.)).rounded_full().bg(p.wash)
            .child(door("archive", "archive", "Archive").on_click(cx.listener(move |this, _, _, cx| this.act_on(&one, Action::Archive, cx))))
            .child(door("delete", "trash", "Delete").on_click(cx.listener(move |this, _, _, cx| this.act_on(&two, Action::Delete, cx))))
            .child(door("flag", if flag { "flag-off" } else { "flag" }, if flag { "Unflag" } else { "Flag" })
                .on_click(cx.listener(move |this, _, _, cx| this.act_on(&three, Action::Flag(!flag), cx))))
            .child(door("unread", if unread { "mail" } else { "mail-open" }, if unread { "Mark as Unread" } else { "Mark as Read" })
                .on_click(cx.listener(move |this, _, _, cx| this.act_on(&four, Action::Seen(!unread), cx))))
            .child(door("snooze", "moon", if snoozed { "Snoozed: change or unsnooze" } else { "Snooze: hide it until later" })
                .on_click(cx.listener(|this, _, _, cx| { this.snooze_open = !this.snooze_open; cx.notify() })))
    }

    fn start_adding(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let email = cx.new(|cx| InputState::new(window, cx).placeholder("you@example.com"));
        let password = cx.new(|cx| InputState::new(window, cx).placeholder("App password").masked(true));
        let watch = cx.subscribe(&email, |this: &mut Self, state, e: &InputEvent, cx| {
            if matches!(e, InputEvent::Change) {
                let typed = state.read(cx).value().to_string();
                if let Some(a) = &mut this.adding {
                    a.provider = Provider::detect(&typed);
                    a.error = None;
                    // An own domain may be Microsoft 365, Zoho or Yandex 360 behind its MX (a company's mail).
                    let domain = typed.rsplit_once('@').map(|(_, d)| d.trim().to_lowercase()).filter(|d| d.contains('.') && !d.ends_with('.'));
                    if a.provider.as_ref().is_some_and(|p| p.id == "custom") && domain != a.asked {
                        if let Some(d) = domain.clone() {
                            this.engine.check_domain(d);
                        }
                        a.asked = domain;
                    }
                }
                cx.notify();
            }
        });
        email.update(cx, |s, cx| s.focus(window, cx));
        self.adding = Some(Adding { email, password, provider: None, oauth_domain: None, hosted: None, asked: None, waiting: false, error: None, _subscriptions: vec![watch] });
        cx.notify();
    }

    fn sign_in(&mut self, cx: &mut Context<Self>) {
        let Some(adding) = &mut self.adding else { return };
        let address = adding.email.read(cx).value().trim().to_string();
        let Some(provider) = Provider::detect(&address) else {
            adding.error = Some("That doesn't look like a mail address.".into());
            cx.notify();
            return;
        };
        adding.waiting = true;
        adding.error = None;
        let domain = address.rsplit_once('@').map(|(_, d)| d.to_lowercase());
        let provider = adding.hosted.clone().filter(|(d, _)| Some(d) == domain.as_ref()).map_or(provider, |(_, p)| p);
        if let Some(oauth) = adding.sign_in_with(&address) {
            self.engine.add_signed_in(oauth, address);
        } else {
            let password = adding.password.read(cx).value().replace(' ', "");
            if password.is_empty() {
                adding.waiting = false;
                adding.error = Some("Enter the app password.".into());
            } else {
                self.engine.add_with_password(Account::new(&address, &provider, ""), password);
            }
        }
        cx.notify();
    }

    fn sidebar(&self, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let unread = self.messages.iter().filter(|m| !m.seen).count();
        let square = |id: SharedString, label: String, on: bool| {
            div().id(id).role(A11y::Button).size(px(m::PIN)).rounded(px(8.)).flex().items_center().justify_center()
                .bg(if on { p.faint } else { p.wash }).text_color(p.ink).text_size(px(12.)).font_weight(FontWeight::SEMIBOLD)
                .child(label)
        };
        let mut squares = div().flex().flex_wrap().gap(px(6.)).child(
            div().id("new-mail").role(A11y::Button).aria_label("New Mail").size(px(m::PIN)).rounded(px(8.)).flex().items_center().justify_center().bg(p.wash)
                .child(symbol("square-pen", 15., p.ink))
                .tooltip(|window, cx| Tooltip::new("New Mail").build(window, cx))
                .on_click(cx.listener(|this, _, window, cx| this.new_mail(window, cx))),
        ).child(
            square("all".into(), "All".into(), self.account.is_none())
                .aria_label(if self.account.is_none() { "All accounts, selected" } else { "All accounts" })
                .on_click(cx.listener(|this, _, _, cx| { this.account = None; this.reload(cx) })),
        );
        for (i, s) in self.squares.iter().enumerate() {
            squares = squares.child(
                square(SharedString::from(format!("acc-{}", s.id)), s.mark.clone(), self.account == Some(i))
                    .aria_label(if self.account == Some(i) { format!("{}, selected", s.email) } else { s.email.clone() })
                    .on_click(cx.listener(move |this, _, _, cx| { this.account = Some(i); this.selected = None; this.reload(cx) })),
            );
        }
        squares = squares.child(
            square("add".into(), "+".into(), false).aria_label("Add an account").on_click(cx.listener(|this, _, window, cx| this.start_adding(window, cx))),
        );
        let place = self.place;
        let folder = |role: Place, count: Option<usize>, cx: &mut Context<Self>| {
            let on = place == role;
            div().id(role.title()).role(A11y::Button).aria_label(if on { format!("{}, selected", role.title()) } else { role.title().to_string() })
                .h(px(32.)).px(px(10.)).rounded(px(m::ROW_RADIUS)).flex().items_center().justify_between()
                .bg(if on { p.wash } else { transparent_black() }).hover(|s| s.bg(p.hover))
                .text_color(if on { p.ink } else { p.muted }).text_size(px(13.))
                .child(div().flex().items_center().gap(px(10.)).child(symbol(role.icon(), 15., if on { p.ink } else { p.muted })).child(role.title()))
                .children(count.filter(|c| *c > 0).map(|c| div().text_size(px(11.)).text_color(p.muted).child(c.to_string())))
                .on_click(cx.listener(move |this, _, _, cx| this.go(role, cx)))
        };
        let row = |icon: &'static str, label: &'static str, count: Option<usize>, on: bool| {
            div().h(px(32.)).px(px(10.)).rounded(px(m::ROW_RADIUS)).flex().items_center().justify_between()
                .bg(if on { p.wash } else { transparent_black() }).text_color(if on { p.ink } else { p.muted }).text_size(px(13.))
                .child(div().flex().items_center().gap(px(10.)).child(symbol(icon, 15., if on { p.ink } else { p.muted })).child(label))
                .children(count.filter(|c| *c > 0).map(|c| div().text_size(px(11.)).text_color(p.muted).child(c.to_string())))
        };
        let footer = match (self.squares.len(), self.problems.values().next()) {
            (0, _) => "No accounts yet".to_string(),
            (_, Some(problem)) => problem.clone(),
            (n, None) if store::demo() => format!("{n} accounts · demo"),
            (1, None) => "1 account · live".into(),
            (n, None) => format!("{n} accounts · live"),
        };
        div().w(px(m::SIDE)).h_full().flex().flex_col().px(px(10.))
            // The window's lights sit in the top band, as on the Mac.
            .child(div().h(px(m::STRIP)))
            .child(squares)
            .child(div().h(px(12.)))
            .child(folder(Place::Folder(Role::Inbox), (place == Place::Folder(Role::Inbox)).then_some(unread), cx))
            .child(folder(Place::Folder(Role::Sent), None, cx))
            .child(folder(Place::Folder(Role::Archive), None, cx))
            .child(folder(Place::Folder(Role::Drafts), None, cx))
            .child(folder(Place::Folder(Role::Junk), None, cx))
            .child(folder(Place::Folder(Role::Trash), None, cx))
            .child(div().my(px(10.)).mx(px(8.)).h(px(1.)).bg(p.hairline))
            .child(folder(Place::Calendar, None, cx))
            .child(row("paperclip", "Attachments", None, false))
            .child(folder(Place::Screener, Some(self.waiting), cx))
            .children(self.screener.verdicts.values().any(|v| *v == Verdict::Feed).then(|| folder(Place::Feed, None, cx)))
            .children((!self.snoozed.is_empty()).then(|| folder(Place::Snoozed, Some(self.snoozed.len()), cx)))
            .child(div().flex_1())
            .child(div().min_h(px(40.)).px(px(10.)).py(px(8.)).flex().items_center().gap(px(8.)).text_size(px(11.)).text_color(p.muted)
                .child(div().id("settings").role(A11y::Button).aria_label("Settings").child(symbol("settings-2", 14., p.muted))
                    .tooltip(|window, cx| Tooltip::new("Settings").build(window, cx))
                    .on_click(cx.listener(|this, _, window, cx| this.open_settings(window, cx))))
                .child(footer))
    }

    fn list(&self, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let title = match (self.place, self.account.and_then(|a| self.squares.get(a))) {
            (Place::Folder(Role::Inbox), None) => "All inboxes".to_string(),
            (place, None) => place.title().to_string(),
            (Place::Folder(Role::Inbox), Some(s)) => s.email.clone(),
            (place, Some(s)) => format!("{} · {}", place.title(), s.email),
        };
        let unread = self.messages.iter().filter(|m| !m.seen).count();
        let header = div().h(px(m::STRIP)).px(px(16.)).flex().items_center().gap(px(10.))
            .child(div().flex().flex_col().min_w(px(0.)).flex_1()
                .child(div().text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).whitespace_nowrap().overflow_hidden().text_ellipsis().child(title))
                .child(div().text_size(px(11.)).text_color(p.muted).child(format!("{unread} unread"))))
            .child(div().w(px(160.)).child(Input::new(&self.search).small().prefix(symbol("search", 12., p.muted))));
        let mut rows = div().id("rows").flex_1().overflow_y_scroll().px(px(8.)).py(px(4.)).flex().flex_col().gap(px(2.));
        for mail in &self.messages {
            rows = rows.child(self.row(mail, p, cx));
        }
        if self.messages.is_empty() {
            let text = if self.squares.is_empty() { "Add an account to see your mail." } else { "Nothing here." };
            rows = rows.child(div().p(px(24.)).text_size(px(13.)).text_color(p.muted).child(text));
        }
        div().w(px(m::LIST)).h_full().flex().flex_col().bg(p.ground).rounded(px(m::CARD_RADIUS))
            .border_1().border_color(p.hairline).overflow_hidden()
            .child(header)
            .child(div().h(px(1.)).bg(p.hairline))
            .child(rows)
    }

    fn row(&self, mail: &MessageSummary, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let id = mail.id();
        let on = self.selected.as_deref() == Some(id.as_str());
        let preview = self.engine.db().body(mail).ok().flatten().map(|b| inbox_core::reading::preview::text(&b.text, 200)).unwrap_or_default();
        let when = {
            let local = mail.date.with_timezone(&Local);
            if local.date_naive() == Local::now().date_naive() { local.format("%H:%M").to_string() } else { local.format("%a").to_string() }
        };
        let bold = if mail.seen { FontWeight::NORMAL } else { FontWeight::SEMIBOLD };
        let pick = id.clone();
        let spoken = format!("{}{}, {}, {}", if mail.seen { "" } else { "Unread, " }, mail.from.display(),
                             if mail.subject.is_empty() { "no subject" } else { &mail.subject }, when);
        div().id(SharedString::from(id)).role(A11y::Button).aria_label(spoken).px(px(10.)).py(px(9.)).rounded(px(m::ROW_RADIUS)).flex().gap(px(10.))
            .bg(if on { p.wash } else { transparent_black() })
            .hover(|s| s.bg(p.hover))
            .on_click(cx.listener(move |this, _, window, cx| { window.focus(&this.focus, cx); this.select(pick.clone(), cx) }))
            // Unread: a dot in the margin.
            .child(div().w(px(6.)).pt(px(14.)).child(div().size(px(6.)).rounded_full().bg(if mail.seen { transparent_black() } else { p.ink })))
            .child(avatar(&mail.from.initials(), 34., p))
            .child(div().flex_1().min_w(px(0.)).flex().flex_col().gap(px(1.))
                .child(div().flex().justify_between().gap(px(6.))
                    .child(div().text_size(px(13.)).font_weight(bold).text_color(p.ink).whitespace_nowrap().overflow_hidden().text_ellipsis()
                        .child(mail.from.display().to_string()))
                    .child(div().text_size(px(11.)).text_color(p.muted).child(when)))
                .child(div().text_size(px(12.)).font_weight(bold).text_color(p.ink).whitespace_nowrap().overflow_hidden().text_ellipsis()
                    .child(if mail.subject.is_empty() { "(no subject)".to_string() } else { mail.subject.clone() }))
                .child(div().text_size(px(12.)).text_color(p.muted).whitespace_nowrap().overflow_hidden().text_ellipsis().child(preview))
                .children(self.codes.get(&mail.id()).cloned().flatten().map(|code| {
                    let copied = self.copied.as_deref() == Some(code.as_str());
                    let chip = code.clone();
                    div().mt(px(4.)).self_start().flex().items_center().gap(px(8.)).pl(px(10.)).pr(px(3.)).h(px(26.)).rounded_full().bg(p.wash)
                        .child(div().text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).font_family("monospace").text_color(p.safe).child(code))
                        .child(div().id(SharedString::from(format!("copy-{}", mail.id()))).role(A11y::Button)
                            .aria_label(if copied { "Code copied" } else { "Copy code" }).px(px(10.)).h(px(20.)).rounded_full().bg(p.ink)
                            .flex().items_center().text_size(px(11.5)).font_weight(FontWeight::SEMIBOLD).text_color(p.ground)
                            .child(if copied { "Copied" } else { "Copy" })
                            .on_click(cx.listener(move |this, _, _, cx| { cx.stop_propagation(); this.copy_code(chip.clone(), cx) })))
                })))
    }

    fn reader(&self, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let card = div().flex_1().h_full().bg(p.ground).rounded(px(m::CARD_RADIUS)).border_1().border_color(p.hairline).overflow_hidden();
        let Some(s) = self.selected.as_ref().and_then(|id| self.messages.iter().find(|m| &m.id() == id)) else {
            return card.flex().items_center().justify_center().text_color(p.muted).text_size(px(13.)).child("No message selected");
        };
        let body = self.engine.db().body(s).ok().flatten();
        let id = s.id();
        let allowed = self.settings.web_images || self.remote_allowed.contains(&id);
        // HTML drawn by gpui-kit's renderer (no scripts, ever); web images only once asked for.
        let content: AnyElement = match &body {
            None => div().text_color(p.muted).child("Loading…").into_any_element(),
            Some(b) => match b.html.as_deref() {
                Some(html) => {
                    let blocked = !allowed && reading::mail_html::has_remote_content(html);
                    let shown = reading::mail_html::for_renderer(html, allowed);
                    div().flex().flex_col().gap(px(12.))
                        .children(blocked.then(|| {
                            let pick = id.clone();
                            div().id("load-images").role(A11y::Button).aria_label("Load images from the web").flex().items_center().gap(px(8.)).px(px(12.)).py(px(6.)).rounded_full().bg(p.wash)
                                .text_size(px(12.)).text_color(p.muted)
                                .child(symbol("image", 13., p.muted)).child("Images from the web are blocked. Load Images")
                                .on_click(cx.listener(move |this, _, _, cx| { this.remote_allowed.insert(pick.clone()); cx.notify() }))
                        }))
                        .child(TextView::html(SharedString::from(format!("html-{id}")), shown).selectable(true))
                        .into_any_element()
                }
                None => div().flex().flex_col()
                    .children(b.text.lines().map(|line| div().min_h(px(22.)).child(line.to_string())).collect::<Vec<_>>())
                    .into_any_element(),
            },
        };
        let when = s.date.with_timezone(&Local).format("%e %b %Y at %H:%M").to_string();
        card.child(
            div().id("reader").size_full().overflow_y_scroll().px(px(24.)).py(px(28.)).flex().flex_col().gap(px(18.))
                .child(div().flex().justify_end().gap(px(8.))
                    .children((self.place == Place::Folder(Role::Drafts) && !store::demo()).then(|| {
                        let m = s.clone();
                        div().id("continue-draft").role(A11y::Button).aria_label("Continue Writing").h(px(36.)).px(px(16.)).rounded_full()
                            .flex().items_center().bg(p.ink).text_color(p.ground).text_size(px(13.)).font_weight(FontWeight::SEMIBOLD)
                            .child("Continue Writing")
                            .on_click(cx.listener(move |this, _, _, cx| {
                                if let Some(a) = this.accounts.iter().find(|a| a.id() == m.account_id) {
                                    this.engine.continue_draft(a, &m, store::draft_files());
                                    this.notice = Some(("Opening the draft…".into(), Instant::now() + Duration::from_secs(3)));
                                    cx.notify();
                                }
                            }))
                    }))
                    .child(self.doors(s, p, cx)).child(self.answers(s, p, cx)))
                .children(self.snooze_open.then(|| self.snooze_row(s, p, cx)))
                .children((self.place == Place::Screener).then(|| self.screen_card(s, p, cx)))
                .children(body.as_ref().map(|b| self.trust(s, b, p, cx)))
                .children(body.as_ref().and_then(|b| self.invitation_card(s, b, p, cx).or_else(|| self.date_card(s, b, p, cx))))
                .child(div().text_size(px(20.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(s.subject.clone()))
                .child(div().flex().gap(px(12.))
                    .child(avatar(&s.from.initials(), 34., p))
                    .child(div().flex().flex_col().gap(px(1.))
                        .child(div().text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(s.from.display().to_string()))
                        .child(div().text_size(px(11.5)).text_color(p.muted).child(format!("{} · {}", s.from.email, when)))
                        .child(div().text_size(px(11.5)).text_color(p.muted)
                            .child(format!("To {}", s.to.iter().map(|a| a.email.as_str()).collect::<Vec<_>>().join(", "))))))
                .child(div().max_w(px(680.)).text_size(px(14.)).line_height(px(22.)).text_color(p.ink).child(content))
                .children(body.as_ref().filter(|b| !b.attachments.is_empty()).map(|b| {
                    let mut chips = div().flex().flex_wrap().gap(px(8.));
                    for (i, name) in b.attachments.iter().enumerate() {
                        let (m, file) = (s.clone(), name.clone());
                        chips = chips.child(div().id(SharedString::from(format!("attachment-{i}"))).role(A11y::Button)
                            .aria_label(format!("{name}. Save and open")).flex().items_center().gap(px(8.)).h(px(32.)).px(px(12.))
                            .rounded(px(8.)).bg(p.wash).hover(|s| s.bg(p.hover)).text_size(px(12.5)).text_color(p.ink)
                            .child(symbol("paperclip", 13., p.muted)).child(name.clone())
                            .on_click(cx.listener(move |this, _, _, cx| this.save_attachment(&m, file.clone(), cx))));
                    }
                    chips
                })),
        )
    }

    /// The account card over the window: address, then the sign-in that provider takes.
    fn adding_card(&self, p: Palette, cx: &mut Context<Self>) -> Option<AnyElement> {
        let a = self.adding.as_ref()?;
        let typed = a.email.read(cx).value().to_string();
        let oauth = a.sign_in_with(&typed);
        let typed_domain = typed.rsplit_once('@').map(|(_, d)| d.trim().to_lowercase());
        let hosted = a.hosted.as_ref().filter(|(d, _)| Some(d) == typed_domain.as_ref()).map(|(_, p)| p);
        let button = |id: &'static str, label: String, primary: bool| {
            div().id(id).role(A11y::Button).aria_label(label.clone()).h(px(32.)).px(px(16.)).rounded(px(8.)).flex().items_center().justify_center()
                .bg(if primary { p.ink } else { p.wash }).text_color(if primary { p.ground } else { p.ink })
                .text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).child(label)
        };
        let action = if a.waiting {
            oauth.as_ref().map_or("Signing in…".into(), |o| format!("Waiting for {} in your browser…", o.name))
        } else if let Some(o) = &oauth {
            format!("Sign in with {}", o.name)
        } else {
            "Add Account".into()
        };
        let mut card = div().w(px(420.)).p(px(24.)).rounded(px(14.)).bg(p.ground).border_1().border_color(p.hairline)
            .shadow_lg().flex().flex_col().gap(px(14.))
            .child(div().text_size(px(17.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child("Add an account"))
            .child(Input::new(&a.email));
        if let Some(o) = &oauth {
            card = card.child(div().text_size(px(12.)).text_color(p.muted)
                .child(format!("{0}'s page opens in your browser. Inbox gets a sign-in for your mail only; your password stays with {0}.", o.name)));
        } else if let Some(provider) = hosted.or(a.provider.as_ref()) {
            // Why these servers and not a guess; Google Workspace says "own domain" by its name.
            let found = hosted.map(|h| if h.id == "gmail" { format!("{} · IMAP", h.name) } else { format!("{} (own domain) · IMAP", h.name) });
            card = card.children(found.map(|f| div().text_size(px(12.)).text_color(p.muted).child(f)))
                .child(Input::new(&a.password))
                .child(div().text_size(px(12.)).text_color(p.muted).child(provider.app_password_help.clone()));
        }
        if let Some(error) = &a.error {
            card = card.child(div().text_size(px(12.)).text_color(red()).child(error.clone()));
        }
        let cancel = (!self.accounts.is_empty()).then(|| {
            button("cancel", "Cancel".into(), false).on_click(cx.listener(|this, _, _, cx| { this.adding = None; cx.notify() }))
        });
        card = card.child(div().flex().justify_end().gap(px(8.)).children(cancel)
            .child(button("go", action, true).on_click(cx.listener(|this, _, _, cx| {
                if !this.adding.as_ref().is_some_and(|a| a.waiting) {
                    this.sign_in(cx);
                }
            }))));
        Some(div().absolute().size_full().flex().items_center().justify_center().bg(hsla(0., 0., 0., 0.35)).child(card).into_any_element())
    }
}

/// The amber of a warning, as the Mac's Palette.unsafe.
fn amber() -> Hsla {
    Rgba { r: 0.86, g: 0.55, b: 0.10, a: 1. }.into()
}

/// One of the bundled Lucide icons (gpui-kit assets), as the Mac's SF Symbols.
fn symbol(name: &str, size: f32, color: Hsla) -> Icon {
    Icon::empty().path(format!("icons/{name}.svg")).size(px(size)).text_color(color)
}

/// A round picture with the sender's initials, as the Mac's Avatar without a photo.
fn avatar(initials: &str, size: f32, p: Palette) -> Div {
    div().size(px(size)).flex_none().rounded_full().bg(p.wash).flex().items_center().justify_center()
        .text_size(px(size * 0.35)).font_weight(FontWeight::SEMIBOLD).text_color(p.muted).child(initials.to_string())
}

impl Render for Shell {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let p = Palette::for_window(window);
        if let Some((account, message)) = self.pending_draft.take() {
            self.notice = None;
            self.write(message, account, window, cx);
        }
        let card = self.adding_card(p, cx);
        let settings = self.settings_card(p, cx);
        let from = self.compose.as_ref().and_then(|c| self.accounts.get(c.account)).map(|a| a.email.clone()).unwrap_or_default();
        let compose = self.compose.as_ref().map(|c| c.render(&from, p, cx,
            |this: &mut Self, _, cx| this.send(cx),
            |this: &mut Self, _, cx| this.close_compose(cx),
            |this: &mut Self, _, cx| { if let Some(c) = &mut this.compose { c.show_bcc = true; } cx.notify() },
            |this: &mut Self, _, cx| {
                let n = this.accounts.len().max(1);
                if let Some(c) = &mut this.compose { c.account = (c.account + 1) % n; }
                cx.notify()
            },
            |this: &mut Self, _, cx| this.attach(cx),
            |this: &mut Self, i, cx| {
                if let Some(list) = this.compose.as_mut().and_then(|c| c.start.attachments.as_mut()) && i < list.len() {
                    list.remove(i);
                }
                cx.notify()
            },
            // A snippet in place of the ";;word" typed.
            |this: &mut Self, i, window, cx| {
                let Some(c) = &mut this.compose else { return };
                let (Some(t), Some(s)) = (c.typing.take(), c.matches.get(i).cloned()) else { return };
                let text: Vec<char> = c.body.read(cx).value().chars().collect();
                let end = (t.start + t.length).min(text.len());
                // shortcut: the cursor lands at the end of the text after; keep it after the snippet when gpui-kit can set it.
                let new: String = text[..t.start.min(text.len())].iter().collect::<String>() + &s.text + &text[end..].iter().collect::<String>();
                c.matches.clear();
                c.last_text = new.clone();
                c.body.update(cx, |b, cx| b.set_value(new, window, cx));
                cx.notify();
            },
            &self.templates,
            // Some(MAX): show or hide the templates; Some(i): start from one; None: keep this mail as one.
            |this: &mut Self, pick, window, cx| {
                let Some(c) = &mut this.compose else { return };
                match pick {
                    Some(usize::MAX) => c.templates_open = !c.templates_open,
                    Some(i) => {
                        let Some(t) = this.templates.get(i).cloned() else { return };
                        let to = inbox_core::outgoing::parse_address_list(&c.to.read(cx).value());
                        let first = to.first().map(|a| a.name.split_whitespace().next().unwrap_or("").to_string()).unwrap_or_default();
                        let now = chrono::Utc::now();
                        let (subject, body) = (MailTemplate::fill(&t.subject, &first, now), MailTemplate::fill(&t.body, &first, now));
                        c.subject.update(cx, |s, cx| s.set_value(subject, window, cx));
                        c.last_text = body.clone();
                        c.body.update(cx, |b, cx| b.set_value(body, window, cx));
                        c.templates_open = false;
                    }
                    None => {
                        let subject = c.subject.read(cx).value().to_string();
                        let body = c.body.read(cx).value().to_string();
                        let name = if subject.trim().is_empty() { "Untitled".to_string() } else { subject.clone() };
                        this.templates.push(MailTemplate::new(name, subject, body));
                        let _ = store::save_templates(&this.templates);
                        this.notice = Some(("Kept as a template".into(), Instant::now() + Duration::from_secs(3)));
                    }
                }
                cx.notify();
            },
            // None: show or hide the choices; Some: send at that time.
            |this: &mut Self, at, cx| match at {
                None => { if let Some(c) = &mut this.compose { c.later_open = !c.later_open; } cx.notify() }
                Some(at) => this.send_at(Some(at), cx),
            },
        ));
        let notice = self.notice.as_ref().map(|(text, _)| {
            div().absolute().bottom(px(20.)).left_0().right_0().flex().justify_center().child(
                div().px(px(16.)).py(px(8.)).rounded_full().bg(p.ink).text_color(p.ground).text_size(px(13.)).flex().gap(px(12.))
                    .child(text.clone())
                    .children(self.undo.as_ref().map(|_| {
                        div().id("undo").role(A11y::Button).aria_label("Undo Send").font_weight(FontWeight::SEMIBOLD).child("Undo")
                            .on_click(cx.listener(|this, _, window, cx| this.unsend(window, cx)))
                    })),
            )
        });
        div().size_full().relative().bg(p.frame).flex().p(px(m::CARD_GAP)).pl(px(0.)).gap(px(m::CARD_GAP))
            .key_context("Inbox")
            .track_focus(&self.focus)
            .on_action(cx.listener(|this, _: &NewMail, window, cx| this.new_mail(window, cx)))
            .on_action(cx.listener(|this, _: &Reply, window, cx| if let Some(m) = this.current() { this.answer(&m, 0, window, cx) }))
            .on_action(cx.listener(|this, _: &ReplyAll, window, cx| if let Some(m) = this.current() { this.answer(&m, 1, window, cx) }))
            .on_action(cx.listener(|this, _: &Forward, window, cx| if let Some(m) = this.current() { this.answer(&m, 2, window, cx) }))
            .on_action(cx.listener(|this, _: &DeleteMail, _, cx| if let Some(m) = this.current() { this.act_on(&m, Action::Delete, cx) }))
            .on_action(cx.listener(|this, _: &ArchiveMail, _, cx| if let Some(m) = this.current() { this.act_on(&m, Action::Archive, cx) }))
            .on_action(cx.listener(|this, _: &FlagMail, _, cx| if let Some(m) = this.current() { this.act_on(&m, Action::Flag(!m.flagged), cx) }))
            .on_action(cx.listener(|this, _: &ToggleUnread, _, cx| if let Some(m) = this.current() { this.act_on(&m, Action::Seen(!m.seen), cx) }))
            .on_action(cx.listener(|this, _: &NextMail, _, cx| this.step(1, cx)))
            .on_action(cx.listener(|this, _: &PreviousMail, _, cx| this.step(-1, cx)))
            .on_action(cx.listener(|this, _: &CloseCard, window, cx| {
                // The open card goes; adding the first account can't be closed (there'd be nothing to show).
                if this.compose.take().is_none() && this.editing.take().is_none() && !this.accounts.is_empty() {
                    this.adding = None;
                }
                window.focus(&this.focus, cx);
                cx.notify();
            }))
            .child(self.sidebar(p, cx))
            .children((self.place != Place::Calendar).then(|| self.list(p, cx).into_any_element()))
            .children((self.place != Place::Calendar).then(|| self.reader(p, cx).into_any_element()))
            .children((self.place == Place::Calendar).then(|| self.calendar_view(p, cx)))
            .children(notice)
            .children(compose)
            .children(settings)
            .children(card)
    }
}

fn main() {
    // `inbox --mcp`: the assistant interface over stdin/stdout, for an MCP app (Settings shows how).
    // Nothing may print to stdout before it, and no window opens.
    if std::env::args().any(|a| a == "--mcp") {
        let settings = store::settings();
        let served = store::open_db().and_then(|db| {
            inbox_mail::mcp::run(db, store::accounts(), settings.name, settings.signature, || store::settings().assistants)
        });
        std::process::exit(if served.is_ok() { 0 } else { 1 });
    }
    // shortcut: every Lucide icon (a few MB); embed only the used ones if size matters.
    gpui_kit::application().with_assets(gpui_kit::assets::AllAssets).run(move |cx| {
        gpui_kit::init(cx);
        bind_keys(cx);
        let options = WindowOptions {
            window_bounds: Some(WindowBounds::Windowed(Bounds::centered(None, size(px(1280.), px(820.)), cx))),
            titlebar: Some(TitlebarOptions {
                title: Some("Inbox".into()),
                appears_transparent: true,
                traffic_light_position: Some(point(px(18.), px(18.))),
            }),
            ..Default::default()
        };
        gpui_kit::open_window(options, cx, |window, cx| {
            // Light and dark follow the system, as on the Mac: our palette and gpui-kit's controls (search, fields).
            gpui_kit::component::Theme::sync_system_appearance(Some(window), cx);
            window
                .observe_window_appearance(|window, cx| {
                    gpui_kit::component::Theme::sync_system_appearance(Some(window), cx);
                    window.refresh();
                })
                .detach();
            cx.new(|cx| Shell::new(window, cx).expect("Inbox couldn't open its mail store"))
        })
        .detach_and_log_err(cx);
    });
}
