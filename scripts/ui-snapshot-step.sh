#!/bin/bash
# 9.1: one step of a redesign, before and after, as each of a person's settings
# shows it: the pages and windows the step changed, light and dark, drawn by
# both revisions on the same runner. The full design review (13 pages at the
# smallest size, with receipts) is ui-snapshot-design.sh.
# usage: ui-snapshot-step.sh <after binary> <output dir> <before binary>
# SNAPSHOT_CASES, SNAPSHOT_TABS, SNAPSHOT_SIZES and SNAPSHOT_EXTRAS come from the planner.
set -uo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
  echo "A step's pictures are drawn only on a GitHub-hosted macOS runner." >&2
  exit 1
fi
after="$1"; out="$2"; before="$3"
matrix="$(cd "$(dirname "$0")" && pwd)/ui-snapshot-matrix.sh"
for case in ${SNAPSHOT_CASES:?}; do
  for side in before after; do
    if [[ "$side" = before ]]; then app="$before"; else app="$after"; fi
    # A window the earlier revision doesn't know yet has no picture there.
    SNAPSHOT_MODES="light dark" SNAPSHOT_STEP_CASE="$case" \
      bash "$matrix" "$app" "$out/$case/$side" "${SNAPSHOT_SIZES:?}" "${SNAPSHOT_TABS:?}" || true
  done
done
# Pictures for a person to look at: the checks of what they show are the
# snapshot runs' own. Only an empty side means the run itself went wrong.
status=0
for case in $SNAPSHOT_CASES; do
  for side in before after; do
    count="$(find "$out/$case/$side" -maxdepth 1 -name '*.png' | wc -l | tr -d ' ')"
    echo "$case, $side: $count pictures"
    [[ "$count" -gt 0 ]] || status=1
  done
done
exit "$status"
