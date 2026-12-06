#!/usr/bin/env bash
# Kept for older instructions: same as `shannon-bridge`, with the old flags
# (--print, --rotate, --uninstall) still accepted.
exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/shannon-bridge" "$@"
