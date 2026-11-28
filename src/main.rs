// Post: Gmail delivered on a schedule. Between rounds the window shows only
// when the next one lands. A round lists sender and subject; each message is
// trashed, opened in Gmail, or kept unread in the inbox for later.

mod gmail;
mod paint;
mod schedule;
mod worker;

use chrono::{Local, NaiveDateTime, TimeZone};
use eframe::egui::{self, Align2, Key, Pos2, Rect, Sense, Stroke, Vec2};
use gmail::Mail;
use paint::{din, mono, palette, sans, text, text_clipped, Palette};
use std::sync::mpsc::{Receiver, Sender};
use worker::{Cmd, Event};

const STRIP: f32 = 32.0;
const PAD: f32 = 20.0;
const ROW: f32 = 32.0;
const FOOT: f32 = 60.0;
const SEGMENTS: usize = 24;
const BIG: Vec2 = Vec2::new(560.0, 520.0);
const BIG_MIN: Vec2 = Vec2::new(440.0, 320.0);
/// Between rounds the window is just its title strip: traffic lights and the next time.
const SMALL: Vec2 = Vec2::new(196.0, STRIP);

fn main() -> eframe::Result {
    let demo = std::env::var_os("POST_DEMO").is_some();
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_title("Post")
            .with_inner_size(BIG)
            .with_min_inner_size(BIG_MIN)
            .with_fullsize_content_view(true)
            .with_titlebar_shown(false)
            .with_title_shown(false)
            .with_icon(egui::IconData::default()),
        ..Default::default()
    };
    // A demo run gets its own name, so it keeps its own window geometry.
    let name = if demo { "Post Demo" } else { "Post" };
    eframe::run_native(
        name,
        options,
        Box::new(move |cc| {
            paint::install(&cc.egui_ctx);
            let (tx, rx) = worker::spawn(cc.egui_ctx.clone(), demo);
            Ok(Box::new(App::new(tx, rx)))
        }),
    )
}

#[derive(PartialEq)]
enum Phase {
    Starting,
    NeedClient,
    NeedSignIn,
    SigningIn,
    Ready,
}

struct App {
    tx: Sender<Cmd>,
    rx: Receiver<Event>,
    phase: Phase,
    email: String,
    rows: Vec<Mail>,
    sel: usize,
    /// Rows handled since the list was last empty. Lights the meter.
    done: usize,
    delivered: Option<NaiveDateTime>,
    every: u32,
    next: Option<NaiveDateTime>,
    early: u32,
    error: Option<String>,
    /// The window is the small strip.
    small: bool,
    /// Opened by double-clicking the strip. Shrinks again on losing focus.
    peek: bool,
    /// Where each size last sat, so each returns to its own spot.
    // shortcut: kept in memory only, so a restart opens big in the default spot; persist if that bothers.
    big_at: Option<Rect>,
    small_at: Option<Pos2>,
}

enum Act {
    Open,
    Trash,
    Keep,
}

impl App {
    fn new(tx: Sender<Cmd>, rx: Receiver<Event>) -> App {
        App {
            tx,
            rx,
            phase: Phase::Starting,
            email: String::new(),
            rows: Vec::new(),
            sel: 0,
            done: 0,
            delivered: None,
            every: 60,
            next: None,
            early: 0,
            error: None,
            small: false,
            peek: false,
            big_at: None,
            small_at: None,
        }
    }

    fn drain(&mut self) {
        while let Ok(e) = self.rx.try_recv() {
            match e {
                Event::NeedClient => self.phase = Phase::NeedClient,
                Event::NeedSignIn => self.phase = Phase::NeedSignIn,
                Event::SigningIn => self.phase = Phase::SigningIn,
                Event::Ready { email } => {
                    if !email.is_empty() {
                        self.email = email;
                    }
                    self.phase = Phase::Ready;
                    self.error = None;
                }
                Event::Delivered { at, mail } => {
                    self.error = None;
                    if self.rows.is_empty() {
                        self.done = 0;
                        self.sel = 0;
                    }
                    let fresh: Vec<Mail> =
                        mail.into_iter().filter(|m| !self.rows.iter().any(|r| r.id == m.id)).collect();
                    // Newest stay on top, so a later round goes above what is left of the last.
                    if !fresh.is_empty() {
                        self.sel += if self.rows.is_empty() { 0 } else { fresh.len() };
                        self.rows.splice(0..0, fresh);
                        self.delivered = Some(at);
                    } else if self.rows.is_empty() {
                        self.delivered = Some(at);
                    }
                }
                Event::Plan { every, next, early } => {
                    self.every = every;
                    self.next = Some(next);
                    self.early = early;
                }
                Event::Error(e) => self.error = Some(e),
            }
        }
    }

