// The mail carrier. One background thread owns the Gmail connection and the
// schedule, so deliveries happen on time even while macOS stops painting a
// covered window. The UI sends commands and draws the events that come back.

use crate::gmail::{self, Fail, Gmail, Mail};
use crate::schedule;
use chrono::{Local, NaiveDateTime, TimeZone};
use eframe::egui;
use serde::{Deserialize, Serialize};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError, Sender};
use std::time::Duration;

const TICK: Duration = Duration::from_secs(30);

pub enum Cmd {
    SignIn,
    FetchNow,
    Trash(String),
    Every(u32),
}

pub enum Event {
    NeedClient,
    NeedSignIn,
    SigningIn,
    /// Signed in. `email` stays empty until the first round reads the profile.
    Ready { email: String },
    Delivered { at: NaiveDateTime, mail: Vec<Mail> },
    Plan { every: u32, next: NaiveDateTime, early: u32 },
    Error(String),
}

/// What survives a restart, in ~/.config/post/state.json.
#[derive(Serialize, Deserialize)]
struct State {
    /// The last delivery, in epoch seconds. The next one asks for mail after it.
    last: i64,
    every: u32,
    early_day: String,
    early: u32,
}

impl State {
    fn load(demo: bool) -> State {
        let saved = (!demo)
            .then(|| std::fs::read(path()).ok())
            .flatten()
            .and_then(|b| serde_json::from_slice::<State>(&b).ok());
        saved.unwrap_or_else(|| State {
            last: Local::now().timestamp() - 60 * 60,
            every: 60,
            early_day: String::new(),
            early: 0,
        })
    }

    fn save(&self, demo: bool) {
        if demo {
            return;
        }
        let _ = std::fs::create_dir_all(gmail::config_dir());
        if let Ok(json) = serde_json::to_vec_pretty(self) {
            let _ = std::fs::write(path(), json);
        }
    }

    fn early_today(&self) -> u32 {
        if self.early_day == today() { self.early } else { 0 }
    }
}

fn path() -> std::path::PathBuf {
    gmail::config_dir().join("state.json")
}

fn today() -> String {
    Local::now().format("%Y-%m-%d").to_string()
}

fn local(epoch: i64) -> NaiveDateTime {
    Local.timestamp_opt(epoch, 0).single().unwrap_or_else(Local::now).naive_local()
}

/// Real Gmail, or canned mail for screenshots and trying the UI (`POST_DEMO=1`).
enum Source {
    Gmail(Gmail),
    Demo,
}

impl Source {
    fn fetch(&mut self, after: i64, before: i64) -> Result<Vec<Mail>, Fail> {
        match self {
            Source::Gmail(g) => g.unread_between(after, before),
            Source::Demo => Ok(demo_mail()),
        }
    }

    fn trash(&mut self, id: &str) -> Result<(), Fail> {
        match self {
            Source::Gmail(g) => g.trash(id),
            Source::Demo => Ok(()),
        }
    }
}

pub fn spawn(ctx: egui::Context, demo: bool) -> (Sender<Cmd>, Receiver<Event>) {
    let (cmd_tx, cmd_rx) = channel();
    let (ev_tx, ev_rx) = channel();
    std::thread::spawn(move || run(cmd_rx, Out { tx: ev_tx, ctx }, demo));
    (cmd_tx, ev_rx)
}

struct Out {
    tx: Sender<Event>,
    ctx: egui::Context,
}

impl Out {
    fn send(&self, e: Event) {
        let _ = self.tx.send(e);
        self.ctx.request_repaint();
    }
}

fn run(rx: Receiver<Cmd>, out: Out, demo: bool) {
    let mut st = State::load(demo);
    let mut src = if demo {
        out.send(Event::Ready { email: "demo@example.com".into() });
        Some(Source::Demo)
    } else {
        connect(&out, false)
    };
    plan(&out, &st);

    loop {
        if src.is_some() && schedule::due(local(st.last), Local::now().naive_local(), st.every) {
            deliver(&out, &mut st, &mut src, demo);
        }
        match rx.recv_timeout(TICK) {
            Ok(Cmd::SignIn) => src = connect(&out, true),
            Ok(Cmd::FetchNow) => {
                st.early = st.early_today() + 1;
                st.early_day = today();
                deliver(&out, &mut st, &mut src, demo);
            }
            Ok(Cmd::Trash(id)) => {
                if let Some(s) = src.as_mut() {
                    if let Err(e) = s.trash(&id) {
                        fail(&out, &mut src, e);
                    }
                }
            }
            Ok(Cmd::Every(n)) => {
                st.every = n;
                st.save(demo);
                plan(&out, &st);
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return,
        }
    }
}

/// Use the stored sign-in, or run the browser flow when `interactive`.
fn connect(out: &Out, interactive: bool) -> Option<Source> {
    let Some(client) = gmail::load_client() else {
        out.send(Event::NeedClient);
        return None;
    };
    let result = if interactive {
        out.send(Event::SigningIn);
        Gmail::sign_in(client)
    } else {
        Gmail::stored(client)
    };
    match result {
        Ok(g) => {
            out.send(Event::Ready { email: String::new() });
            Some(Source::Gmail(g))
        }
        Err(Fail::Auth) => {
            out.send(Event::NeedSignIn);
            None
        }
        Err(Fail::Other(e)) => {
            out.send(Event::NeedSignIn);
            out.send(Event::Error(e));
            None
        }
    }
}

fn deliver(out: &Out, st: &mut State, src: &mut Option<Source>, demo: bool) {
    let Some(s) = src.as_mut() else { return };
    // Rounds are [last, now), so mail that lands mid-fetch comes once, next round.
    let now = Local::now().timestamp();
    match s.fetch(st.last, now) {
        Ok(mail) => {
            if let Source::Gmail(g) = s {
                out.send(Event::Ready { email: g.email.clone() });
            }
            st.last = now;
            st.save(demo);
            out.send(Event::Delivered { at: local(now), mail });
            plan(out, st);
        }
        Err(e) => fail(out, src, e),
    }
}

fn fail(out: &Out, src: &mut Option<Source>, e: Fail) {
    match e {
        Fail::Auth => {
            gmail::sign_out();
            *src = None;
            out.send(Event::NeedSignIn);
        }
        Fail::Other(e) => out.send(Event::Error(e)),
    }
}

fn plan(out: &Out, st: &State) {
    out.send(Event::Plan {
        every: st.every,
        next: schedule::next_slot(local(st.last), st.every),
        early: st.early_today(),
    });
}

fn demo_mail() -> Vec<Mail> {
    let now = Local::now().timestamp();
    [
        ("Lena Hoffmann", "Re: ESADE masterclass dates for March"),
        ("Substack", "Your weekly stats for radical Briefing"),
        ("United Airlines", "Your trip to SFO is coming up"),
        ("Marc Schröder", "Quick question about the OUTLEARN foreword"),
        ("Google Calendar", "Updated invitation: Board prep @ Tue 10am"),
        ("Patagonia", "The Black Friday sale ends tonight"),
        ("Berkeley Haas", "Speaker logistics and parking"),
    ]
    .iter()
    .enumerate()
    .map(|(i, (from, subject))| Mail {
        id: format!("demo-{now}-{i}"),
        thread: format!("demo-{i}"),
        from: from.to_string(),
        subject: subject.to_string(),
        at: now - 240 * i as i64,
    })
    .collect()
}
