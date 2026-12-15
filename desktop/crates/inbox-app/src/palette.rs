//! The Mac's Palette and Metrics (Sources/Inbox/Design.swift): every colour a light/dark pair.

use gpui_kit::*;

#[derive(Clone, Copy)]
pub struct Palette {
    pub ground: Hsla,
    pub ink: Hsla,
    pub muted: Hsla,
    pub faint: Hsla,
    pub hairline: Hsla,
    pub wash: Hsla,
    pub hover: Hsla,
    pub frame: Hsla,
    /// Search's safe green: codes, verified senders.
    pub safe: Hsla,
}

fn grey(v: f32) -> Hsla {
    hsla(0., 0., v, 1.)
}

impl Palette {
    pub fn for_window(window: &Window) -> Self {
        let dark = matches!(window.appearance(), WindowAppearance::Dark | WindowAppearance::VibrantDark);
        let pick = |light: f32, dark_v: f32| grey(if dark { dark_v } else { light });
        Self {
            ground: pick(1.0, 0.11),
            ink: pick(0.09, 0.93),
            muted: pick(0.42, 0.58),
            faint: pick(0.83, 0.32),
            hairline: pick(0.91, 0.20),
            wash: pick(0.937, 0.175),
            hover: pick(0.965, 0.15),
            frame: pick(0.955, 0.075),
            safe: if dark { Rgba { r: 0.29, g: 0.87, b: 0.50, a: 1. }.into() } else { Rgba { r: 0.05, g: 0.44, b: 0.20, a: 1. }.into() },
        }
    }
}

/// Sizes in points, as on the Mac.
pub mod metrics {
    pub const STRIP: f32 = 52.;
    pub const SIDE: f32 = 232.;
    pub const LIST: f32 = 340.;
    pub const CARD_GAP: f32 = 8.;
    pub const CARD_RADIUS: f32 = 10.;
    pub const ROW_RADIUS: f32 = 9.;
    pub const PIN: f32 = 32.;
}