    fn act(&mut self, i: usize, act: Act) {
        if i >= self.rows.len() {
            return;
        }
        let m = self.rows.remove(i);
        match act {
            Act::Open => {
                let url = format!("https://mail.google.com/mail/?authuser={}#all/{}", gmail::encode(&self.email), m.thread);
                if let Err(e) = std::process::Command::new("open").arg(url).spawn() {
                    self.error = Some(e.to_string());
                }
            }
            Act::Trash => {
                let _ = self.tx.send(Cmd::Trash(m.id));
            }
            Act::Keep => {}
        }
        self.done += 1;
        self.sel = self.sel.min(self.rows.len().saturating_sub(1));
    }

    fn keys(&mut self, ctx: &egui::Context) -> bool {
        let (down, up, trash, open, keep, fetch) = ctx.input(|i| {
            // Read ⌘ off each event, since a quick ⌘R can be released before the frame runs.
            let pressed = |k: Key, cmd: bool, repeats: bool| {
                i.events.iter().any(|e| {
                    matches!(e, egui::Event::Key { key, pressed: true, repeat, modifiers, .. }
                        if *key == k && modifiers.command == cmd && (repeats || !repeat))
                })
            };
            // Moves repeat while held. Actions don't, so a held ↵ opens one tab, not twenty.
            let mv = |k: Key| pressed(k, false, true);
            let once = |k: Key| pressed(k, false, false);
            (
                mv(Key::ArrowDown) || mv(Key::J),
                mv(Key::ArrowUp) || mv(Key::K),
                once(Key::D) || once(Key::Backspace) || once(Key::Delete),
                once(Key::Enter),
                once(Key::Space),
                pressed(Key::R, true, false),
            )
        });
        let last = self.rows.len().saturating_sub(1);
        if down {
            self.sel = (self.sel + 1).min(last);
        }
        if up {
            self.sel = self.sel.saturating_sub(1);
        }
        if trash {
            self.act(self.sel, Act::Trash);
        }
        if open {
            self.act(self.sel, Act::Open);
        }
        if keep {
            self.act(self.sel, Act::Keep);
        }
        if fetch {
            self.fetch_now();
        }
        down || up
    }

    /// Shrink to a floating strip between rounds and grow back when mail lands.
    /// The strip floats because macOS stops painting covered windows, and a
    /// covered strip would miss the delivery. It never takes focus, so typing
    /// elsewhere can't trash mail.
    fn fit(&mut self, ctx: &egui::Context) {
        use egui::{ViewportCommand as V, WindowLevel};
        let (outer, inner, focused) = ctx.input(|i| {
            let v = i.viewport();
            (v.outer_rect, v.inner_rect, v.focused.unwrap_or(true))
        });
        if !focused {
            self.peek = false;
        }
        let small = self.phase == Phase::Ready && self.rows.is_empty() && !self.peek;
        if small == self.small {
            return;
        }
        self.small = small;
        if small {
            self.big_at = outer.zip(inner).map(|(o, i)| Rect::from_min_size(o.min, i.size()));
            ctx.send_viewport_cmd(V::MinInnerSize(SMALL));
            ctx.send_viewport_cmd(V::InnerSize(SMALL));
            ctx.send_viewport_cmd(V::Resizable(false));
            ctx.send_viewport_cmd(V::WindowLevel(WindowLevel::AlwaysOnTop));
            if let Some(at) = self.small_at {
                ctx.send_viewport_cmd(V::OuterPosition(at));
            }
        } else {
            self.small_at = outer.map(|r| r.min);
            ctx.send_viewport_cmd(V::WindowLevel(WindowLevel::Normal));
            ctx.send_viewport_cmd(V::Resizable(true));
            ctx.send_viewport_cmd(V::MinInnerSize(BIG_MIN));
            ctx.send_viewport_cmd(V::InnerSize(self.big_at.map_or(BIG, |r| r.size())));
            if let Some(r) = self.big_at {
                ctx.send_viewport_cmd(V::OuterPosition(r.min));
            }
        }
    }

