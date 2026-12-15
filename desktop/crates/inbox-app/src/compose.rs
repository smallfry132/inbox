//! Writing a mail, as the Mac's compose window: From (when there's more than one account), To, Cc,
//! Bcc folded until asked for, Subject, the text. Sending asks once when there's no subject.

use crate::palette::Palette;
use gpui_kit::component::input::{Input, InputState, Textarea, TextareaState};
use gpui_kit::*;
use gpui_kit::Role as A11y;
use inbox_core::outgoing::{OutgoingMessage, parse_address_list};
use inbox_core::Address;

pub struct Compose {
    /// Which of the window's accounts it goes from.
    pub account: usize,
    pub to: Entity<InputState>,
    pub cc: Entity<InputState>,
    pub bcc: Entity<InputState>,
    pub subject: Entity<InputState>,
    pub body: Entity<TextareaState>,
    pub show_bcc: bool,
    /// What a reply or forward carries that isn't typed: Message-ID, what it answers, attachments.
    pub start: OutgoingMessage,
    pub error: Option<String>,
    /// Sending with an empty subject asks once; true after "Send Without Subject".
    pub no_subject_ok: bool,
    pub asking_subject: bool,
    /// Send Later's choices shown.
    pub later_open: bool,
    /// The ";;word" being typed in the text, and the snippets it matches.
    pub typing: Option<inbox_core::outgoing::snippets::SnippetToken>,
    pub matches: Vec<inbox_core::outgoing::Snippet>,
    /// The text as it was before the last change, to tell what was typed.
    pub last_text: String,
    pub templates_open: bool,
    pub _watch: Option<Subscription>,
}

fn typed(list: &[Address]) -> String {
    list.iter().map(|a| if a.name.is_empty() { a.email.clone() } else { format!("{} <{}>", a.name, a.email) }).collect::<Vec<_>>().join(", ")
}

