#!/usr/bin/env bash
# 7.35 (P1-09): what a push changed, by path — never by its commit title.
#   ci-change-kind.sh BASE HEAD   (or file paths on stdin with -)
# prints one word:
#   product  app (AllOfMacOS, AOMCore), helpers, extensions, the native module, the bundled CLI, the
#            package or the build/sign scripts: the signed release runs the
#            suite and signs (release.yml)
#   tests    only AllOfMacOSTests: the suite runs (tests.yml)
#   other    documentation, design board, other workflows: neither
set -euo pipefail

if [ "${1:-}" = "-" ]; then
  files="$(cat)"
else
  base="${1:?base commit}" head="${2:?head commit}"
  # A first push (all zeros) or a base the clone lacks counts as product.
  if [[ "$base" =~ ^0+$ ]] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then echo product; exit 0; fi
  files="$(git diff --name-only --no-renames "$base" "$head")"
fi

kind=other
while IFS= read -r path; do
  [ -n "$path" ] || continue
  case "$path" in
    AllOfMacOS/*|AOMMain/*|AOMCore/*|XPC/*|HardwareHelper/*|Extensions/*|AOMMenuBarNative/*|\
    Package.swift|Package.resolved|build-and-sign.sh|scripts/aomctl.py|\
    scripts/bundle-webp.sh|scripts/build-webp.sh|scripts/bundle-annotation-preview.sh|scripts/resolve-signing-identity.sh|\
    scripts/package-aom-dev.sh|scripts/ci-restore-mtimes.sh|.github/workflows/release.yml)
      echo product; exit 0 ;;
    AllOfMacOSTests/*|.github/workflows/tests.yml|scripts/aom_build_cache.py|scripts/test_aom_build_cache.py|scripts/ci-change-kind.sh|scripts/typecheck-external-builds.sh)
      kind=tests ;;
  esac
done <<< "$files"
echo "$kind"
