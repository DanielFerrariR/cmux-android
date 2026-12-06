# /build config: Shannon

Read by the global `/build` skill and its agents.

## Context

- Rules: `CLAUDE.md`, `.claude/rules/`.
- Decisions: the project memory and the README ("How it works", "Notes and
  limits"). Raise conflicts as open questions.
- Plan order: bridge first (endpoint + tests), then the app.

## Paths

- Build folder: `docs/builds/<yyyy-mm-dd>-<slug>/`.

## Implementer checks

Scoped to what was touched:

- `cd bridge && npm run -s check` when `bridge/` changed.
- `cd app && flutter analyze && flutter test <touched or covering tests>`.

## QA suites

- `scripts/check.sh` (everything CI runs).

## QA app

There is no web build: QA runs on the Android emulator against a test
bridge, as "Testing on a device" in `CLAUDE.md` describes. Build with
`flutter build apk --debug`, install with `adb install -r`, drive it with
`adb shell input` and check screenshots (`adb exec-out screencap -p`).
Clean up: stop the test bridge, `adb reverse --remove tcp:7801`, close the
scratch workspace, delete test files.

## Commit

- Commit on `main`. Every push releases, so don't push without asking.
