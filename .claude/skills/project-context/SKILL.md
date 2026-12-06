---
name: project-context
description: "Shannon's architecture: what it is, how the Android app, the Mac bridge and cmux talk, how each screen gets its data, and where the code for each part lives. Use when planning a feature, finding where something is implemented, or explaining how Shannon works. Working rules and checks are in CLAUDE.md; the reasons behind decisions are in docs/adr/."
---
# Shannon: how it works

Shannon is Claude Code on an Android phone, built around
cmux (a macOS terminal app with workspaces, tabs and a
control socket). It is unofficial, MIT, a public repo, and sold on Google
Play. There are three parts:

```
Android app (Flutter)  ──HTTP over Tailscale──▶  bridge (Node, on the Mac)  ──unix socket──▶  cmux
   app/                     bearer token, tailnet only          bridge/                    JSON lines
```

- **The app** (`app/`, Android only) shows the user's cmux workspaces and
  tabs, laid out for the phone, and sends input back.
- **The bridge** (`bridge/`) runs on the Mac as a LaunchAgent installed by
  `shannon-bridge setup` (Homebrew). It serves a small HTTP API on the
  Mac's Tailscale address and forwards an allowlisted slice of the cmux
  socket. It also reads a few things cmux doesn't serve: Claude Code
  transcripts, the Mac's accent colors, Markdown files open in tabs.
- **cmux** is the source of truth for workspaces, tabs, terminal contents,
  notifications and the terminal theme.

## How each screen gets its data

| What | App | Bridge | Source |
| --- | --- | --- | --- |
| Workspaces, sidebar, statuses, notifications | `AppState` polls every 2 s | `GET /state` | `mobile.workspace.list`, `extension.sidebar.snapshot`, `notification.list`, text command `list_status` |
| Live events (notifications, theme) | `AppState` and `NotifyService` (foreground service) | `GET /events` (SSE) | cmux event subscription |
| Terminal tab | `TerminalTab` polls every 500 ms while visible | `POST /rpc` `terminal.replay` | the terminal grid and theme |
| Claude Code tab as a chat | `ChatView` | `GET /transcript` | `~/.claude/projects/**.jsonl`, found via `~/.cmuxterm/claude-hook-sessions.json` |
| Typing, keys, pasting | `InputBar` | `POST /rpc` `surface.send_text`, `surface.send_key`, `terminal.paste` | |
| `/` and `@` pickers | `InputBar` + `composer.dart` | `GET /complete` | skills, commands, plugins; `git ls-files` in the session's folder |
| Photo and file attachments | `InputBar` | `POST /upload`, `/upload/delete`, `GET /upload/file` | `~/.local/share/shannon/uploads` |
| Markdown tab | `MarkdownTab` | `GET /markdown` | the file open in the tab |
| Browser tab | `BrowserTab` | `POST /phone-browser/*` | a headless, phone-sized Chrome copy run by the bridge (`phone-browser.mjs`) |
| Other tabs (diff, preview…) | `SnapshotTab` | `POST /window/shot` | a screenshot of the cmux window |
| Theme and highlight colors | `ThemeController` (`theme.dart`) | `/state`, `/theme` | cmux terminal theme, cmux sidebar colors, macOS accent |

A terminal is never resized from the phone: it is re-wrapped on the phone
(`views/rewrap.dart`) unless the user turns on **Fit to phone** for that tab
(see ADR-0002).

## Where the code is

**App** (`app/lib/`)

- `main.dart`: app root, `MaterialApp`, wraps everything in
  `LegacyMaterialBridge`.
- `app_state.dart`: connection, the latest cmux snapshot, selection,
  polling and the event stream. `AppStateScope.of(context)`.
- `api/`: `bridge_client.dart` (every bridge call), `connection.dart` (host,
  port, token in secure storage).
- `models/models.dart`: workspaces, surfaces, notifications, terminal grid.
- `screens/`: `connect_screen` (pairing, QR), `home_screen` (scaffold and
  tab pages), `tab_strip`, `sidebar`, `workspace_card`, `sidebar_order`
  (groups and drag order), `settings_screen`, `bridge_help_screen`.
- `views/`: `terminal_view` (terminal tab), `terminal_rows` (painting the
  grid), `rewrap`, `chat_view` (transcript as chat), `other_views`
  (Markdown, browser, snapshot tabs).
- `widgets/`: `input_bar` (compose box), `composer` (tokens, pickers'
  ranking), `command_palette`, `extra_keys`, `dialogs`, `claude_mark`,
  `command_box`, `legacy_material_bridge`.
- `services/notify_service.dart`: the foreground service that keeps
  `/events` open and posts Android notifications.
- `theme.dart`: `ThemeController` (live cmux theme to `ThemeData`), fonts.

**Bridge** (`bridge/`)

- `cmux-bridge.mjs`: HTTP server, routes, auth, theme cache, SSE.
- `allowlist.mjs`: socket methods `/rpc` may forward.
- `config.mjs`: flags, socket path and password, token, tailnet check.
- `cmux-socket.mjs`: socket client (pool, auth line, JSON lines).
- `transcript.mjs`: finds and parses Claude Code transcripts, subagents.
- `composer.mjs`: commands, file list, uploads.
- `appearance.mjs`: cmux sidebar colors, macOS accent.
- `phone-browser.mjs`: the headless phone-sized browser.
- `shannon-bridge`: setup CLI (`setup`, `pair`, `status`, `restart`,
  `rotate`, `uninstall`); `cmux_json.py`: sets cmux's socket to password mode in `cmux.json`.

**Elsewhere**

- `packages/shannon_lints`: Shannon's own size and Material lints.
- `docs/adr/`: why things are the way they are. `docs/play-listing.md`:
  store text. `PRIVACY.md`: what data goes where.
- `.github/workflows/release.yml`: checks, APK release, Play bundle.
- Homebrew formula: `DanielFerrariR/homebrew-tap`, `Formula/shannon-bridge.rb`.

## Stack

Flutter (Android only) with `material_ui`, `http`, `flutter_secure_storage`,
`flutter_foreground_task`, `flutter_local_notifications`,
`flutter_markdown_plus`, `image_picker`, `file_picker`. The bridge is plain
Node (22 in CI) with no runtime dependencies, plus one Python helper.
