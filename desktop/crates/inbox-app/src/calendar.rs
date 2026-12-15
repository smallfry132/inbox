//! The calendar, as the Mac's: the calendars to show on the left, a month (or the coming days) on the
//! right, with today circled, timed events as a dot and their title, all-day ones as a bar.
//! Events come from CalDAV (inbox-mail's caldav) or, in demo mode, are made up here.

use crate::palette::Palette;
use chrono::{DateTime, Datelike, Duration, Local, NaiveDate, Utc, Weekday};
use gpui_kit::Role as A11y;
use gpui_kit::*;
use gpui_kit::prelude::FluentBuilder as _;

/// One event as the calendar shows it.
#[derive(Clone, Debug)]
pub struct CalEvent {
    pub id: String,
    pub calendar: String,
    pub title: String,
    pub start: DateTime<Utc>,
    pub end: DateTime<Utc>,
    pub all_day: bool,
    pub location: Option<String>,
    /// Where it lives on the server, to delete it: its address, version and account (email).
    pub href: String,
    pub etag: String,
    pub account: String,
}

/// A calendar in the list: its name, colour, and whether it shows.
#[derive(Clone, Debug)]
pub struct Cal {
    pub id: String,
    pub account: String,
    pub name: String,
    pub color: Hsla,
    pub shown: bool,
    pub read_only: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum View {
    /// The coming events, a list.
    Next,
    Month,
}

pub struct CalendarState {
    pub view: View,
    /// A day in the month shown.
    pub anchor: NaiveDate,
    pub calendars: Vec<Cal>,
    pub events: Vec<CalEvent>,
    pub selected: Option<String>,
}

impl CalendarState {
    pub fn new() -> Self {
        Self { view: View::Month, anchor: Local::now().date_naive(), calendars: vec![], events: vec![], selected: None }
    }

    /// The first day of the month shown, and the Monday its grid starts on.
    fn grid_start(&self) -> NaiveDate {
        let first = self.anchor.with_day(1).unwrap_or(self.anchor);
        first - Duration::days(first.weekday().num_days_from_monday() as i64)
    }

    /// The range the month grid shows (six weeks), for fetching.
    pub fn range(&self) -> (DateTime<Utc>, DateTime<Utc>) {
        let start = self.grid_start();
        let from = start.and_hms_opt(0, 0, 0).unwrap().and_local_timezone(Local).earliest().map(|d| d.with_timezone(&Utc)).unwrap_or_default();
        let to = from + Duration::days(42);
        match self.view {
            View::Month => (from, to),
            View::Next => (Utc::now() - Duration::hours(12), Utc::now() + Duration::days(60)),
        }
    }

    pub fn step(&mut self, by: i32) {
        let (y, m) = (self.anchor.year(), self.anchor.month() as i32 - 1 + by);
        let (y, m) = (y + m.div_euclid(12), m.rem_euclid(12) as u32 + 1);
        self.anchor = NaiveDate::from_ymd_opt(y, m, 1).unwrap_or(self.anchor);
    }

    fn color_of(&self, calendar: &str) -> Hsla {
        self.calendars.iter().find(|c| c.id == calendar).map(|c| c.color).unwrap_or(hsla(0.6, 0.5, 0.6, 1.))
    }

    fn shown(&self) -> impl Iterator<Item = &CalEvent> {
        self.events.iter().filter(|e| self.calendars.iter().find(|c| c.id == e.calendar).is_none_or(|c| c.shown))
    }

