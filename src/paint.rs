// Doit's flat form in egui: Paper and graphite tokens, the fonts, and the
// word controls. Amber is the one signal, for mail handled in this round.

use eframe::egui::text::{LayoutJob, TextFormat, TextWrapping};
use eframe::egui::{
    self, Align2, Color32, FontData, FontDefinitions, FontFamily, FontId, Painter, Pos2, Rect, Response,
    Sense, Ui, Vec2,
};
use std::sync::Arc;

pub struct Palette {
    pub screen: Color32,
    pub text: Color32,
    pub dim: Color32,
    pub faint: Color32,
    pub unlit: Color32,
    pub line: Color32,
    pub selection: Color32,
    pub highlight: Color32,
    pub accent_fill: Color32,
    pub accent_text: Color32,
    pub alarm: Color32,
}

const fn c(hex: u32) -> Color32 {
    Color32::from_rgb((hex >> 16) as u8, (hex >> 8) as u8, hex as u8)
}

/// Paper. Amber text is darkened to pass 4.5:1 on the screen.
pub const LIGHT: Palette = Palette {
    screen: c(0xF8F8F5),
    text: c(0x1C1C1B),
    dim: c(0x66645F),
    faint: c(0x7A7872),
    unlit: c(0xE6E5E0),
    line: c(0xECEBE6),
    selection: c(0xEEEDE8),
    highlight: c(0xF2F1EC),
    accent_fill: c(0xF0A020),
    accent_text: c(0x8A5B00),
    alarm: c(0xB5342B),
};

/// Graphite.
pub const DARK: Palette = Palette {
    screen: c(0x252629),
    text: c(0xECEAE4),
    dim: c(0xA3A4A8),
    faint: c(0x8A8C92),
    unlit: c(0x3B3D42),
    line: c(0x323439),
    selection: c(0x34363B),
    highlight: c(0x2E3034),
    accent_fill: c(0xFFB020),
    accent_text: c(0xFFB020),
    alarm: c(0xFF6B5B),
};

pub fn palette(ctx: &egui::Context) -> &'static Palette {
    if ctx.theme() == egui::Theme::Dark {
        &DARK
    } else {
        &LIGHT
    }
}

pub fn din(size: f32) -> FontId {
    FontId::new(size, FontFamily::Name("din".into()))
}

pub fn mono(size: f32) -> FontId {
    FontId::monospace(size)
}

pub fn sans(size: f32) -> FontId {
    FontId::proportional(size)
}

pub fn sans_bold(size: f32) -> FontId {
    FontId::new(size, FontFamily::Name("bold".into()))
}

/// SF Pro, SF Pro Bold, SF Mono and DIN from the system, each over egui's defaults.
pub fn install(ctx: &egui::Context) {
    let mut fonts = FontDefinitions::default();
    let fallback = fonts.families[&FontFamily::Proportional].clone();
    for name in ["din", "bold"] {
        fonts.families.insert(FontFamily::Name(name.into()), fallback.clone());
    }
    let sources: [(&str, &str, u32, FontFamily); 4] = [
        ("SF Pro", "/System/Library/Fonts/SFNS.ttf", 0, FontFamily::Proportional),
        ("SF Mono", "/System/Library/Fonts/SFNSMono.ttf", 0, FontFamily::Monospace),
        ("DIN", "/System/Library/Fonts/Supplemental/DIN Alternate Bold.ttf", 0, FontFamily::Name("din".into())),
        // SF Pro is variable and egui draws only its regular cut.
        ("Helvetica Neue Bold", "/System/Library/Fonts/HelveticaNeue.ttc", 1, FontFamily::Name("bold".into())),
    ];
    for (name, path, index, family) in sources {
        if let Ok(bytes) = std::fs::read(path) {
            let mut data = FontData::from_owned(bytes);
            data.index = index;
            fonts.font_data.insert(name.into(), Arc::new(data));
            fonts.families.entry(family).or_default().insert(0, name.into());
        }
    }
    ctx.set_fonts(fonts);

    for theme in [egui::Theme::Light, egui::Theme::Dark] {
        ctx.style_mut_of(theme, |style| {
            style.interaction.tooltip_delay = 0.6;
            style.interaction.selectable_labels = false;
            style.spacing.scroll = egui::style::ScrollStyle::floating();
            // Whole-pixel placement keeps tracked letters the same weight.
            style.visuals.text_options.font_hinting = true;
            style.visuals.text_options.subpixel_binning = false;
        });
    }
}

fn job(s: impl Into<String>, font: FontId, spacing: f32, color: Color32) -> LayoutJob {
    LayoutJob::single_section(s.into(), TextFormat { font_id: font, extra_letter_spacing: spacing, color, ..Default::default() })
}

/// One line of tracked text anchored at `pos`. Returns its rect.
pub fn text(painter: &Painter, pos: Pos2, anchor: Align2, s: impl Into<String>, font: FontId, spacing: f32, color: Color32) -> Rect {
    let galley = painter.layout_job(job(s, font, spacing, color));
    let rect = anchor.anchor_size(pos, galley.size());
    painter.galley(rect.min, galley, color);
    rect
}

/// One line cut to `width` with an ellipsis, left-aligned and centered on `pos.y`.
pub fn text_clipped(painter: &Painter, pos: Pos2, s: &str, font: FontId, color: Color32, width: f32) {
    let mut j = job(s, font, 0.0, color);
    j.wrap = TextWrapping { max_width: width.max(1.0), max_rows: 1, break_anywhere: true, overflow_character: Some('\u{2026}') };
    let galley = painter.layout_job(j);
    let rect = Align2::LEFT_CENTER.anchor_size(pos, galley.size());
    painter.galley(rect.min, galley, color);
}

/// A flat button: its legend in DIN, accent text for the one signal button.
pub fn word(ui: &Ui, p: &Palette, pos: Pos2, anchor: Align2, legend: &str, signal: bool) -> Response {
    word_enabled(ui, p, pos, anchor, legend, signal, true)
}

pub fn word_enabled(ui: &Ui, p: &Palette, pos: Pos2, anchor: Align2, legend: &str, signal: bool, enabled: bool) -> Response {
    let font = din(12.0);
    let size = ui.painter().layout_job(job(legend, font.clone(), 1.2, Color32::WHITE)).size();
    let rect = anchor.anchor_size(pos, size);
    let sense = if enabled { Sense::click() } else { Sense::hover() };
    let resp = ui.interact(rect.expand2(Vec2::new(6.0, 6.0)), ui.scope_id().with(("word", legend, rect.min.y as i32)), sense);
    let base = if signal { p.accent_text } else { p.text };
    let color = if !enabled {
        p.faint.gamma_multiply(0.6)
    } else if resp.is_pointer_button_down_on() {
        base.gamma_multiply(0.5)
    } else {
        base
    };
    text(ui.painter(), rect.min, Align2::LEFT_TOP, legend, font, 1.2, color);
    resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, enabled, legend));
    if enabled {
        resp.on_hover_cursor(egui::CursorIcon::PointingHand)
    } else {
        resp
    }
}
