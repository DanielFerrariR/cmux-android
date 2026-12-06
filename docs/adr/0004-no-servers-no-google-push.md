# ADR-0004: No servers, no Google push

- **Status:** Accepted
- **Date:** 2026-12-04

## Context

Terminal output, transcripts and files are private. A Shannon server, an
account system or a push service would see some of it (at least that a
notification happened, and often its text), and would need to be run, paid
for and trusted.

## Decision

Data goes only between the phone and the user's Mac, over their tailnet.
There are no Shannon servers, accounts, analytics or ads. Notifications
("Claude finished", "needs input") come over the app's own connection to the
bridge, kept open by an Android foreground service, not through Firebase
Cloud Messaging or any other push service.

## Consequences

- The app shows a persistent notification while that service runs, asks to
  be exempt from battery optimization, and must declare the foreground
  service to Google Play.
- Notifications stop when the phone is off the tailnet or Android kills the
  service.
- `PRIVACY.md`, the Play listing and the Play Data safety form state this. A
  change here changes them too.
- Rejected: FCM push relayed from the Mac, which needs a server and sends
  notification content through Google.
