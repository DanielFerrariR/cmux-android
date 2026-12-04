# cmux for Android

An **unofficial** Android client for [cmux](https://cmux.com), the macOS terminal for coding agents.
It connects to the cmux on your Mac **over Tailscale only**, so you can follow and drive your agents from your phone.

> Not affiliated with or endorsed by manaflow / cmux. "cmux" is used here only to describe what this client talks to.

## What it does

- **Sidebar like cmux's.** Workspace cards show the title, color, agent status ("Claude · Running", "Needs input"), git branch with a dirty marker, PR, ports and the latest message. They also show unread badges, the attention highlight, and which workspace is active on the Mac.
- **Tabs, one at a time.** Every tab of a workspace sits in one horizontally scrollable strip, whatever the split layout on the Mac. The selected tab is shown full screen, and you swipe between tabs.
- **Laid out for the phone, without touching the Mac.** Your Mac terminals keep their size and formatting:
  - **Claude Code tabs** show the conversation as a native chat built from the session transcript. Markdown is laid out for the phone's width, tables are stacked like Claude does on a narrow terminal, and tool calls are compact one-liners. When Claude asks something (a permission or a menu), the live prompt appears above the keyboard with quick-reply chips.
  - **Other terminals** show cmux's own render grid (exact colors, bold/italic/underline, cursor, scrollback) re-wrapped to the phone: paragraphs are re-joined and wrapped at word boundaries, and rule lines are cut to fit. Pinch to change the font size.
  - **For vim, htop or menus**, turn on "Resize Mac terminal to phone" in the tab menu (long-press the tab). cmux then reflows that terminal to the phone while you view it, and gives the Mac its size back when you leave.
- **The app follows your cmux theme live.** Change the theme on the Mac and the phone re-themes within a second.
- **Typing on a phone keyboard.**
  - A compose box sends a message plus Enter. Multi-line text is pasted.
  - An extra-keys bar has `Esc`, `Tab`, `⇧Tab`, sticky `Ctrl`/`Alt`, arrows, `^C`, `^D`, `^Z`, `^L`, `^R`, `Home`/`End`, `PgUp`/`PgDn`, `⌫` and `Del`.
  - A `/` palette offers agent slash commands and your own snippets.
  - Quick-reply chips (`1`, `2`, `3`, `y`, `n`, `Esc`, `⇧Tab`) appear when an agent is asking something.
  - A direct-typing mode is there for vim, htop and similar programs.
- **Markdown tabs** are rendered natively, and they live-reload.
- **Browser tabs** show a live screenshot. You can tap to click, swipe to scroll, type into fields, use back/forward/reload, or open the page on the phone.
- **Notifications.** "Claude finished" and "Agent is asking a question" arrive as Android notifications, and tapping one opens that tab. There's no Google push: a small foreground service keeps a stream open over your tailnet.
- **Create workspaces and terminals**, and rename or close them.

## How it works

```
Android app ──HTTP + SSE, bearer token──▶ cmux-bridge (Node, on the Mac) ──▶ cmux control socket
             (Tailscale tailnet only)       listens on the Tailscale IP only
```

`bridge/cmux-bridge.mjs` is a small Node server with no dependencies. It exposes an **allowlisted** subset of the cmux socket API:
- tree and state, terminal replay/input, workspaces and tabs, notifications;
- browser screenshots plus a few input helpers;
- markdown files that are already open in a tab;
- the transcript of the Claude Code session cmux reports in a terminal (only files under `~/.claude/projects`).

Arbitrary socket methods, arbitrary file reads and arbitrary browser JavaScript are never exposed.

Security model:
- The bridge binds only to the Mac's Tailscale address (`100.64.0.0/10` / `fd7a:115c:a1e0::/48`).
- It drops connections from any non-tailnet peer.
- Every request needs a 192-bit bearer token.
- Tailscale (WireGuard) encrypts the traffic, so the app speaks plain HTTP to the bridge. Android's cleartext setting can't be scoped to an IP range, so the app allows cleartext. It only ever connects to the bridge address you configure.

## Setup

### 1. Mac
Requirements: cmux, Tailscale (connected), Node 18 or newer.

```sh
git clone https://github.com/DanielFerrariR/cmux-android.git
cd cmux-android
bridge/install.sh
```

The installer does four things:
- creates a bridge token in `~/.config/cmux-bridge/` (mode 600);
- reuses cmux's socket password (`~/.local/state/cmux/socket-control-password`), or creates one if you don't have it yet;
- switches cmux's socket access to **password** mode by adding one line to `~/.config/cmux/cmux.json`. It backs the file up first, keeps its comments, and never writes the password into it;
- installs a LaunchAgent (`io.github.danielferrarir.cmux-bridge`), so the bridge is always on and starts again at login;
- prints a `cmux-bridge://` setup link, plus a QR code if `qrencode` is installed.

Why password mode: by default cmux only lets processes it started use its socket (`cmuxOnly`). A LaunchAgent isn't one of those, so it needs the password. To try the bridge without changing anything, run it from a cmux terminal instead:

```sh
CMUX_BRIDGE_TOKEN=$(openssl rand -hex 24) node bridge/cmux-bridge.mjs
```

Other commands:

```sh
bridge/install.sh --print      # show the setup link / QR again
bridge/install.sh --rotate     # new token (re-pair the phone)
bridge/install.sh --uninstall  # remove the LaunchAgent; explains how to restore cmuxOnly
```

Logs are in `~/Library/Logs/cmux-bridge/bridge.log`.

### 2. Phone
1. Install Tailscale and sign in to the same tailnet.
2. Install `cmux.apk`, either from Releases or by building it yourself (below).
3. Open the app and tap **Scan setup QR**, or type the Mac's Tailscale name or IP and the token.
4. Allow notifications, and exempt cmux from battery optimization so alerts keep arriving.

## Build the APK

Requirements: Flutter (stable), the Android SDK, and Android Studio's JDK.

```sh
cd app
flutter test
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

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

## Notes and limits

- **One Mac at a time.**
- **Browser tabs are screenshot-based** (about one frame a second), not a video stream.
- **Tabs that are neither terminals, markdown nor browsers** (diff, file preview…) show a snapshot of the cmux window.
- **The bridge relies on cmux socket methods** that cmux's own mobile app uses (`mobile.workspace.list`, `terminal.replay` with viewport reports). A cmux update could change them.

## License

MIT. See [LICENSE](LICENSE). JetBrains Mono is bundled under the SIL Open Font License (`app/assets/fonts/OFL.txt`), and so are subsets of Noto Sans Symbols and Noto Sans Symbols 2 (`app/assets/fonts/Noto-OFL.txt`), which draw the symbols JetBrains Mono lacks, as macOS's system fonts do on the Mac.
