# ADR-0007: `material_ui`, with one bridge for the Markdown package

- **Status:** Accepted
- **Date:** 2026-12-06

## Context

Flutter 3.47 deprecated `package:flutter/material.dart` in favor of
`package:material_ui`. The two define different classes (`Theme`,
`ThemeData`, `SelectableText`…) that don't mix. `flutter_markdown_plus`,
which renders chat messages and Markdown tabs, still builds on the old
library and reads the old `Theme`.

## Decision

- The app imports only `package:material_ui/material_ui.dart`.
- `lib/widgets/legacy_material_bridge.dart` wraps the app in
  `MaterialUiCompatibilityBridge`, which gives the old library a theme built
  from ours, then applies our theme again underneath (the bridge's own icon
  theme would otherwise override ours). It is the only file allowed to
  silence `deprecated_member_use`; `shannon_lints` enforces this.
- Markdown style sheets are built with `MarkdownStyleSheet(...)`, not
  `.fromTheme`, so no other code touches the old library.

## Consequences

- Delete the bridge and its allow-list entry in `analysis_options.yaml` once
  `flutter_markdown_plus` moves to `material_ui`.
- The bridge maps colors and text styles, not component themes, so the
  Markdown package's own widgets may differ slightly from ours.
  `test/legacy_material_bridge_test.dart` checks our style sheet and icon
  theme get through.
- Rejected: staying on the deprecated import everywhere (an ignore in every
  file), and vendoring `flutter_markdown_plus` to migrate it (we'd own a
  fork of a Markdown renderer to remove one warning).
