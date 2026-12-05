# Post

![Post halfway through a round of mail](assets/screenshot.png)

Post is a small macOS app that delivers your Gmail on a schedule. Once an hour (or every 90 or 120 minutes) it fetches the unread mail in your inbox and shows each message's sender and subject. You read it right in Post, reply to all, trash it, open it in Gmail, or keep it unread for later. A pen beside the posthorn writes new mail at any time. Between rounds Post is a small yellow posthorn button in a corner of your screen, and nothing else.

<img src="assets/button.png" width="86" alt="The floating posthorn button between rounds">

## Why

I have a bad email habit. My Gmail tab sits open all day, and I check it far more often than any inbox deserves. The standard advice – do email a few times a day – never stuck, because the tab is always one click away. Post moves my inbox out of reach. It fetches new mail once an hour (or every 90 or 120 minutes), shows me sender and subject so I can trash, open or keep each message in seconds, and the rest of the time it's a small yellow posthorn in the corner of my screen.

## Install

Requirements:

- macOS 15 Sequoia or later, on Apple Silicon or Intel.
- A Gmail or Google Workspace account, and your own Google OAuth client (see Setup). Post has no server, so there is no shared client to sign in through.

Steps:

1. Download `Post-<version>.zip` from [GitHub Releases](https://github.com/pfinette/post/releases).
2. Unzip it and move `Post.app` to `/Applications`.
3. Open it once as described below.

The app is not signed with an Apple Developer ID or notarized, so macOS blocks it the first time. On macOS 15 Sequoia and later, right-click → Open no longer bypasses this. Use one of these instead:

- **System Settings.** Open the app once and dismiss the warning. Go to System Settings → Privacy & Security, scroll to the Security section, and click **Open Anyway** next to Post. Confirm with your password.
- **Terminal.** Remove the quarantine flag that macOS added when you downloaded the zip:

  ```sh
  xattr -dr com.apple.quarantine /Applications/Post.app
  ```

Either step is needed only once. Building from source avoids it entirely.

## Setup

Post reads and trashes mail through the Gmail API, which needs an OAuth client in a Google Cloud project you own.

1. In [Google Cloud Console](https://console.cloud.google.com/), create a project.
2. Enable the **Gmail API** for it.
3. Set up the OAuth consent screen:
   - **Google Workspace:** choose user type **Internal**. Internal apps need no review from Google.
   - **Personal Gmail:** choose **External**, leave it in **Testing**, and add your own address as a test user. Google warns that the app is unverified when you sign in; continue past it, since the app is yours. Google expires sign-ins for apps in Testing after 7 days, so Post will ask you to sign in again once a week.
4. Under Credentials, create an **OAuth client ID** of type **Desktop app** and download its JSON file.
5. Save the file as `~/.config/post/client.json`.
6. Open Post and click **Sign in**. Google's consent screen opens in your browser.

Post asks for one scope, `gmail.modify`, which covers reading mail, sending, marking a replied message read, and moving mail to Trash. It never deletes mail permanently.

## Use

A round lists unread mail that reached your inbox since the last round, newest first. Mail your Gmail filters move out of the inbox never shows up.

| Input | Action |
|---|---|
| ↵, or click a row | Read the message in Post |
| esc | Back to the list |
| R (reading) | Reply all |
| G | Open the thread in Gmail |
| D or ⌫ | Move to Trash (Gmail keeps it 30 days) |
| Space | Leave it unread in the inbox for later |
| ↑ / ↓, J / K | Move to the next or previous message |
| ⌘R | Fetch a round early |
| ⌘N, or the pen beside the posthorn | New mail |
| Post › Deliver Every | Minutes between rounds: 60, 90 or 120 |
| Close the window | Keep what is left and go back to the button |

Writing:

| Input | Action |
|---|---|
| ⌘↵ | Send |
| ⌘B, ⌘I, ⌘K | Bold, italic, link around the selection |
| `- ` at the start of a line | A bullet list |
| esc | Close; with text typed, press it twice to discard |
| ↑ / ↓ then ↵ or tab in To or Cc | Pick an address from Contacts |

- Rounds land on a fixed grid from midnight. Every 60 means on the hour, and every 120 means even hours.
- Each round reads the mail in full, so opening a message is instant. Bodies stay in memory and are never saved.
- Plain-text mail shows in IBM Plex Sans if it's installed. HTML mail shows with scripts off and remote images blocked, so tracking pixels never load. Links open in your browser.
- Reply all writes to the sender (or Reply-To), To and Cc, minus you. List other addresses of yours, one per line, in `~/.config/post/not-me.txt`.
- Every mail ends with one empty line, then the sign-off. The sent HTML sets no font, size or color, so it reads in the recipient's own defaults.
- Sending is instant on screen. If Gmail refuses a message, it comes back in a New mail window with the error. A sent reply marks the original read and leaves it in the inbox.
- Fetch now works, but Post counts it. The title bar shows Early and the count for the rest of the day.
- Between rounds the button's ring fills as the next round nears. Click it to open the window, and drag it wherever you like. Each launch puts the window in the middle of the screen and the button below the Apple menu.
- When a round brings mail, the window opens without taking keyboard focus, so typing in another app can't trash anything.
- A round looks 10 minutes past the previous one, because Gmail's search can lag a few seconds behind delivery. Mail the previous round already listed is skipped.

## Privacy

Post talks only to Google. There is no server and no analytics. Your refresh token lives in the macOS Keychain. Post's state, including the senders and subjects on screen, lives in `~/.config/post/state.json`. Message bodies and your contacts stay in memory.

## Build from source

Needs the Xcode command-line tools (`xcode-select --install`) with Swift 6.

```sh
git clone https://github.com/pfinette/post.git
cd post
./install.sh --build-only   # builds .build/bundle.noindex/Post.app
./install.sh                # also copies it to /Applications/Werkzeuge
```

`APPS_DIR=/Applications ./install.sh` installs somewhere else. `swift test` runs the schedule, parsing, reply-all, MIME, window-swap and state-file tests.

`POST_DEMO=1 swift run` runs on canned mail with no network and no saved state. `POST_DEMO=empty` shows the button. `POST_DEMO=read`, `html`, `reply` and `compose` open those screens. Demo sends print the message instead of sending it. `POST_APPEARANCE=light` or `dark` pins the theme.

## Layout

| Path | Contents |
|---|---|
| `Sources/Post/main.swift` | App delegate, window, button panel, menu, keys |
| `Sources/Post/Carrier.swift` | Schedule timer, rounds, state file, reading, sending |
| `Sources/Post/Letter.swift` | Full messages, address parsing, reply all |
| `Sources/Post/Outgoing.swift` | Markdown to HTML, sign-off, MIME |
| `Sources/Post/Composer.swift` | Drafts, the composer and the To field |
| `Sources/Post/Book.swift` | Contacts for suggestions |
| `Sources/Post/Gmail.swift` | OAuth (loopback and PKCE), Keychain, Gmail API |
| `Sources/Post/Schedule.swift` | Delivery slots on the wall clock |
| `Sources/Post/Views.swift` | List, reader, footer and the floating button |
| `Sources/Post/Theme.swift` | Colors, type and keys |
| `assets/icon.swift` | Renders `assets/icon.png` from `assets/posthorn.svg` |
| `install.sh` | Builds, signs and installs the .app, or zips it for a release |

## Credits

The posthorn is the logo of the former Deutsche Bundespost, from [Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Posthorn_Logo_Dt_Bundespost.svg). As an official work of a German public body it is in the public domain under § 5 of the German copyright act. Its yellow is RAL 1032, the Bundespost color. Post is not affiliated with Deutsche Post or any postal service.

Post's typeface is [IBM Plex Sans](https://github.com/IBM/plex), © IBM Corp., bundled under the SIL Open Font License 1.1 (`assets/fonts/OFL.txt`).

## License

Post is under the [MIT License](LICENSE). It is provided AS IS, without warranty of any kind. The author accepts no liability for any damage from using it. Post has no dependencies beyond Apple's frameworks.
