# Google Play listing

Source text for the Play Console store listing and its app-content forms. Edit it here first, then paste it into the console.

## Store listing

**App name** (30 max): Shannon

**Short description** (80 max):

> Follow and answer Claude Code in cmux on your Mac, from your phone.

**Full description** (4000 max):

> Shannon puts the cmux on your Mac in your pocket. Follow Claude Code's conversations as a native chat, answer its questions with a tap, and drive your terminals, markdown and browser tabs from your phone.
>
> WHAT YOU CAN DO
> • Read Claude Code sessions as a chat, and reply or send it new tasks.
> • Answer the agent's questions with quick-reply chips (1, 2, 3, y, n, Esc, ⇧Tab).
> • Type / to pick a slash command or skill, and @ to pick a file from the project, as on the Mac. Keep your own snippets in the / palette.
> • Attach photos from the camera or gallery, and files: they're saved on your Mac and Claude reads them from there.
> • Use your terminals with a full key row, and fit a terminal to the phone's screen when you need to.
> • Read markdown tabs, rendered natively and live-reloaded.
> • Browse a phone-sized copy of a browser tab, with taps, scrolling and typing. Localhost pages work too.
> • Get "Claude finished" and "Agent is asking a question" as Android notifications; tapping one opens that tab.
>
> PRIVATE BY DESIGN
> Shannon talks only to your own Mac, over your Tailscale network. There are no Shannon servers, no accounts, no analytics and no ads, and notifications don't go through Google push. A small bridge on the Mac exposes only an allowlisted part of cmux, behind a token.
>
> WHAT YOU NEED
> • A Mac running cmux (cmux.com), with Homebrew (brew.sh)
> • Tailscale (tailscale.com) on the Mac and the phone, signed in to the same account
> • For browser tabs: Chrome, Chromium, Edge or Brave on the Mac
> Shannon pairs with one Mac at a time. To switch Macs, pair again.
>
> SETUP IN THREE STEPS
> 1. Install Tailscale on the Mac and the phone, and sign in on both.
> 2. On the Mac, run: brew install danielferrarir/tap/shannon-bridge, then: shannon-bridge setup
> 3. Open Shannon and scan the QR code the Mac shows, or type the details it lists.
> The app walks you through these steps, and the full guide is on GitHub.
>
> OPEN SOURCE
> Shannon is open source under the MIT license. Buying it on Google Play supports its development and gets you automatic updates.
>
> Shannon is an unofficial client. It isn't affiliated with or endorsed by Anthropic, manaflow or cmux. Claude and Claude Code are trademarks of Anthropic.

**Category:** Tools
**Tags:** Developer tools, Remote control (pick the closest the console offers)
**Website:** https://github.com/DanielFerrariR/shannon
**Contact email:** apps@getliquify.com (shown publicly)
**Privacy policy:** https://github.com/DanielFerrariR/shannon/blob/main/PRIVACY.md

**Graphics:** icon 512×512 (from `docs/logo.png`), feature graphic 1024×500 (to make), phone screenshots from `docs/screenshots/` (chat, question, terminal, readme, browser, notification).

## Release notes

Latest (1.0.20), 500 max:

> • Type / for slash commands and skills, and @ for project files, as on the Mac.
> • Attach photos (camera or gallery) and files. They're saved on your Mac for Claude to read.
> • The jump-to-bottom button no longer stays up at the end of a chat.
> These need the latest bridge: on the Mac, run brew upgrade shannon-bridge, then shannon-bridge restart.

## App content answers

| Form | Answer |
|---|---|
| Privacy policy | The PRIVACY.md link above |
| App access (sign-in details) | All features are restricted: they need a paired Mac running cmux and the bridge, over Tailscale. Give the instructions below plus a link to the review video |
| Ads | No ads |
| Content rating | Category "All other app types". No violence, sexual content, language, drugs or gambling. No user-to-user communication, no location sharing, no digital purchases inside the app. Yes to "web access", since browser tabs and links can show any page |
| Target audience | 18 and over only. Not designed for children |
| Data safety | No data collected or shared. The QR scanner is ZXing, which runs on the phone only. Photos and files the user attaches go only to the user's own Mac (like everything else the app sends), never to the developer or a third party, so they aren't "collected" in Play's sense |
| Government apps | No |
| Financial features | None |
| Health | None |
| Trader status | Trader (it's a paid app). The EU shows a trader's address, phone and email on the listing |

## Review instructions (App access)

> Shannon is a companion app for cmux, a terminal app for macOS. Every screen shows content from the user's own Mac, so the app can't be used without a Mac running cmux and Shannon's bridge, reached over the user's private Tailscale network. There is no account or login; the phone pairs by scanning a QR code that the bridge's installer shows on the Mac.
>
> This video shows the full flow, from installing the bridge and pairing to each feature: <VIDEO LINK>
>
> Setup guide and source code: https://github.com/DanielFerrariR/shannon

## Open questions

1. **App access for review.** Google reviewers can't pair with a Mac, so the plan is a written explanation plus an unlisted video of the whole flow: running the installer on the Mac, scanning the QR code, the chat, answering a question, a terminal, markdown and browser tabs, and a notification. If review still fails, fall back to a built-in demo mode.
2. **Permissions.** `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` needs justifying or replacing by a link to the system setting, and the `remoteMessaging` foreground service needs its declaration and a video.
3. **Closed test.** A personal account may need 12 testers for 14 days before production.
