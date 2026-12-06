# ADR-0005: One phone pairs with one Mac

- **Status:** Accepted
- **Date:** 2026-12-06

## Context

Some users have more than one Mac running cmux. Supporting several at once
means a Mac picker, one notification stream per Mac, and workspaces from
different Macs side by side.

## Decision

The app stores one connection (address, port, token). Pairing with another
Mac replaces it. The Play listing and README say so.

## Consequences

- Switching Macs means pairing again (the QR code from
  `shannon-bridge pair`).
- One background connection and one set of workspaces keep the app simple.
- Revisit with a new ADR if multi-Mac support is wanted; it touches the
  connection model, notifications and the home screen.