    /// The events touching a local day, all-day ones first.
    fn on(&self, day: NaiveDate) -> Vec<&CalEvent> {
        let start = day.and_hms_opt(0, 0, 0).unwrap().and_local_timezone(Local).earliest().map(|d| d.with_timezone(&Utc)).unwrap_or_default();
        let end = start + Duration::days(1);
        let mut out: Vec<&CalEvent> = self.shown().filter(|e| e.start < end && (e.end > start || e.start == start)).collect();
        out.sort_by_key(|e| (!e.all_day, e.start));
        out
    }
}

/// The calendars, grouped by account, each with its colour and a tick.
pub fn list<T: 'static>(state: &CalendarState, p: Palette, cx: &mut Context<T>, toggle: impl Fn(&mut T, usize, &mut Context<T>) + 'static) -> AnyElement {
    let toggle = std::rc::Rc::new(toggle);
    let mut col = div().flex().flex_col().gap(px(2.)).p(px(12.));
    let mut last = String::new();
    for (i, c) in state.calendars.iter().enumerate() {
        if c.account != last {
            last = c.account.clone();
            col = col.child(div().pt(px(10.)).pb(px(4.)).text_size(px(11.)).text_color(p.muted).child(c.account.clone()));
        }
        let flip = toggle.clone();
        col = col.child(div().id(SharedString::from(format!("cal-{i}"))).role(A11y::CheckBox)
            .aria_label(format!("{}{}", c.name, if c.shown { ", shown" } else { ", hidden" }))
            .h(px(28.)).px(px(6.)).rounded(px(6.)).flex().items_center().gap(px(10.)).hover(|s| s.bg(p.hover))
            .child(div().size(px(14.)).rounded(px(4.)).border_1().border_color(c.color)
                .bg(if c.shown { c.color } else { transparent_black() }))
            .child(div().text_size(px(13.)).text_color(if c.shown { p.ink } else { p.muted }).child(c.name.clone()))
            .on_click(cx.listener(move |this, _, _, cx| flip(this, i, cx))));
    }
    if state.calendars.is_empty() {
        col = col.child(div().p(px(8.)).text_size(px(12.)).text_color(p.muted)
            .child("Calendars of your accounts show here (iCloud, Fastmail, Yahoo, your own CalDAV server)."));
    }
    col.into_any_element()
}

/// The header: month, ‹ Today ›, + and Next | Month.
pub fn header<T: 'static>(state: &CalendarState, p: Palette, cx: &mut Context<T>,
                          go: impl Fn(&mut T, i32, &mut Context<T>) + 'static,
                          view: impl Fn(&mut T, View, &mut Context<T>) + 'static,
                          add: impl Fn(&mut T, &mut Window, &mut Context<T>) + 'static) -> AnyElement {
    let (go, view) = (std::rc::Rc::new(go), std::rc::Rc::new(view));
    let button = |id: &'static str, label: &'static str| {
        div().id(id).role(A11y::Button).aria_label(label).h(px(28.)).px(px(10.)).rounded(px(7.)).flex().items_center()
            .hover(|s| s.bg(p.hover)).text_size(px(13.)).text_color(p.ink).child(label)
    };
    let (back, today, next) = (go.clone(), go.clone(), go.clone());
    let segment = |id: &'static str, label: &'static str, which: View| {
        let pick = view.clone();
        let on = state.view == which;
        div().id(id).role(A11y::Button).aria_label(if on { format!("{label}, selected") } else { label.to_string() })
            .h(px(24.)).px(px(10.)).rounded(px(6.)).flex().items_center().text_size(px(12.5))
            .bg(if on { p.faint } else { transparent_black() }).text_color(p.ink).child(label)
            .on_click(cx.listener(move |this, _, _, cx| pick(this, which, cx)))
    };
    let title = match state.view {
        View::Month => state.anchor.format("%B %Y").to_string(),
        View::Next => "Coming up".to_string(),
    };
    div().h(px(52.)).px(px(18.)).flex().items_center().gap(px(6.))
        .child(div().flex_1().text_size(px(16.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(title))
        .child(button("cal-back", "‹").aria_label("Previous month").on_click(cx.listener(move |this, _, _, cx| back(this, -1, cx))))
        .child(button("cal-today", "Today").on_click(cx.listener(move |this, _, _, cx| today(this, 0, cx))))
        .child(button("cal-next", "›").aria_label("Next month").on_click(cx.listener(move |this, _, _, cx| next(this, 1, cx))))
        .child(button("cal-add", "+").aria_label("New Event").on_click(cx.listener(move |this, _, window, cx| add(this, window, cx))))
        .child(div().flex().gap(px(2.)).p(px(2.)).rounded(px(8.)).bg(p.wash)
            .child(segment("view-next", "Next", View::Next)).child(segment("view-month", "Month", View::Month)))
        .into_any_element()
}

/// Six weeks from the Monday the month starts in: day numbers, today circled, up to three events a day.
pub fn month<T: 'static>(state: &CalendarState, p: Palette, cx: &mut Context<T>, pick: impl Fn(&mut T, String, &mut Context<T>) + 'static) -> AnyElement {
    let pick = std::rc::Rc::new(pick);
    let start = state.grid_start();
    let today = Local::now().date_naive();
    let mut grid = div().flex_1().flex().flex_col();
    // Weekday names.
    let mut names = div().flex().h(px(24.));
    for w in [Weekday::Mon, Weekday::Tue, Weekday::Wed, Weekday::Thu, Weekday::Fri, Weekday::Sat, Weekday::Sun] {
        names = names.child(div().flex_1().flex().justify_center().items_center().text_size(px(11.5)).text_color(p.muted)
            .child(format!("{w}")));
    }
    grid = grid.child(names);
    for week in 0..6 {
        let mut row = div().flex_1().flex().border_t_1().border_color(p.hairline);
        for d in 0..7 {
            let day = start + Duration::days(week * 7 + d);
            let in_month = day.month() == state.anchor.month();
            let events = state.on(day);
            let number = div().h(px(22.)).flex().items_center().child(
                if day == today {
                    div().size(px(22.)).rounded_full().bg(p.ink).flex().items_center().justify_center()
                        .text_size(px(11.5)).font_weight(FontWeight::SEMIBOLD).text_color(p.ground).child(day.day().to_string())
                } else {
                    div().px(px(2.)).text_size(px(12.)).text_color(if in_month { p.ink } else { p.muted }).child(day.day().to_string())
                });
            let mut cell = div().flex_1().min_w(px(0.)).p(px(6.)).flex().flex_col().gap(px(2.))
                .when(d > 0, |c| c.border_l_1().border_color(p.hairline))
                .when(!in_month, |c| c.opacity(0.6))
                .child(number);
            for e in events.iter().take(3) {
                let color = state.color_of(&e.calendar);
                let on = state.selected.as_deref() == Some(e.id.as_str());
                let (id, choose) = (e.id.clone(), pick.clone());
                let label = div().text_size(px(11.)).whitespace_nowrap().overflow_hidden().text_ellipsis().child(e.title.clone());
                let line = if e.all_day {
                    div().px(px(5.)).h(px(17.)).rounded(px(4.)).flex().items_center()
                        .bg(color.opacity(if on { 0.55 } else { 0.3 })).text_color(p.ink).child(label)
                } else {
                    div().flex().items_center().gap(px(5.)).h(px(17.)).px(px(3.)).rounded(px(4.))
                        .bg(if on { color.opacity(0.25) } else { transparent_black() })
                        .child(div().size(px(6.)).rounded_full().bg(color).flex_none())
                        .child(label.text_color(p.ink))
                };
                let spoken = format!("{}, {}", e.title, if e.all_day { "all day".to_string() } else { e.start.with_timezone(&Local).format("%H:%M").to_string() });
                cell = cell.child(div().id(SharedString::from(format!("ev-{}-{}", day, e.id))).role(A11y::Button).aria_label(spoken)
                    .child(line).on_click(cx.listener(move |this, _, _, cx| choose(this, id.clone(), cx))));
            }
            if events.len() > 3 {
                cell = cell.child(div().text_size(px(10.5)).text_color(p.muted).child(format!("{} more", events.len() - 3)));
            }
            row = row.child(cell);
        }
        grid = grid.child(row);
    }
    grid.into_any_element()
}

