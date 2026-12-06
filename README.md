<img src="docs/logo.png" width="96" align="right" alt="Shannon logo: an S drawn as a signal between two nodes">

# Shannon

**Claude Code on your Android phone, built around [cmux](https://cmux.com).** Shannon connects to the cmux on your Mac **over Tailscale only**. You follow Claude's conversations as a native chat, answer its questions with a tap, and drive your terminals, markdown and browser tabs from your phone.

The name nods to Claude Shannon, the father of information theory, who also designed relay circuits.

**[Get Shannon on Google Play](https://play.google.com/store/apps/details?id=io.github.danielferrarir.shannon)**, or install the free APK from [Releases](https://github.com/DanielFerrariR/shannon/releases). Then set up your Mac: see [Setup](#setup).

> Shannon is an independent, unofficial project. It is not affiliated with or endorsed by Anthropic or manaflow (cmux). "Claude", "Claude Code" and "cmux" are used here only to describe what it works with.

<table>
<tr>
<td width="300"><img src="docs/demo.gif" width="300" alt="Sending Claude Code a task from the phone, answering its question with a tap, then viewing the result, a markdown tab, a terminal and a browser tab"></td>
<td>

**In this demo**, from the phone:

1. Send Claude Code a task from the compose box.
2. Claude asks a question; answer it with a tap on a reply chip.
3. Follow Claude while it works on the Mac.
4. Read the result, laid out for the phone.
5. Swipe through the workspace's other tabs: a markdown file, a terminal and a browser.
6. Get a notification when Claude finishes or needs you.

</td>
</tr>
</table>

| Claude asks, you tap | The result, laid out for the phone | Terminals, re-wrapped |
|:---:|:---:|:---:|
| <img src="docs/screenshots/question.png" width="250" alt="Claude Code asking a question, with reply chips"> | <img src="docs/screenshots/chat.png" width="250" alt="Claude Code's answer as a native chat"> | <img src="docs/screenshots/terminal.png" width="250" alt="A terminal tab running npm test"> |
| **Markdown tabs** | **Browser tabs** | **Notifications** |
| <img src="docs/screenshots/readme.png" width="250" alt="A markdown tab rendered natively"> | <img src="docs/screenshots/browser.png" width="250" alt="A phone-sized copy of a browser tab"> | <img src="docs/screenshots/notification.png" width="250" alt="A Claude finished notification on Android"> |

## What it does

- **Sidebar like cmux's.** Workspace cards show the title, color, agent status ("Claude · Running", "Needs input"), git branch with a dirty marker, PR, ports and the latest message. They also show unread badges and a small monitor icon on the workspace open on the Mac. Groups show as folders with their workspaces indented under them. Like cmux, only the selected workspace is filled.
- **Tabs, one at a time.** Every tab of a workspace sits in one horizontally scrollable strip, whatever the split layout on the Mac. The selected tab is shown full screen, and you swipe between tabs.
- **Laid out for the phone, without touching the Mac.** Your Mac terminals keep their size and formatting:
  - **Claude Code tabs** show the conversation as a native chat built from the session transcript. Markdown is laid out for the phone's width, tables are stacked like Claude does on a narrow terminal, and tool calls are compact one-liners. Under the conversation, the live part of Claude's screen (spinner, tips, context left, mode line) is shown; when Claude asks something (a permission or a menu), the live prompt appears there with quick-reply chips. While Claude runs subagents in the background, chips above the chat (`main`, `build-qa`…) switch to a subagent's own conversation, without changing what the Mac shows.
  - **Other terminals** show cmux's own render grid (exact colors, bold/italic/underline, cursor, scrollback) re-wrapped to the phone: paragraphs are re-joined and wrapped at word boundaries, and rule lines are cut to fit. Pinch to change the font size.
  - **Agent conversations** (Settings, on by default) turns the chat view of Claude Code tabs on or off. Off, they show the terminal itself, like any other tab.
  - **Fit to phone** (long-press a terminal tab) sizes the Mac terminal to the phone while you view that tab, so the shell and programs such as vim or htop lay themselves out for the phone. The terminal is narrow on the Mac meanwhile, and gets its size back when you leave the tab, background the app, or turn it off. Off by default.
- **The app follows your cmux theme live.** Change the theme on the Mac and the phone re-themes within a second.
- **Typing on a phone keyboard.**
  - A compose box sends a message plus Enter; long-press Send to send it without Enter. Multi-line text is pasted.
  - An extra-keys bar has `Esc`, `Tab`, `⇧Tab`, sticky `Ctrl`/`Alt`, arrows, `^C`, `^D`, `^Z`, `^L`, `^R`, `Home`/`End`, `PgUp`/`PgDn`, `⌫` and `Del`.
  - Type `/` at the start of a message to pick a command or skill, like on the Mac. The list comes from the Mac: Claude Code's commands, plus your personal, project and plugin skills and commands. The `/` button opens the same list with your own snippets.
  - Type `@` to pick a file or folder of the project, like on the Mac.
  - Attach photos (camera or gallery) and files with the 📎 button. Each one shows as a chip like `[Image 1: shot.jpg]`, and one backspace removes it. It goes to your Mac right away, and the message gets its path there, so Claude can open it. Sent photos show as thumbnails in the chat.
  - Quick-reply chips (`1`, `2`, `3`, `y`, `n`, `Esc`, `⇧Tab`) appear when an agent is asking something.
- **Markdown tabs** are rendered natively, and they live-reload.
- **Browser tabs** show a phone-sized copy of the page, run by the bridge in a hidden headless Chrome on the Mac (needs Google Chrome, Chromium, Edge or Brave installed). It opens the Mac tab's page and follows it when the Mac tab moves; taps, scrolls and typing act on the copy, so the Mac's tab never changes. It's a separate browser: it doesn't share the Mac tab's logins or state, but it runs on the Mac, so localhost pages work. You can also open the page on the phone.
- **Notifications.** "Claude finished" and "Agent is asking a question" arrive as Android notifications, and tapping one opens that tab. There's no Google push: a small foreground service keeps a stream open over your tailnet.
- **Create workspaces and terminals**, and rename or close them.

## How it works

```
Android app ──HTTP + SSE, bearer token──▶ cmux-bridge (Node, on the Mac) ──▶ cmux control socket
             (Tailscale tailnet only)       listens on the Tailscale IP only
```

`bridge/cmux-bridge.mjs` is a small Node server with no dependencies. It exposes an **allowlisted** subset of the cmux socket API (the list is `bridge/allowlist.mjs`):
- tree and state, terminal replay/input, workspaces and tabs, notifications;
- frames of the phone-sized browser copy, plus taps, scrolls and typing on it (web pages only: `http` and `https`, never `file:`);
- markdown files that are already open in a tab;
- the transcript of the Claude Code session cmux reports in a terminal (only files under `~/.claude/projects`);
- for the compose box, the names and descriptions of commands and skills, and the names (never the contents) of the files in the session's project folder;
- attachments from the phone, saved in `~/.local/share/shannon/uploads`, the only folder the bridge writes to. Photos there can be read back for chat thumbnails. Files older than 30 days are deleted.

Arbitrary socket methods, arbitrary file reads and arbitrary browser JavaScript are never exposed.

Security model:
- The bridge binds only to the Mac's Tailscale address (`100.64.0.0/10` / `fd7a:115c:a1e0::/48`).
- It drops connections from any non-tailnet peer.
- Every request needs a 192-bit bearer token.
- Tailscale (WireGuard) encrypts the traffic, so the app speaks plain HTTP to the bridge. Android's cleartext setting can't be scoped to an IP range, so the app allows cleartext. It only ever connects to the bridge address you configure.

## Setup

You need a Mac with [cmux](https://cmux.com) and [Homebrew](https://brew.sh), an Android phone, and a free [Tailscale](https://tailscale.com/download) account. No Homebrew yet? Install it with the one command on [brew.sh](https://brew.sh), or see [From a clone, without Homebrew](#from-a-clone-without-homebrew).

### 1. Tailscale on both devices

Install Tailscale on the Mac and on the phone, and sign in to the **same account** on both. The phone reaches the Mac only through this private network: nothing is opened to the internet.

### 2. The bridge on the Mac

In a terminal on the Mac:

```sh
brew install danielferrarir/tap/shannon-bridge
shannon-bridge setup
```

Homebrew also installs Node and `qrencode`. `shannon-bridge setup`:
- creates a bridge token in `~/.config/cmux-bridge/` (mode 600);
- reuses cmux's socket password (`~/.local/state/cmux/socket-control-password`), or creates one if you don't have it yet;
- switches cmux's socket access to **password** mode by adding one line to `~/.config/cmux/cmux.json`. It backs the file up first, keeps its comments, and never writes the password into it;
- installs a LaunchAgent (`io.github.danielferrarir.cmux-bridge`), so the bridge is always on and starts again at login;
- shows a QR code, plus the Mac's name, the port and the token to type in by hand.

Why password mode: by default cmux only lets processes it started use its socket (`cmuxOnly`). A LaunchAgent isn't one of those, so it needs the password.

### 3. Pair the phone

1. Install Shannon from [Google Play](https://play.google.com/store/apps/details?id=io.github.danielferrarir.shannon), or the APK from [Releases](https://github.com/DanielFerrariR/shannon/releases).
2. Tap **Scan setup QR** and scan the code in the Mac's terminal, or type the Mac, port and token it shows.
3. Allow notifications, and exempt Shannon from battery optimization so alerts keep arriving.

### Other commands

```sh
shannon-bridge pair       # show the QR code and the details again
shannon-bridge status     # is the bridge running, and can it reach cmux?
shannon-bridge rotate     # new token (pair the phone again)
shannon-bridge restart    # restart the service
shannon-bridge uninstall  # remove the LaunchAgent; explains how to restore cmuxOnly
brew upgrade shannon-bridge && shannon-bridge restart   # update
```

Logs are in `~/Library/Logs/cmux-bridge/bridge.log`.

### Troubleshooting

- **"Cannot reach" in the app:** check that Tailscale is connected on both devices, then run `shannon-bridge status` on the Mac.
- **"Bridge is up but cannot reach cmux":** open cmux on the Mac. If it's running, run `shannon-bridge setup` again.
- **Lost the QR code:** run `shannon-bridge pair`.

### From a clone, without Homebrew

`bridge/shannon-bridge setup` from a clone of this repo does the same, using the Node on your `PATH` (18 or newer, 22 or newer for browser tabs). `brew install qrencode` adds the QR code. (`bridge/install.sh` still works too.) To try the bridge without changing anything, run it from a cmux terminal instead:

```sh
CMUX_BRIDGE_TOKEN=$(openssl rand -hex 24) node bridge/cmux-bridge.mjs
```

## Build the APK

Requirements: Flutter (stable), the Android SDK, and Android Studio's JDK.

```sh
cd app
flutter test
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

Before pushing, run every check CI runs: `scripts/check.sh`. It covers the bridge (syntax, oxlint, unit tests, and an end-to-end test that runs the bridge against a fake cmux socket) and the app (format, strict analysis, unused dependencies, dead code, tests). `packages/shannon_lints` adds Shannon's own checks: files in `lib/` stay under 800 lines and functions under 120 (`build` 150), and only `lib/widgets/legacy_material_bridge.dart` may use Flutter's deprecated Material library. The bridge's lint tools come from `bridge/package.json`; run `npm ci` in `bridge/` once.

Release signing uses `app/android/key.properties` if it exists, and falls back to the debug key otherwise. That file is **never committed**. To create your own:

```sh
keytool -genkeypair -keystore ~/.android/cmux-release.jks -alias cmux -keyalg RSA -keysize 4096 -validity 10000
cat > app/android/key.properties <<EOF
storeFile=$HOME/.android/cmux-release.jks
storePassword=…
keyAlias=cmux
keyPassword=…
EOF
```

## Releases

Every push to `main` (unless it only changes Markdown files or `docs/`) runs `.github/workflows/release.yml`. It does three things:

1. Analyzes the app and runs the tests.
2. Builds a signed APK.
3. Publishes it as a GitHub release, with the commits since the previous release as the changelog.

Versions are `<major.minor from app/pubspec.yaml>.<run number>`, for example `1.0.12`. Each release has a higher Android version code, so it installs over the previous one. To bump the major or minor part, edit `version:` in `app/pubspec.yaml`.

The workflow signs with your own release key, stored as repository secrets. Android only updates an installed app from an APK signed with the same key, so use the keystore you already sign with. From the repo folder, with `key.properties` filled in:

```sh
get() { sed -n "s/^$1=//p" app/android/key.properties; }
base64 -i "$(get storeFile)" | gh secret set ANDROID_KEYSTORE_BASE64
get storePassword | gh secret set ANDROID_KEYSTORE_PASSWORD
get keyAlias      | gh secret set ANDROID_KEY_ALIAS
get keyPassword   | gh secret set ANDROID_KEY_PASSWORD
```

Without these secrets the workflow fails instead of publishing an APK that can't update your installed app.

## Notes and limits

- **One Mac at a time.**
- **Browser tabs are frame-based** (about one frame a second), not a video stream, and show a separate copy of the page, not the Mac's tab itself.
- **Tabs that are neither terminals, markdown nor browsers** (diff, file preview…) show a snapshot of the cmux window.
- **The bridge relies on cmux socket methods** that cmux's own mobile app uses (`mobile.workspace.list`, `terminal.replay` and its viewport reports). A cmux update could change them.

## Support Shannon

Shannon is free and open source: build it yourself or install the APK from [Releases](https://github.com/DanielFerrariR/shannon/releases). If it's useful to you, **[buying it on Google Play](https://play.google.com/store/apps/details?id=io.github.danielferrarir.shannon)** is the way to support it. You also get automatic updates through the store.

Bug reports and ideas are welcome in [Issues](https://github.com/DanielFerrariR/shannon/issues).

## License

MIT. See [LICENSE](LICENSE). JetBrains Mono is bundled under the SIL Open Font License (`app/assets/fonts/OFL.txt`), and so are subsets of Noto Sans Symbols and Noto Sans Symbols 2 (`app/assets/fonts/Noto-OFL.txt`), which draw the symbols JetBrains Mono lacks, as macOS's system fonts do on the Mac.

The license covers the code, not the name or the logo. "Shannon" and the Shannon logo identify this project: you're welcome to fork it, but please give a published fork, or an app built from it, its own name and icon.
