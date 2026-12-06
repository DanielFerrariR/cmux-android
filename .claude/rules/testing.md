---
paths:
  - app/test/**/*
  - app/lib/**/*
  - bridge/**/*.mjs
---
# Testing

- **Extract, then unit-test.** Put logic in pure functions (parsing, ranking,
  text edits, layout math) and test those. Widgets stay thin wiring. See
  `lib/widgets/composer.dart` + `test/composer_test.dart`, and
  `lib/views/rewrap.dart` + `test/rewrap_test.dart`.
- **Widget tests only for what exists at render time**: painting, sizes,
  overflow at narrow widths. Pump the one widget with fake data, no app
  state or navigation (see `test/terminal_rows_test.dart`).
- **Don't keep app code alive for tests.** A helper only tests use belongs
  in the test file; `undead` fails CI otherwise.
- **Bridge:** `node:test` files named `*.test.mjs` next to the module. A
  change to a route or the allowlist gets a case in `bridge.test.mjs`, which
  runs the real bridge against a fake cmux socket. Point
  file-system code at a temp folder through its env var (for example
  `SHANNON_UPLOADS_DIR`) and import the module after setting it. Test the
  security edges: paths outside the allowed folder, unsafe names, limits.
- **On a device:** see "Testing on a device" in `CLAUDE.md`. Check the
  foreground app before any `adb` tap.
