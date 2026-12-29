#!/usr/bin/env bash
# The package's minimum version applies to every binary; reject a stale app minimum.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
target="$(sed -nE 's/.*\.macOS\(\.v([0-9]+)\).*/\1.0/p' "$root/Package.swift")"
plist="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$root/AllOfMacOS/App/Info.plist")"
if [[ ! "$target" =~ ^[0-9]+\.0$ || "$target" != "$plist" ]]; then
  echo "::error::Package minimum ($target) must match LSMinimumSystemVersion ($plist)." >&2
  exit 1
fi
printf '%s\n' "$target"
