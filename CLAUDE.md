# CLAUDE.md — Post

SwiftUI app, no dependencies. See README.md for setup and keys.

## Layout

- `Sources/Post/main.swift` — app delegate, window, menu, triage keys, `Keeper` (swaps the window and the button)
- `Sources/Post/Carrier.swift` — schedule timer, rounds, state file, demo mail
- `Sources/Post/Gmail.swift` — OAuth (loopback + PKCE), Keychain, list, metadata, still-unread check, trash
- `Sources/Post/Schedule.swift` — delivery slots on the wall clock
- `Sources/Post/Views.swift` — SwiftUI screen, rows, footer, floating button
- `Sources/Post/Theme.swift` — Doit's flat-form tokens with an amber accent, word controls
- `Tests/` — schedule, header parsing, window and button swap, row pruning
- `assets/posthorn.svg` — the Deutsche Bundespost posthorn (public domain). The button draws it directly
- `assets/icon.swift` — renders `icon.png` from the SVG: `swift assets/icon.swift assets/posthorn.svg assets/icon.png`

## Rules

- The hardware-ui skill's flat form applies. Amber means mail handled this round and nothing else. The app icon and the floating button use the original Bundespost posthorn in its own colors: black `#231F20` on RAL 1032 broom yellow `#DDB20F`, in both themes.
- Between rounds only the button shows, with no counts. Showing a count invites checking.
- The button is a non-activating panel, so it never takes focus. A round that brings mail shows the window without focus too, so typing elsewhere can't trigger triage keys.
- `applicationShouldTerminateAfterLastWindowClosed` stays false. Hiding the window for the button would otherwise quit the app.
- `~/.config/post/state.json` and the Keychain item `local.post` / `gmail-refresh-token` keep their shapes. New state fields must be optional (`SavedTests` checks an old file still loads). Changing either signs Pascal out or resets his schedule.
- Rounds overlap the last one by 10 minutes, because Gmail's search lags delivery. `seen` holds the last round's listed ids so the overlap never shows mail twice. `rows` keeps the round on screen across a quit.
- Keys are keycaps. Only the sign-in key is lit (amber fill, ink legend, since white fails on amber). Fetch now stays plain because early fetches are what Post discourages. The interval is a position switch.
- Test UI changes with `POST_DEMO=1` (canned mail), `POST_DEMO=empty` (the button) or `POST_DEMO=signin` (the sign-in screen) only. `POST_APPEARANCE=light|dark` pins the theme.
