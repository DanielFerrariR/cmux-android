---
paths:
  - docs/adr/**/*
---
# Architecture decisions

ADRs in `docs/adr/` record why Shannon works the way it does. The how stays
in the README and `CLAUDE.md`.

- **Write one** when a lasting, cross-cutting decision is settled: what the
  phone may do to the Mac, what the bridge exposes, where data goes, how
  Shannon ships, a dependency the code must work around. Not for features,
  copy, bug fixes or refactors.
- Copy `template.md` to the next free number, fill it in, add it to the index
  in `docs/adr/README.md`. Keep it to a page.
- **Supersede, don't rewrite:** to reverse an accepted ADR, write a new one
  and set the old one's status to `Superseded by ADR-NNNN`. Never renumber.