/// The coming events, by day.
pub fn next<T: 'static>(state: &CalendarState, p: Palette, cx: &mut Context<T>, pick: impl Fn(&mut T, String, &mut Context<T>) + 'static) -> AnyElement {
    let pick = std::rc::Rc::new(pick);
    let now = Utc::now();
    let mut coming: Vec<&CalEvent> = state.shown().filter(|e| e.end > now).collect();
    coming.sort_by_key(|e| e.start);
    let mut list = div().id("next-events").flex_1().overflow_y_scroll().px(px(18.)).py(px(8.)).flex().flex_col().gap(px(4.));
    let mut last_day = None;
    for e in coming.iter().take(80) {
        let local = e.start.with_timezone(&Local);
        if last_day != Some(local.date_naive()) {
            last_day = Some(local.date_naive());
            list = list.child(div().pt(px(12.)).pb(px(2.)).text_size(px(12.)).font_weight(FontWeight::SEMIBOLD).text_color(p.muted)
                .child(local.format("%A %e %B").to_string()));
        }
        let color = state.color_of(&e.calendar);
        let (id, choose) = (e.id.clone(), pick.clone());
        let when = if e.all_day { "All day".to_string() } else {
            format!("{}–{}", local.format("%H:%M"), e.end.with_timezone(&Local).format("%H:%M"))
        };
        list = list.child(div().id(SharedString::from(format!("next-{}", e.id))).role(A11y::Button).aria_label(format!("{}, {when}", e.title))
            .flex().items_center().gap(px(12.)).p(px(10.)).rounded(px(10.)).bg(p.wash).hover(|s| s.bg(p.hover))
            .child(div().w(px(4.)).h(px(32.)).rounded(px(2.)).bg(color))
            .child(div().flex().flex_col().flex_1().min_w(px(0.))
                .child(div().text_size(px(13.5)).font_weight(FontWeight::MEDIUM).text_color(p.ink).child(e.title.clone()))
                .child(div().text_size(px(12.)).text_color(p.muted)
                    .child([Some(when), e.location.clone()].into_iter().flatten().collect::<Vec<_>>().join(" · "))))
            .on_click(cx.listener(move |this, _, _, cx| choose(this, id.clone(), cx))));
    }
    if coming.is_empty() {
        list = list.child(div().p(px(24.)).text_size(px(13.)).text_color(p.muted).child("Nothing coming up."));
    }
    list.into_any_element()
}

