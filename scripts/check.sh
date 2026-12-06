#!/usr/bin/env bash
# Runs every check CI runs before a release: the bridge (syntax, tests,
# oxlint), the app (format, analyze, Shannon's own lints, unused
# dependencies, dead code, tests) and the lints package's own tests. Run it
# before pushing to main, since every push releases.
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
dart run shannon_lints
dart run dependency_validator
dart run undead --mode=closed-app --fail-on-undead >/dev/null || {
  dart run undead --mode=closed-app
  exit 1
}
flutter test

echo "== Lints package"
cd "$root/packages/shannon_lints"
dart pub get >/dev/null
dart analyze
dart test

echo "All checks passed."