    /// The small window: drag it anywhere, double-click to open the full one.
    fn strip_small(&mut self, ui: &mut egui::Ui, p: &Palette, full: Rect) {
        let drag = ui.interact(full, ui.scope_id().with("small"), Sense::click_and_drag());
        if drag.drag_started() {
            ui.ctx().send_viewport_cmd(egui::ViewportCommand::StartDrag);
        }
        if drag.double_clicked() {
            self.peek = true;
        }
        let at = Pos2::new(full.left() + 80.0, full.center().y);
        let painter = ui.painter();
        match &self.error {
            Some(e) => {
                text(painter, at, Align2::LEFT_CENTER, "ERROR", mono(11.0), 1.0, p.alarm);
                drag.on_hover_text(e);
            }
            None => {
                let next = self.next.map(|t| t.format("NEXT %H:%M").to_string()).unwrap_or_default();
                text(painter, at, Align2::LEFT_CENTER, next, mono(11.0), 1.0, p.text);
                drag.on_hover_text("Double-click to open Post.");
            }
        }
    }

    fn fetch_now(&mut self) {
        if self.phase == Phase::Ready {
            let _ = self.tx.send(Cmd::FetchNow);
        }
    }

    fn strip(&self, ui: &mut egui::Ui, p: &Palette, full: Rect) {
        let bar = Rect::from_min_size(full.min, Vec2::new(full.width(), STRIP));
        let drag = ui.interact(bar, ui.scope_id().with("titlebar"), Sense::click_and_drag());
        if drag.drag_started() {
            ui.ctx().send_viewport_cmd(egui::ViewportCommand::StartDrag);
        }
        if drag.double_clicked() {
            let max = ui.ctx().input(|i| i.viewport().maximized.unwrap_or(false));
            ui.ctx().send_viewport_cmd(egui::ViewportCommand::Maximized(!max));
        }
        let painter = ui.painter();
        let y = bar.center().y;
        text(painter, Pos2::new(bar.left() + 80.0, y), Align2::LEFT_CENTER, "POST", din(15.0), 3.0, p.text);

        // Status words appear only while they have something to say.
        let mut x = bar.right() - PAD;
        if let Some(e) = &self.error {
            let r = text(painter, Pos2::new(x, y), Align2::RIGHT_CENTER, "ERROR", mono(11.0), 1.0, p.alarm);
            ui.interact(r, ui.scope_id().with("error"), Sense::hover()).on_hover_text(e);
            x = r.left() - 16.0;
        }
        if self.early > 0 {
            let s = format!("EARLY {}", self.early);
            let r = text(painter, Pos2::new(x, y), Align2::RIGHT_CENTER, s, mono(11.0), 1.0, p.alarm);
            ui.interact(r, ui.scope_id().with("early"), Sense::hover())
                .on_hover_text("Rounds you fetched before their time today.");
        }
    }

    /// A centered message: one uppercase line, one sentence under it.
    fn message(&self, ui: &egui::Ui, p: &Palette, area: Rect, head: &str, sentence: &str) {
        let c = area.center() - Vec2::new(0.0, 18.0);
        let painter = ui.painter();
        text(painter, c, Align2::CENTER_BOTTOM, head, mono(15.0), 2.0, p.text);
        text(painter, c + Vec2::new(0.0, 10.0), Align2::CENTER_TOP, sentence, sans(13.0), 0.0, p.dim);
    }

    fn screen(&mut self, ui: &mut egui::Ui, p: &Palette, area: Rect, scroll_to_sel: bool) {
        let next = self.next.map(|t| t.format("%H:%M").to_string()).unwrap_or_else(|| "--:--".into());
        match self.phase {
            Phase::Starting => {}
            Phase::NeedClient => {
                let path = gmail::client_path().display().to_string().replace(&home(), "~");
                self.message(ui, p, area, "ADD A CLIENT FILE", &format!("Save your Google OAuth client as {path}, then reopen Post."));
            }
            Phase::NeedSignIn => {
                self.message(ui, p, area, "SIGN IN", "Post needs Gmail access to list and trash mail.");
                let at = area.center() + Vec2::new(0.0, 46.0);
                if paint::word(ui, p, at, Align2::CENTER_CENTER, "SIGN IN", true).clicked() {
                    let _ = self.tx.send(Cmd::SignIn);
                }
            }
            Phase::SigningIn => {
                self.message(ui, p, area, "FINISH IN YOUR BROWSER", "Post waits five minutes for Google's consent screen.")
            }
            Phase::Ready if self.rows.is_empty() => {
                let head = format!("NEXT DELIVERY {next}");
                let sentence = format!("Close Gmail. Mail arrives every {} minutes.", self.every);
                self.message(ui, p, area, &head, &sentence);
            }
            Phase::Ready => self.list(ui, p, area, scroll_to_sel),
        }
    }

