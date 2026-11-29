# Post

Gmail delivered on a schedule. Post shows unread inbox mail once an interval (60, 90 or 120 minutes, on a grid from midnight) and nothing in between. Each message gets trashed, opened in Gmail, or kept unread in the inbox. Mail your Gmail filters move out of the inbox never shows up.

Between rounds Post shrinks to a small floating strip that shows the next delivery time. Drag it to a corner. It grows back to its full size and spot when a round brings mail, and shrinks again once the list is empty. Double-click the strip to open the full window. It closes again when you click away.

## Setup

1. In Google Cloud Console, pick or create a project in the rdcl.is Workspace.
2. Enable the Gmail API.
3. OAuth consent screen: user type **Internal**. Internal apps skip Google's verification for the restricted `gmail.modify` scope.
4. Credentials → Create OAuth client ID → **Desktop app**. Download the JSON.
5. Save it as `~/.config/post/client.json`.
6. `./install.sh`, open Post, press SIGN IN.

The refresh token lives in the Keychain (service `local.post`). State lives in `~/.config/post/state.json`.

## Keys

| Key | Action |
|---|---|
| `↵` or click | Open in Gmail |
| `D`, `⌫` | Trash |
| `Space` | Keep, unread, in the inbox |
| `J` `K`, arrows | Move |
| `⌘R` | Fetch now, counted as EARLY |

## Development

- `swift test` covers the schedule, header parsing and the window sizes.
- `POST_DEMO=1 swift run` runs on canned mail with no network and no saved state. `POST_DEMO=empty` shows the strip.
