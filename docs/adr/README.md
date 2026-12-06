# Architecture decisions

Short records of **why** Shannon works the way it does, for choices that are
hard to reverse or easy to undo by accident. How-to detail stays in the
[README](../../README.md) and [`CLAUDE.md`](../../CLAUDE.md); ADRs link there
instead of repeating it.

## When to write one

Write an ADR when a choice is cross-cutting and lasting: what the phone may do
to the Mac, what the bridge exposes, where data goes, how Shannon ships, a
dependency constraint the code must work around. Skip it for features, copy,
bug fixes and refactors that don't change one of these.

## How

1. Copy [`template.md`](template.md) to the next free `NNNN-short-title.md`.
2. Fill in Context, Decision and Consequences. Status `Accepted` once
   settled, `Proposed` while still discussed.
3. Add it to the index below.
4. Never renumber, and don't rewrite an accepted decision: write a new ADR
   and mark the old one `Superseded by ADR-NNNN`.

## Index

| ADR | Decision | Status |
| --- | --- | --- |
| [0001](0001-record-decisions.md) | Record lasting decisions as ADRs | Accepted |
| [0002](0002-phone-never-resizes-the-mac-terminal.md) | The phone never resizes the Mac terminal | Accepted |
| [0003](0003-bridge-is-the-security-boundary.md) | The bridge is the security boundary | Accepted |
| [0004](0004-no-servers-no-google-push.md) | No servers, no Google push | Accepted |
| [0005](0005-one-mac-per-phone.md) | One phone pairs with one Mac | Accepted |
| [0006](0006-distribution-and-releases.md) | Homebrew for the bridge, every push releases | Accepted |
| [0007](0007-material-ui-with-legacy-bridge.md) | `material_ui`, with one bridge for the Markdown package | Accepted |
