#!/usr/bin/env bash
# 7.35 (P1-09): what a push changed, by path — never by its commit title.
#   ci-change-kind.sh BASE HEAD   (or one path per line on stdin with -)
# prints one word:
#   product  app (AllOfMacOS, AOMCore), helpers, extensions, the native module, the bundled CLI, the
#            package or the build/sign scripts: the signed release runs the
#            suite and signs (release.yml)
#   tests    tests or their CI scripts, no product change: the suite runs (tests.yml)
#   other    documentation, design board, other workflows: neither
set -euo pipefail
export LC_ALL=C

# Consume the whole stream even after a product hit: an early exit can
# SIGPIPE git diff, indistinguishable from a real diff failure with pipefail.
classify() {
  local delimiter="$1" path='' kind=other
  while IFS= read -r -d "$delimiter" path || [[ -n "$path" ]]; do
    case "$path" in
      AllOfMacOS/*|AOMMain/*|AOMCore/*|XPC/*|HardwareHelper/*|Extensions/*|AOMMenuBarNative/*|\
      Package.swift|Package.resolved|build-and-sign.sh|scripts/aomctl.py|\
      scripts/bundle-webp.sh|scripts/build-webp.sh|scripts/bundle-annotation-preview.sh|scripts/resolve-signing-identity.sh|\
      scripts/package-aom-dev.sh|scripts/aom-compile-mode.sh|scripts/aom-min-macos.sh|scripts/ci-restore-mtimes.sh|.github/workflows/release.yml)
        kind=product ;;
      AllOfMacOSTests/*|.github/workflows/tests.yml|scripts/aom_build_cache.py|scripts/test_aom_build_cache.py|\
      scripts/ci-change-kind.sh|scripts/ci-static-checks.sh|scripts/ci-incremental-probe.sh|scripts/ci-suite-report.py|scripts/ci-suite-skips.txt|scripts/test_*.py|scripts/ci-remote-loopback.py|scripts/typecheck-external-builds.sh)
        if [[ "$kind" != product ]]; then kind=tests; fi ;;
    esac
  done
  printf '%s\n' "$kind"
}

if [ "${1:-}" = "-" ]; then classify $'\n'; exit 0; fi
base="${1:?base commit}" head="${2:?head commit}"
# A first push (all zeros) or a base the clone lacks counts as product.
if [[ "$base" =~ ^0+$ ]] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then echo product; exit 0; fi

# Git quotes unusual paths in line mode. Keep NULs in the pipe, never in
# shell variables. Emit only a completed classification if git succeeded.
kind="$(git diff --name-only --no-renames -z "$base" "$head" -- | classify '')"
printf '%s\n' "$kind"
