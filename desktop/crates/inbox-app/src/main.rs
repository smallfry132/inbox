//! Inbox for Windows and Linux: the Mac's three columns (sidebar, list, reader) on its frame.

mod palette;

use chrono::Local;
use gpui_kit::component::Icon;
use gpui_kit::*;
use inbox_core::demo::{self, DemoAccount, DemoMail};
use palette::{Palette, metrics as m};

struct Shell {
    accounts: Vec<DemoAccount>,
    mails: Vec<DemoMail>,
    /// The account square picked in the sidebar; None is All.
    account: Option<usize>,
    selected: Option<usize>,
}

impl Shell {
    fn new() -> Self {
        Self { accounts: demo::accounts(), mails: demo::mails(), account: None, selected: Some(1) }
    }

    fn visible(&self) -> Vec<usize> {
        (0..self.mails.len())
            .filter(|&i| self.account.is_none_or(|a| self.mails[i].summary.account_id == self.accounts[a].id))
            .collect()
    }

    fn sidebar(&self, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let unread = self.visible().iter().filter(|&&i| !self.mails[i].summary.seen).count();
        let square = |id: &'static str, label: String, on: bool| {
            div().id(id).size(px(m::PIN)).rounded(px(8.)).flex().items_center().justify_center()
                .bg(if on { p.faint } else { p.wash }).text_color(p.ink).text_size(px(12.)).font_weight(FontWeight::SEMIBOLD)
                .child(label)
        };
        let mut squares = div().flex().gap(px(6.)).child(
            square("all", "All".into(), self.account.is_none()).on_click(cx.listener(|this, _, _, cx| { this.account = None; cx.notify() })),
        );
        for (i, a) in self.accounts.iter().enumerate() {
            let ids = ["acc0", "acc1", "acc2", "acc3"];
            squares = squares.child(
                square(ids[i.min(3)], a.mark.into(), self.account == Some(i))
                    .on_click(cx.listener(move |this, _, _, cx| { this.account = Some(i); this.selected = None; cx.notify() })),
            );
        }
        let row = |icon: &'static str, label: &'static str, count: Option<usize>, on: bool| {
            div().h(px(32.)).px(px(10.)).rounded(px(m::ROW_RADIUS)).flex().items_center().justify_between()
                .bg(if on { p.wash } else { transparent_black() }).text_color(if on { p.ink } else { p.muted }).text_size(px(13.))
                .child(div().flex().items_center().gap(px(10.)).child(symbol(icon, 15., if on { p.ink } else { p.muted })).child(label))
                .children(count.filter(|c| *c > 0).map(|c| div().text_size(px(11.)).text_color(p.muted).child(c.to_string())))
        };
        div().w(px(m::SIDE)).h_full().flex().flex_col().px(px(10.))
            // The window's lights sit in the top band, as on the Mac.
            .child(div().h(px(m::STRIP)))
            .child(squares)
            .child(div().h(px(12.)))
            .child(row("inbox", "Inbox", Some(unread), true))
            .child(row("send", "Sent", None, false))
            .child(row("archive", "Archive", None, false))
            .child(row("archive-x", "Junk", None, false))
            .child(row("trash", "Trash", None, false))
            .child(div().my(px(10.)).mx(px(8.)).h(px(1.)).bg(p.hairline))
            .child(row("calendar", "Calendar", None, false))
            .child(row("paperclip", "Attachments", None, false))
            .child(row("user-check", "Screener", None, false))
            .child(div().flex_1())
            .child(div().h(px(40.)).px(px(10.)).flex().items_center().text_size(px(11.)).text_color(p.muted)
                .child(format!("{} accounts · demo", self.accounts.len())))
    }

    fn list(&self, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let shown = self.visible();
        let title = match self.account { None => "All inboxes".to_string(), Some(a) => self.accounts[a].email.to_string() };
        let unread = shown.iter().filter(|&&i| !self.mails[i].summary.seen).count();
        let header = div().h(px(m::STRIP)).px(px(16.)).flex().items_center().gap(px(10.))
            .child(div().flex().flex_col().min_w(px(0.))
                .child(div().text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).whitespace_nowrap().overflow_hidden().text_ellipsis().child(title))
                .child(div().text_size(px(11.)).text_color(p.muted).child(format!("{unread} unread"))))
            .child(div().flex_1())
            .child(div().h(px(28.)).w(px(150.)).px(px(10.)).rounded_full().bg(p.wash).flex().items_center().gap(px(6.))
                .text_size(px(12.)).text_color(p.muted).child(symbol("search", 12., p.muted)).child("Search"));
        let mut rows = div().id("rows").flex_1().overflow_y_scroll().px(px(8.)).py(px(4.)).flex().flex_col().gap(px(2.));
        for i in shown {
            rows = rows.child(self.row(i, p, cx));
        }
        div().w(px(m::LIST)).h_full().flex().flex_col().bg(p.ground).rounded(px(m::CARD_RADIUS))
            .border_1().border_color(p.hairline).overflow_hidden()
            .child(header)
            .child(div().h(px(1.)).bg(p.hairline))
            .child(rows)
    }

    fn row(&self, i: usize, p: Palette, cx: &mut Context<Self>) -> impl IntoElement {
        let mail = &self.mails[i].summary;
        let on = self.selected == Some(i);
        let preview: String = self.mails[i].body.split_whitespace().collect::<Vec<_>>().join(" ");
        let when = {
            let local = mail.date.with_timezone(&Local);
            if local.date_naive() == Local::now().date_naive() { local.format("%H:%M").to_string() } else { local.format("%a").to_string() }
        };
        let bold = if mail.seen { FontWeight::NORMAL } else { FontWeight::SEMIBOLD };
        div().id(("row", i)).px(px(10.)).py(px(9.)).rounded(px(m::ROW_RADIUS)).flex().gap(px(10.))
            .bg(if on { p.wash } else { transparent_black() })
            .hover(|s| s.bg(p.hover))
            .on_click(cx.listener(move |this, _, _, cx| {
                this.selected = Some(i);
                this.mails[i].summary.seen = true;
                cx.notify();
            }))
            // Unread: a dot in the margin.
            .child(div().w(px(6.)).pt(px(14.)).child(div().size(px(6.)).rounded_full().bg(if mail.seen { transparent_black() } else { p.ink })))
            .child(avatar(&mail.from.initials(), 34., p))
            .child(div().flex_1().min_w(px(0.)).flex().flex_col().gap(px(1.))
                .child(div().flex().justify_between().gap(px(6.))
                    .child(div().text_size(px(13.)).font_weight(bold).text_color(p.ink).whitespace_nowrap().overflow_hidden().text_ellipsis()
                        .child(mail.from.display().to_string()))
                    .child(div().text_size(px(11.)).text_color(p.muted).child(when)))
                .child(div().text_size(px(12.)).font_weight(bold).text_color(p.ink).whitespace_nowrap().overflow_hidden().text_ellipsis()
                    .child(mail.subject.clone()))
                .child(div().text_size(px(12.)).text_color(p.muted).whitespace_nowrap().overflow_hidden().text_ellipsis().child(preview)))
    }

    fn reader(&self, p: Palette) -> impl IntoElement {
        let card = div().flex_1().h_full().bg(p.ground).rounded(px(m::CARD_RADIUS)).border_1().border_color(p.hairline).overflow_hidden();
        let Some(i) = self.selected else {
            return card.flex().items_center().justify_center().text_color(p.muted).text_size(px(13.)).child("No message selected");
        };
        let mail = &self.mails[i];
        let s = &mail.summary;
        let when = s.date.with_timezone(&Local).format("%e %b %Y at %H:%M").to_string();
        card.child(
            div().id("reader").size_full().overflow_y_scroll().px(px(24.)).py(px(28.)).flex().flex_col().gap(px(18.))
                .child(div().text_size(px(20.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(s.subject.clone()))
                .child(div().flex().gap(px(12.))
                    .child(avatar(&s.from.initials(), 34., p))
                    .child(div().flex().flex_col().gap(px(1.))
                        .child(div().text_size(px(13.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(s.from.display().to_string()))
                        .child(div().text_size(px(11.5)).text_color(p.muted).child(format!("{} · {}", s.from.email, when)))
                        .child(div().text_size(px(11.5)).text_color(p.muted)
                            .child(format!("To {}", s.to.iter().map(|a| a.email.as_str()).collect::<Vec<_>>().join(", "))))))
                .child(div().max_w(px(640.)).text_size(px(14.)).line_height(px(22.)).text_color(p.ink)
                    .children(mail.body.split('\n').map(|line| div().min_h(px(22.)).child(line.to_string())))),
        )
    }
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
        div().size_full().bg(p.frame).flex().p(px(m::CARD_GAP)).pl(px(0.)).gap(px(m::CARD_GAP))
            .child(self.sidebar(p, cx))
            .child(self.list(p, cx))
            .child(self.reader(p))
    }
}

fn main() {
    // shortcut: every Lucide icon (a few MB); embed only the used ones if size matters.
    gpui_kit::application().with_assets(gpui_kit::assets::AllAssets).run(move |cx| {
        gpui_kit::init(cx);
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
            // Light and dark follow the system, as on the Mac.
            let view = cx.new(|_| Shell::new());
            window.observe_window_appearance(|window, _| window.refresh()).detach();
            view
        })
        .detach_and_log_err(cx);
    });
}
