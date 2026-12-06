# ADR-0001: Record lasting decisions as ADRs

- **Status:** Accepted
- **Date:** 2026-12-06

## Context

Several of Shannon's choices were reached after trying the alternatives, and
look arbitrary from the code alone: why the phone doesn't resize the
terminal, why notifications don't use push, why the bridge refuses most
socket methods. They lived in the README, in `CLAUDE.md` and in private notes.
Contributors and coding agents could undo them without knowing why they were
made.

## Decision

Keep short ADRs in `docs/adr/`, one per decision, in the format of
[`template.md`](template.md). Start with the decisions already made (0002 to
0007); after that, write one only when a new lasting decision is made.

## Consequences

- `CLAUDE.md` points here, and `.claude/rules/architecture_decisions.md` says
  how to add one.
- ADRs say why; the README keeps the how. A change to an accepted decision
  needs a new ADR, so the reasoning for both stays readable.
- Each kind of context has one home: `CLAUDE.md` for how to work in the
  repo (always loaded), the `project-context` skill for how Shannon works
  (loaded when needed), ADRs for why. None repeats another, and each can
  grow on its own. (The first draft of this ADR rejected the skill; it was
  added the same day, before this ADR was published.)
