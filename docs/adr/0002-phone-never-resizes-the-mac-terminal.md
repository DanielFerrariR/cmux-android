# ADR-0002: The phone never resizes the Mac terminal

- **Status:** Accepted
- **Date:** 2026-12-04

## Context

A cmux terminal has one size. The simplest way to show it on a phone is to
shrink it to the phone's width, which is what a viewport report to cmux
does. But the Mac keeps working while the phone looks: agents run in other
tabs, and the user may be at the Mac. Shrinking the terminal every time the
phone opens it re-wraps everything on the Mac and makes programs redraw.

## Decision

Viewing a tab on the phone never changes the Mac terminal:

- A terminal running Claude Code is shown as a native chat, built from the
  session's transcript (`/transcript`), laid out for the phone.
- Any other terminal is shown from its replay, re-wrapped on the phone to the
  phone's width (`lib/views/rewrap.dart`).
- **Fit to phone** is a per-tab opt-in. Only then does the app hold a
  phone-sized viewport, and only while that tab is on screen; leaving the tab
  or backgrounding the app gives the Mac its size back.

## Consequences

- Full-screen programs (vim, htop) look wrong on the phone until the user
  turns on Fit to phone for that tab.
- cmux refuses a client id reused after `terminal.participant.disconnect`
  (`viewport_transition`), so each viewport hold uses a fresh id and the app
  never silently rejoins.
- Testing must not resize or focus the user's own terminals either (see
  `CLAUDE.md`, "Testing on a device").
- Rejected: always resizing to the phone, the default of cmux's own mobile
  client.
