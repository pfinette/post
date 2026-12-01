# Post

![Post halfway through a round of mail](assets/screenshot.png)

Post is a small macOS app that delivers your Gmail on a schedule. Once an hour (or every 90 or 120 minutes) it fetches the unread mail in your inbox and shows each message's sender and subject. You trash it, open it in Gmail, or keep it unread for later. Between rounds Post is a small yellow posthorn button in a corner of your screen, and nothing else.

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

Post asks for one scope, `gmail.modify`, which covers reading headers and moving mail to Trash. It never deletes mail permanently.

## Use

A round lists unread mail that reached your inbox since the last round, newest first. Mail your Gmail filters move out of the inbox never shows up.

| Input | Action |
|---|---|
| Click a row, or ↵ | Open the thread in Gmail |
| TRASH, D or ⌫ | Move to Trash (Gmail keeps it 30 days) |
| KEEP or Space | Leave it unread in the inbox for later |
| ↑ / ↓, J / K | Move the selection |
| FETCH NOW, ⌘R | Fetch a round early |
| 60 / 90 / 120 | Minutes between rounds |
| Close the window | Keep what is left and go back to the button |

- Rounds land on a fixed grid from midnight. Every 60 means on the hour, and every 120 means even hours.
- An amber meter beside the title fills as you work through the round.
- FETCH NOW works, but Post counts it. The title bar shows EARLY and the count for the rest of the day.
- Between rounds the button's ring fills as the next round nears. Click it to open the window, and drag it wherever you like. The window and the button each remember where you put them.
- When a round brings mail, the window opens without taking keyboard focus, so typing in another app can't trash anything.
- A round looks 10 minutes past the previous one, because Gmail's search can lag a few seconds behind delivery. Mail the previous round already listed is skipped.

## Privacy

Post talks only to Google. There is no server and no analytics. Your refresh token lives in the macOS Keychain. Post's state, including the round on screen, lives in `~/.config/post/state.json`.

## Build from source

Needs the Xcode command-line tools (`xcode-select --install`) with Swift 6.

```sh
git clone https://github.com/pfinette/post.git
cd post
./install.sh --build-only   # builds .build/bundle.noindex/Post.app
./install.sh                # also copies it to /Applications/Werkzeuge
```

`APPS_DIR=/Applications ./install.sh` installs somewhere else. `swift test` runs the schedule, header-parsing, window-swap and state-file tests.

`POST_DEMO=1 swift run` runs on canned mail with no network and no saved state. `POST_DEMO=empty` shows the button. `POST_APPEARANCE=light` or `dark` pins the theme.

## Layout

| Path | Contents |
|---|---|
| `Sources/Post/main.swift` | App delegate, window, button panel, menu, keys |
| `Sources/Post/Carrier.swift` | Schedule timer, rounds, state file |
| `Sources/Post/Gmail.swift` | OAuth (loopback and PKCE), Keychain, Gmail API |
| `Sources/Post/Schedule.swift` | Delivery slots on the wall clock |
| `Sources/Post/Views.swift` | The window and the floating button |
| `Sources/Post/Theme.swift` | Colors, type and word controls |
| `assets/icon.swift` | Renders `assets/icon.png` from `assets/posthorn.svg` |
| `install.sh` | Builds, signs and installs the .app, or zips it for a release |

## Credits

The posthorn is the logo of the former Deutsche Bundespost, from [Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Posthorn_Logo_Dt_Bundespost.svg). As an official work of a German public body it is in the public domain under § 5 of the German copyright act. Its yellow is RAL 1032, the Bundespost color. Post is not affiliated with Deutsche Post or any postal service.

## License

Post is under the [MIT License](LICENSE). It is provided AS IS, without warranty of any kind. The author accepts no liability for any damage from using it. Post has no dependencies beyond Apple's frameworks.
