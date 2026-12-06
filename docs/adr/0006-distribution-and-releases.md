# ADR-0006: Homebrew for the bridge, every push releases

- **Status:** Accepted
- **Date:** 2026-12-06

## Context

Users need the bridge on their Mac and the app on their phone, and both need
updates. The bridge started as a script installed by hand.

## Decision

- **Bridge:** a Homebrew formula in `DanielFerrariR/homebrew-tap`, pointing
  at a tagged release tarball of this repo. It installs `bridge/*.mjs` (not
  `*.test.mjs`), `shannon-bridge` and `cmux_json.py`. `shannon-bridge setup`
  installs a background service and shows the pairing QR code.
- **App:** every push to `main` that changes more than docs runs
  `.github/workflows/release.yml`: a signed APK on a GitHub release, and an
  app bundle as a workflow artifact, uploaded to Google Play by hand.

## Consequences

- Pushing to `main` releases, so run `scripts/check.sh` first.
- A release that changes `bridge/` needs the formula bumped to the new tag
  (URL and sha256). A new bridge file other than a `.mjs` module must be
  added to the formula, or the installed bridge won't start.
- An older bridge may meet a newer app, so a new endpoint needs a clear
  "update the bridge" message in the app.