/// The event picked: when, where, and Delete (red, as every delete) for one you can change.
pub fn detail<T: 'static>(state: &CalendarState, p: Palette, cx: &mut Context<T>, delete: impl Fn(&mut T, CalEvent, &mut Context<T>) + 'static) -> Option<AnyElement> {
    let e = state.events.iter().find(|e| Some(e.id.as_str()) == state.selected.as_deref())?.clone();
    let can_change = state.calendars.iter().find(|c| c.id == e.calendar).is_some_and(|c| !c.read_only);
    let local = e.start.with_timezone(&Local);
    let when = if e.all_day { local.format("%A %e %B, all day").to_string() } else {
        format!("{}–{}", local.format("%A %e %B, %H:%M"), e.end.with_timezone(&Local).format("%H:%M"))
    };
    let color = state.color_of(&e.calendar);
    let gone = e.clone();
    Some(div().flex().items_center().gap(px(12.)).px(px(18.)).py(px(12.)).border_t_1().border_color(p.hairline)
        .child(div().w(px(4.)).h(px(34.)).rounded(px(2.)).bg(color))
        .child(div().flex_1().min_w(px(0.)).flex().flex_col()
            .child(div().text_size(px(14.)).font_weight(FontWeight::SEMIBOLD).text_color(p.ink).child(e.title.clone()))
            .child(div().text_size(px(12.)).text_color(p.muted).child([Some(when), e.location.clone()].into_iter().flatten().collect::<Vec<_>>().join(" · "))))
        .children(can_change.then(|| div().id("event-delete").role(A11y::Button).aria_label("Delete Event")
            .h(px(28.)).px(px(12.)).rounded(px(7.)).flex().items_center().bg(red().opacity(0.16)).text_color(red()).text_size(px(13.))
            .child("Delete").on_click(cx.listener(move |this, _, _, cx| delete(this, gone.clone(), cx)))))
        .into_any_element())
}

/// Made-up calendars and events for demo mode and screenshots.
pub fn demo(state: &mut CalendarState) {
    let color = |h: f32| hsla(h, 0.55, 0.58, 1.);
    state.calendars = vec![
        Cal { id: "work".into(), account: "iCloud".into(), name: "Work".into(), color: color(0.6), shown: true, read_only: false },
        Cal { id: "home".into(), account: "iCloud".into(), name: "Home".into(), color: color(0.33), shown: true, read_only: false },
        Cal { id: "holidays".into(), account: "Fastmail".into(), name: "Holidays".into(), color: color(0.08), shown: true, read_only: true },
    ];
    let today = Local::now().date_naive();
    let at = |days: i64, hour: u32| -> DateTime<Utc> {
        (today + Duration::days(days)).and_hms_opt(hour, 0, 0).unwrap().and_local_timezone(Local).earliest().map(|d| d.with_timezone(&Utc)).unwrap_or_default()
    };
    let ev = |id: &str, cal: &str, title: &str, days: i64, hour: u32, hours: i64, all_day: bool, place: Option<&str>| CalEvent {
        id: id.into(), calendar: cal.into(), title: title.into(), start: at(days, if all_day { 0 } else { hour }),
        end: if all_day { at(days + 1, 0) } else { at(days, hour) + Duration::hours(hours) }, all_day, location: place.map(Into::into),
        href: String::new(), etag: String::new(), account: String::new(),
    };
    state.events = vec![
        ev("1", "work", "Standup", 0, 9, 1, false, None),
        ev("2", "work", "Design review · Haruto, Kenji", 1, 15, 1, false, Some("Room 3")),
        ev("3", "home", "Dinner at Priya's", 4, 19, 3, false, Some("Harbour Street 4")),
        ev("4", "work", "Studio visit", 2, 10, 2, false, Some("Studio Lindqvist")),
        ev("5", "holidays", "Winter break", 9, 0, 0, true, None),
        ev("6", "home", "Train to Berlin", 3, 8, 2, false, Some("Hamburg Hbf")),
        ev("7", "work", "Standup", 7, 9, 1, false, None),
        ev("8", "home", "Yoga", -2, 18, 1, false, None),
    ];
}
