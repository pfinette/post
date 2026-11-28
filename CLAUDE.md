# CLAUDE.md — Post

Rust + egui app. See README.md for setup and keys.

## Layout

- `src/main.rs` — app state, keys, screen, rows, footer
- `src/worker.rs` — background thread: schedule, Gmail calls, state file, demo source
- `src/gmail.rs` — OAuth (loopback + PKCE), list, metadata, trash
- `src/schedule.rs` — delivery slots, tested
- `src/paint.rs` — Doit's flat-form tokens with an amber accent, fonts, word buttons
- `assets/icon.py` — draws `assets/icon.png`

## Rules

- The hardware-ui skill's flat form applies. Amber means mail handled this round and nothing else.
- Between rounds the screen shows the next delivery time and no counts. Showing a count invites checking.
- The worker owns the schedule, because macOS stops egui frames for covered windows.
- The small strip floats on top for the same reason, so it can grow when mail lands. It never takes focus, so typing elsewhere can't trigger triage keys.
- Test UI changes with `POST_DEMO=1` only.
