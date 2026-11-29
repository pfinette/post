# CLAUDE.md — Post

SwiftUI app, no dependencies. See README.md for setup and keys.

## Layout

- `Sources/Post/main.swift` — app delegate, window, menu, triage keys, `Keeper` (the two window sizes)
- `Sources/Post/Carrier.swift` — schedule timer, rounds, state file, demo mail
- `Sources/Post/Gmail.swift` — OAuth (loopback + PKCE), Keychain, list, metadata, trash
- `Sources/Post/Schedule.swift` — delivery slots on the wall clock
- `Sources/Post/Views.swift` — SwiftUI screen, rows, footer, strip
- `Sources/Post/Theme.swift` — Doit's flat-form tokens with an amber accent, word controls
- `Tests/` — schedule, header parsing, window sizes
- `assets/icon.py` — draws `assets/icon.png`

## Rules

- The hardware-ui skill's flat form applies. Amber means mail handled this round and nothing else.
- Between rounds the window is a strip with the next delivery time and no counts. Showing a count invites checking.
- The strip floats so it stays in sight in its corner. It never takes focus, so typing elsewhere can't trigger triage keys.
- `~/.config/post/state.json` and the Keychain item `local.post` / `gmail-refresh-token` keep their shapes. Changing either signs Pascal out or resets his schedule.
- Test UI changes with `POST_DEMO=1` (canned mail) or `POST_DEMO=empty` (the strip) only. `POST_APPEARANCE=light|dark` pins the theme.
