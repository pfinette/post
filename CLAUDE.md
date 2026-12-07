# CLAUDE.md — Post

SwiftUI app, no dependencies. See README.md for setup and keys.

## Layout

- `Sources/Post/main.swift` — app delegate, windows (main, New mail, button panel), menu, keys, `Keeper` (swaps the window and the button)
- `Sources/Post/Carrier.swift` — schedule timer, rounds, state file, reader and draft state, sending, demo mail
- `Sources/Post/Gmail.swift` — OAuth (loopback + PKCE), Keychain, list, full read, still-unread check, trash, send, mark read
- `Sources/Post/Letter.swift` — full messages from Gmail's JSON, address parsing, reply all, not-me list
- `Sources/Post/Outgoing.swift` — markdown to HTML, sign-off, header encoding, MIME, ⌘B/⌘I/⌘K marks
- `Sources/Post/Composer.swift` — `Draft`, the composer and the To field with suggestions from Contacts and Sent
- `Sources/Post/Book.swift` — Contacts, read into memory
- `Sources/Post/Recipients.swift` — the recipient index from Sent: full scan with checkpoint, history sync, ranking, merge with Contacts
- `Sources/Post/Schedule.swift` — delivery slots on the wall clock
- `Sources/Post/Views.swift` — list, reader, HTML mail view, footer, floating button (a tab on the right edge) with its pen tab
- `Sources/Post/Theme.swift` — paper and ink tokens, IBM Plex Sans, keycap hints, Send key
- `Tests/` — schedule, parsing, reply all, MIME and markdown, window and button swap, row pruning, recipient index (against a fake Gmail)
- `assets/posthorn.svg` — the Deutsche Bundespost posthorn (public domain). The button draws it directly
- `assets/icon.swift` — renders `icon.png` from the SVG: `swift assets/icon.swift assets/posthorn.svg assets/icon.png`

## Rules

- Paper and ink in IBM Plex Sans, sentence case, no tracked capitals. Bundespost yellow (RAL 1032 `#DDB20F`, ink `#231F20`) appears on exactly two things: the posthorn tab with its pen tab, and the Send key. Pascal approved leaving the hardware-ui look for this app.
- Between rounds only the button shows, with no counts. Showing a count invites checking.
- The button is a non-activating panel, so it never takes focus. A round that brings mail shows the window without focus too, so typing elsewhere can't trigger triage keys. Hover comes from `HoverHost`'s own tracking area, because SwiftUI hover needs a key window.
- Every launch centers the window and puts the button on the right edge of the main screen, 18 pt above the bottom. Dragging slides it along the right edge of whichever screen the pointer is on. Nothing about positions is saved.
- `applicationShouldTerminateAfterLastWindowClosed` stays false. Hiding the window for the button would otherwise quit the app.
- `~/.config/post/state.json` and the Keychain item `local.post` / `gmail-refresh-token` keep their shapes. New state fields must be optional (`SavedTests` checks an old file still loads). Changing either signs Pascal out or resets his schedule.
- Message bodies and contacts never touch disk. `letters` lives in memory and drops a body when its row leaves.
- The recipient index is the one exception. `~/.config/post/recipients.json` holds address, name, send count and last date for everyone in Sent, plus the scan's checkpoint. Deleting it makes Post rescan.
- The first scan reads about 29,000 Sent messages one at a time, which takes about an hour. Keep it sequential and paced: Gmail answers 403 rateLimitExceeded when reads come too fast, and `patiently` honors Retry-After. Later syncs read only Gmail's history since the last one.
- Suggestions leave out the account and `not-me.txt`.
- Every 30-second tick between rounds asks Gmail which rows on screen are still unread in the inbox and drops the rest, so mail handled in Gmail leaves Post. The mail open in the reader stays until you leave it.
- Rounds overlap the last one by 10 minutes, because Gmail's search lags delivery. `seen` holds the last round's listed ids so the overlap never shows mail twice. `rows` keeps the round on screen across a quit.
- In a draft only esc, ⌘↵ and ⌘B/⌘I/⌘K belong to Post; every other key is typing. The key monitor in `main.swift` decides this, so check it when adding a key.
- Outgoing HTML carries no font, size or color. Every mail ends with exactly one empty line, then the lines of `~/.config/post/signature.txt`, read when a draft opens. No file, no sign-off.
- Sending is optimistic. A refused send comes back in the New mail window with its text.
- Test UI changes with `POST_DEMO=1` (canned mail), `empty` (the button), `pen` (the button with its pen tab), `signin`, `read`, `html`, `reply` or `compose` only. Demo sends print the MIME. `POST_APPEARANCE=light|dark` pins the theme. Don't put real addresses in tests or demo data.