impl Compose {
    pub fn new<T: 'static>(account: usize, start: OutgoingMessage, window: &mut Window, cx: &mut Context<T>) -> Self {
        let field = |value: String, placeholder: &'static str, window: &mut Window, cx: &mut Context<T>| {
            cx.new(|cx| InputState::new(window, cx).placeholder(placeholder).default_value(value))
        };
        let to = field(typed(&start.to), "Name <address>, …", window, cx);
        let cc = field(typed(&start.cc), "", window, cx);
        let bcc = field(typed(&start.bcc), "Not shown to the others", window, cx);
        let subject = field(start.subject.clone(), "", window, cx);
        let text = start.body.clone();
        let body = cx.new(|cx| TextareaState::new(window, cx).default_value(text));
        // A reply starts in the text, above the quote; a new mail at To.
        if start.to.is_empty() {
            to.update(cx, |s, cx| s.focus(window, cx));
        } else {
            body.update(cx, |s, cx| s.focus(window, cx));
        }
        let show_bcc = !start.bcc.is_empty();
        Self { account, to, cc, bcc, subject, body, show_bcc, start, error: None, no_subject_ok: false, asking_subject: false, later_open: false,
               typing: None, matches: vec![], last_text: String::new(), templates_open: false, _watch: None }
    }

    /// The mail as it stands, from `me`.
    pub fn message(&self, me: Address, cx: &App) -> OutgoingMessage {
        let mut m = self.start.clone();
        m.from = me;
        m.to = parse_address_list(&self.to.read(cx).value());
        m.cc = parse_address_list(&self.cc.read(cx).value());
        m.bcc = parse_address_list(&self.bcc.read(cx).value());
        m.subject = self.subject.read(cx).value().to_string();
        m.body = self.body.read(cx).value().to_string();
        m
    }

    pub fn render<T: 'static>(
        &self,
        from: &str,
        p: Palette,
        cx: &mut Context<T>,
        on_send: impl Fn(&mut T, &mut Window, &mut Context<T>) + 'static,
        on_cancel: impl Fn(&mut T, &mut Window, &mut Context<T>) + 'static,
        on_bcc: impl Fn(&mut T, &mut Window, &mut Context<T>) + 'static,
        on_from: impl Fn(&mut T, &mut Window, &mut Context<T>) + 'static,
        on_attach: impl Fn(&mut T, &mut Window, &mut Context<T>) + 'static,
        on_remove: impl Fn(&mut T, usize, &mut Context<T>) + 'static,
        on_snippet: impl Fn(&mut T, usize, &mut Window, &mut Context<T>) + 'static,
        templates: &[inbox_core::outgoing::MailTemplate],
        on_template: impl Fn(&mut T, Option<usize>, &mut Window, &mut Context<T>) + 'static,
        on_later: impl Fn(&mut T, Option<chrono::DateTime<chrono::Utc>>, &mut Context<T>) + 'static,
    ) -> AnyElement {
        let label = |text: &'static str| div().w(px(56.)).text_size(px(12.)).text_color(p.muted).child(text);
        let row = |name: &'static str, field: AnyElement| {
            div().flex().items_center().gap(px(8.)).py(px(4.)).border_b_1().border_color(p.hairline).child(label(name)).child(div().flex_1().child(field))
        };
        let button = |id: &'static str, text: &'static str, primary: bool| {
            div().id(id).role(A11y::Button).aria_label(text).h(px(30.)).px(px(14.)).rounded(px(8.)).flex().items_center()
                .bg(if primary { p.ink } else { p.wash }).text_color(if primary { p.ground } else { p.ink })
                .text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).child(text)
        };
        let from_row = div().id("from").role(A11y::Button).aria_label(format!("From {from}. Change account")).flex().items_center().gap(px(8.)).py(px(6.)).border_b_1().border_color(p.hairline)
            // Inset as the fields' own text is, so From lines up with To and Subject.
            .child(label("From")).child(div().pl(px(11.)).text_size(px(13.)).text_color(p.ink).child(from.to_string()))
            .on_click(cx.listener(move |this, _, window, cx| on_from(this, window, cx)));
        let cc = div().flex().items_center().gap(px(8.)).child(Input::new(&self.cc).appearance(false))
            .children((!self.show_bcc).then(|| {
                div().id("show-bcc").role(A11y::Button).aria_label("Show Bcc").text_size(px(12.)).text_color(p.muted).child("Bcc")
                    .on_click(cx.listener(move |this, _, window, cx| on_bcc(this, window, cx)))
            }));
        let mut card = div().w(px(640.)).max_h(px(720.)).p(px(20.)).rounded(px(14.)).bg(p.ground).border_1().border_color(p.hairline)
            .shadow_lg().flex().flex_col().gap(px(4.))
            .child(from_row)
            .child(row("To", Input::new(&self.to).appearance(false).into_any_element()))
            .child(row("Cc", cc.into_any_element()));
        if self.show_bcc {
            card = card.child(row("Bcc", Input::new(&self.bcc).appearance(false).into_any_element()));
        }
        // Attachments as chips with ×, and the paperclip that adds more.
        let on_remove = std::rc::Rc::new(on_remove);
        let mut files = div().flex().flex_wrap().items_center().gap(px(6.)).py(px(6.));
        for (i, path) in self.start.attachments.iter().flatten().enumerate() {
            let name = path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
            let remove = on_remove.clone();
            files = files.child(div().flex().items_center().gap(px(6.)).h(px(26.)).pl(px(10.)).pr(px(4.)).rounded_full().bg(p.wash)
                .text_size(px(12.)).text_color(p.ink).child(name.clone())
                .child(div().id(SharedString::from(format!("remove-{i}"))).role(A11y::Button).aria_label(format!("Remove {name}"))
                    .size(px(18.)).rounded_full().flex().items_center().justify_center().text_color(p.muted).child("×")
                    .on_click(cx.listener(move |this, _, _, cx| remove(this, i, cx)))));
        }
        files = files.child(div().id("attach").role(A11y::Button).aria_label("Attach Files").flex().items_center().gap(px(6.)).h(px(26.)).px(px(10.))
            .rounded_full().bg(p.wash).text_size(px(12.)).text_color(p.muted).child("Attach…")
            .on_click(cx.listener(move |this, _, window, cx| on_attach(this, window, cx))));
        card = card.child(row("Subject", Input::new(&self.subject).appearance(false).into_any_element()))
            .child(files)
            .child(div().h(px(320.)).pt(px(8.)).child(Textarea::new(&self.body).appearance(false).h_full()));
        // ";;word": the snippets it matches, to put in its place.
        if self.typing.is_some() && !self.matches.is_empty() {
            let on_snippet = std::rc::Rc::new(on_snippet);
            let mut strip = div().flex().flex_wrap().gap(px(6.)).pt(px(4.));
            for (i, s) in self.matches.iter().enumerate() {
                let pick = on_snippet.clone();
                strip = strip.child(div().id(SharedString::from(format!("snippet-{i}"))).role(A11y::Button).aria_label(format!("Snippet {}", s.name))
                    .h(px(26.)).px(px(10.)).rounded_full().flex().items_center().gap(px(6.)).bg(p.wash).text_size(px(12.)).text_color(p.ink)
                    .child(s.name.clone()).child(div().text_color(p.muted).child(format!(";;{}", s.key)))
                    .on_click(cx.listener(move |this, _, window, cx| pick(this, i, window, cx))));
            }
            card = card.child(strip);
        }
        // Templates: start from one, or keep this mail as one.
        let on_template = std::rc::Rc::new(on_template);
        if self.templates_open {
            let mut row = div().flex().flex_wrap().gap(px(6.)).pt(px(4.));
            for (i, t) in templates.iter().enumerate() {
                let pick = on_template.clone();
                row = row.child(div().id(SharedString::from(format!("template-{i}"))).role(A11y::Button).aria_label(format!("Template {}", t.name))
                    .h(px(26.)).px(px(10.)).rounded_full().flex().items_center().bg(p.wash).text_size(px(12.)).text_color(p.ink).child(t.name.clone())
                    .on_click(cx.listener(move |this, _, window, cx| pick(this, Some(i), window, cx))));
            }
            let keep = on_template.clone();
            row = row.child(div().id("template-save").role(A11y::Button).aria_label("Save as Template").h(px(26.)).px(px(10.)).rounded_full()
                .flex().items_center().text_size(px(12.)).text_color(p.muted).child("Save as Template")
                .on_click(cx.listener(move |this, _, window, cx| keep(this, None, window, cx))));
            card = card.child(row);
        }
        if let Some(error) = &self.error {
            card = card.child(div().text_size(px(12.)).text_color(red()).child(error.clone()));
        }
        if self.asking_subject {
            card = card.child(div().text_size(px(12.)).text_color(p.muted)
                .child("No subject: a subject helps the others find and sort your mail. Send again to send it without one."));
        }
        // Send Later: the Mac's choices, in this computer's time; the outbox waits until then.
        let on_later = std::rc::Rc::new(on_later);
        if self.later_open {
            let mut row = div().flex().flex_wrap().gap(px(6.)).pt(px(6.));
            for (i, choice) in inbox_core::organize::send_later::choices(chrono::Local::now()).into_iter().enumerate() {
                let when = choice.date.with_timezone(&chrono::Local).format("%a %H:%M").to_string();
                let later = on_later.clone();
                row = row.child(div().id(SharedString::from(format!("later-{i}"))).role(A11y::Button)
                    .aria_label(format!("{}, {when}", choice.title)).h(px(28.)).px(px(12.)).rounded_full().flex().items_center().gap(px(6.))
                    .bg(p.wash).text_size(px(12.)).text_color(p.ink).child(choice.title).child(div().text_color(p.muted).child(when))
                    .on_click(cx.listener(move |this, _, _, cx| later(this, Some(choice.date), cx))));
            }
            card = card.child(row);
        }
        let toggle = on_later.clone();
        let toggle_templates = on_template.clone();
        card = card.child(div().flex().justify_end().gap(px(8.)).pt(px(8.))
            .child(button("templates", "Templates…", false).on_click(cx.listener(move |this, _, window, cx| toggle_templates(this, Some(usize::MAX), window, cx))))
            .child(button("later", "Send Later…", false).on_click(cx.listener(move |this, _, _, cx| toggle(this, None, cx))))
            .child(button("cancel", "Cancel", false).on_click(cx.listener(move |this, _, window, cx| on_cancel(this, window, cx))))
            .child(button("send", if self.asking_subject { "Send Without Subject" } else { "Send" }, true)
                .on_click(cx.listener(move |this, _, window, cx| on_send(this, window, cx)))));
        div().absolute().size_full().flex().items_center().justify_center().bg(hsla(0., 0., 0., 0.35)).child(card).into_any_element()
    }
}