    fn list(&mut self, ui: &mut egui::Ui, p: &Palette, area: Rect, scroll_to_sel: bool) {
        // Title with the round's meter beside it: one lit segment per message handled.
        let title_y = area.top() + 22.0;
        let at = self.delivered.map(|t| t.format("%H:%M").to_string()).unwrap_or_default();
        let r = text(
            ui.painter(),
            Pos2::new(area.left() + PAD, title_y),
            Align2::LEFT_CENTER,
            format!("Delivered {at}"),
            paint::sans_bold(17.0),
            0.0,
            p.text,
        );
        let total = self.done + self.rows.len();
        let shown = total.min(SEGMENTS);
        let lit = if total == 0 { 0 } else { (self.done * shown + total / 2) / total };
        for i in 0..shown {
            let x = r.right() + 14.0 + i as f32 * 5.0;
            let seg = Rect::from_min_size(Pos2::new(x, title_y - 5.0), Vec2::new(3.0, 10.0));
            ui.painter().rect_filled(seg, 0, if i < lit { p.accent_fill } else { p.unlit });
        }
        let count = format!("{} LEFT", self.rows.len());
        text(ui.painter(), Pos2::new(area.right() - PAD, title_y), Align2::RIGHT_CENTER, count, mono(11.0), 1.0, p.dim);

        let rows_rect = Rect::from_min_max(Pos2::new(area.left(), area.top() + 46.0), area.max);
        let mut chosen = None;
        ui.scope_builder(egui::UiBuilder::new().max_rect(rows_rect), |ui| {
            ui.spacing_mut().item_spacing = Vec2::ZERO;
            egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
                for (i, m) in self.rows.iter().enumerate() {
                    let (rect, resp) = ui.allocate_exact_size(Vec2::new(ui.available_width(), ROW), Sense::click());
                    let selected = i == self.sel;
                    if selected && scroll_to_sel {
                        ui.scroll_to_rect(rect, None);
                    }
                    if let Some(a) = row(ui, p, rect, &resp, m, selected) {
                        chosen = Some((i, a));
                    }
                }
            });
        });
        if let Some((i, a)) = chosen {
            self.sel = i;
            self.act(i, a);
        }
    }

    fn footer(&mut self, ui: &mut egui::Ui, p: &Palette, foot: Rect) {
        ui.painter().line_segment(
            [Pos2::new(foot.left(), foot.top() + 0.5), Pos2::new(foot.right(), foot.top() + 0.5)],
            Stroke::new(1.0, p.line),
        );
        let y = foot.top() + 24.0;
        let label_y = y + 14.0;

        // EVERY: the interval as a flat position switch.
        let mut x = foot.left() + PAD;
        for n in schedule::CHOICES {
            let on = n == self.every;
            let color = if on { p.text } else { p.dim };
            let r = text(ui.painter(), Pos2::new(x, y), Align2::LEFT_CENTER, n.to_string(), din(12.0), 1.2, color);
            let resp = ui
                .interact(r.expand(4.0), ui.scope_id().with(("every", n)), Sense::click())
                .on_hover_cursor(egui::CursorIcon::PointingHand);
            if resp.clicked() && !on {
                let _ = self.tx.send(Cmd::Every(n));
                self.every = n;
            }
            x = r.right() + 16.0;
        }
        let left = foot.left() + PAD;
        text(ui.painter(), Pos2::new(left, label_y), Align2::LEFT_TOP, "EVERY MIN", din(10.0), 1.2, p.dim);

        // Help for the keys, between the switch and the button, when there is room.
        if self.phase == Phase::Ready && !self.rows.is_empty() && foot.width() > 520.0 {
            let hint = "\u{21b5} OPEN   D TRASH   SPACE KEEP";
            text(ui.painter(), Pos2::new(foot.center().x + 10.0, y), Align2::CENTER_CENTER, hint, mono(10.5), 0.6, p.faint);
        }

        let right = foot.right() - PAD;
        let enabled = self.phase == Phase::Ready;
        let resp = paint::word_enabled(ui, p, Pos2::new(right, y), Align2::RIGHT_CENTER, "FETCH NOW", false, enabled)
            .on_hover_text("Pull the next round early. Post counts each one.");
        if resp.clicked() {
            self.fetch_now();
        }
        text(ui.painter(), Pos2::new(right, label_y), Align2::RIGHT_TOP, "\u{2318}R", din(10.0), 1.2, p.dim);
    }
}

