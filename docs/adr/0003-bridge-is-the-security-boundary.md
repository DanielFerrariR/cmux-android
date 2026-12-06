# ADR-0003: The bridge is the security boundary

- **Status:** Accepted
- **Date:** 2026-12-04

## Context

The cmux control socket can type into any terminal, run JavaScript in
browser tabs, read files and change settings. Anyone who can reach the
bridge can do whatever the bridge forwards, from wherever the phone is.

## Decision

The Mac bridge (`bridge/`) decides what the phone may do, and keeps it
narrow:

- It listens only on the Mac's Tailscale address, refusing others unless
  started with `--allow-non-tailnet` for local testing.
- Every request needs the bearer token (compared in constant time).
- `POST /rpc` forwards only the socket methods in `bridge/allowlist.mjs`;
  anything else is refused with 403 before it reaches cmux.
- It never reads arbitrary files or runs arbitrary JavaScript. Files it does
  read are bounded: Markdown already open in a tab, transcripts under
  `~/.claude/projects`, images in the uploads folder.
- It writes only to the uploads folder.
- It has no runtime dependencies, so there's no supply chain to trust beyond
  Node itself. `bridge/package.json` holds dev tools only.

## Consequences

- A new feature that needs a new socket method means an allowlist change,
  reviewed as a security change, with a case in `bridge/bridge.test.mjs`. The
  README's list of what the bridge exposes changes with it.
- Some conveniences are harder, for example browsing any file on the Mac.
- `bridge/bridge.test.mjs` checks the token, the allowlist and upload paths
  on every CI run.
