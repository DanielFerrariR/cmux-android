#!/usr/bin/env bash
# Runs every check CI runs before a release: the bridge (syntax, tests,
# oxlint) and the app (format, analyze, unused dependencies, dead code,
# tests). Run it before pushing to main, since every push releases.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "== Bridge"
cd "$root/bridge"
[ -d node_modules ] || npm ci --silent
npm run -s check

echo "== App"
cd "$root/app"
dart format --output=none --set-exit-if-changed lib test
flutter analyze
dart run dependency_validator
dart run undead --mode=closed-app --fail-on-undead >/dev/null || {
  dart run undead --mode=closed-app
  exit 1
}
flutter test

echo "All checks passed."
