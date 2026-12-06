# Shannon

Claude Code on an Android phone, built around cmux. A Flutter app talks over
Tailscale to a small Node bridge on the user's Mac, which exposes an
allowlisted slice of the cmux control socket. Public repo, MIT, unofficial.

## Layout

- `app/`: the Flutter app (Android only). `lib/api/` bridge client,
  `lib/models/`, `lib/screens/`, `lib/views/` (terminal, chat, markdown,
  browser), `lib/widgets/` (compose box, pickers). Tests in `app/test/`.
- `bridge/`: the Mac side. `cmux-bridge.mjs` (HTTP server), `composer.mjs`
  (pickers, uploads), `phone-browser.mjs`, `shannon-bridge` (setup CLI),
  `cmux_json.py`. Tests next to the code.
- `docs/`: Play listing text and store images. `scripts/check.sh`: all checks.

## Checks

- `scripts/check.sh` runs everything CI runs: bridge syntax, Python and node
  tests, oxlint; app format, `flutter analyze` (strict, infos fail),
  `dependency_validator`, `undead` (dead code), `flutter test`.
- Scoped: `cd app && flutter analyze && flutter test test/<file>`;
  `cd bridge && npm run -s check`.

## Rules

- **The bridge has no runtime dependencies.** `bridge/package.json` holds dev
  tools only. Use Node's standard library.
- **The bridge is the security boundary.** It listens only on the tailnet
  address, needs the bearer token, forwards only allowlisted socket methods,
  never reads arbitrary files or runs arbitrary JS, and writes only to the
  uploads folder. Keep it that way; say so in the README when it changes.
- **Homebrew installs a fixed list of bridge files** (formula in
  `DanielFerrariR/homebrew-tap`). A new file the bridge imports must be added
  to the formula in the same release, or the installed bridge won't start.
- **An older bridge may meet a newer app.** New endpoints need a clear
  "update the bridge" message in the app, not a raw error.
- **Material import:** keep `package:flutter/material.dart` with its
  `// ignore: deprecated_member_use`. `flutter_markdown_plus` needs Flutter's
  Material types; see the comment in `lib/theme.dart`.
- **Privacy:** no servers, accounts, analytics or ads, no Google push. Data
  goes only between the phone and the user's Mac. Update `PRIVACY.md` and
  the Play Data safety form when that changes.

## Releases

Every push to `main` builds a signed APK (GitHub release) and an app bundle
(workflow artifact, uploaded to Play by hand), unless only docs changed. A
change to `bridge/` also needs the tap formula bumped to the new tag.

## Testing on a device

Use an emulator, not the user's phone, and never type into, resize or focus
the user's own cmux terminals: create a scratch workspace
(`cmux new-workspace --focus false`) and close it afterwards. For the app,
run a test bridge from the repo on `127.0.0.1:7801` with
`--allow-non-tailnet` and a throwaway `CMUX_BRIDGE_TOKEN`, forwarded with
`adb reverse tcp:7801 tcp:7801`. Never use the user's real bridge token.