/// One message: sender, subject, time. Hovered or selected rows trade the
/// time for KEEP and TRASH. A click anywhere else opens it in Gmail.
fn row(ui: &egui::Ui, p: &Palette, rect: Rect, resp: &egui::Response, m: &Mail, selected: bool) -> Option<Act> {
    let painter = ui.painter();
    if selected {
        painter.rect_filled(rect, 0, p.selection);
    } else if resp.hovered() {
        painter.rect_filled(rect, 0, p.highlight);
    }
    painter.line_segment(
        [Pos2::new(rect.left() + PAD, rect.bottom() - 0.5), Pos2::new(rect.right() - PAD, rect.bottom() - 0.5)],
        Stroke::new(1.0, p.line),
    );
    let y = rect.center().y;
    let left = rect.left() + PAD;
    let right = rect.right() - PAD;
    let from_w = (rect.width() * 0.3).clamp(110.0, 190.0);
    let actions = selected || resp.hovered();
    let tail = if actions { 108.0 } else { 52.0 };

    text_clipped(painter, Pos2::new(left, y), &m.from, sans(14.0), p.text, from_w - 12.0);
    let subject = if m.subject.is_empty() { "(no subject)" } else { &m.subject };
    text_clipped(painter, Pos2::new(left + from_w, y), subject, sans(14.0), p.dim, right - tail - left - from_w);

    let mut act = None;
    if actions {
        let t = paint::word(ui, p, Pos2::new(right, y), Align2::RIGHT_CENTER, "TRASH", false);
        let k = paint::word(ui, p, Pos2::new(t.rect.left() - 14.0, y), Align2::RIGHT_CENTER, "KEEP", false);
        if t.clicked() {
            act = Some(Act::Trash);
        } else if k.clicked() {
            act = Some(Act::Keep);
        }
    } else {
        text(painter, Pos2::new(right, y), Align2::RIGHT_CENTER, when(m.at), mono(11.0), 0.0, p.dim);
    }
    if act.is_none() && resp.clicked() {
        act = Some(Act::Open);
    }
    resp.clone().on_hover_cursor(egui::CursorIcon::PointingHand);
    act
}

/// Today's mail shows its time; older mail its weekday.
fn when(epoch: i64) -> String {
    let Some(t) = Local.timestamp_opt(epoch, 0).single() else { return String::new() };
    if t.date_naive() == Local::now().date_naive() {
        t.format("%H:%M").to_string()
    } else {
        t.format("%a").to_string()
    }
}

fn home() -> String {
    std::env::var("HOME").unwrap_or_default()
}

impl eframe::App for App {
    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        let ctx = ui.ctx().clone();
        let p = palette(&ctx);
        if ctx.input(|i| i.modifiers.command && i.key_pressed(Key::W)) {
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
        }
        self.drain();
        let moved = if self.phase == Phase::Ready { self.keys(&ctx) } else { false };

        self.fit(&ctx);

        let full = ui.max_rect();
        ui.painter().rect_filled(full, 0, p.screen);
        if self.small {
            self.strip_small(ui, p, full);
            return;
        }
        self.strip(ui, p, full);
        let area = Rect::from_min_max(Pos2::new(full.left(), full.top() + STRIP), Pos2::new(full.right(), full.bottom() - FOOT));
        self.screen(ui, p, area, moved);
        let foot = Rect::from_min_max(Pos2::new(full.left(), full.bottom() - FOOT), full.max);
        self.footer(ui, p, foot);
    }
}
