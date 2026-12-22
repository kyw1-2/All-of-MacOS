#!/bin/bash
# Opt-in design review on a disposable GitHub-hosted Mac only. Compile each
# revision once in the workflow; reuse it for both themes and all settings.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
  echo "Design matrix runs only on a GitHub-hosted macOS runner." >&2
  exit 1
fi

bin="$1"; out="$2"; baseline_bin="${3:-}"
script="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out"
scope=(980x652 '1 2 3 4 5 6 7 8 9 10 11 12 13')

# No privileged API or accessibility automation. macOS can refuse or ignore
# preference writes: the app reports actual NSWorkspace flags separately and
# uses an isolated app fixture when a requested OS flag didn't take effect.
domain="com.apple.universalaccess"
keys=(reduceTransparency increaseContrast reduceMotion)
original=(unread unread unread)
changed=(no no no)
native_available=yes

for i in 0 1 2; do
  if kind="$(LC_ALL=C /usr/bin/defaults read-type "$domain" "${keys[i]}" 2>&1)"; then
    if [[ "$kind" != "Type is boolean" && "$kind" != "Type is integer" ]]; then native_available=no; break; fi
    original[i]="$(/usr/bin/defaults read "$domain" "${keys[i]}")"
    case "${original[i]}" in 0|1) : ;; *) native_available=no; break ;; esac
  elif [[ "$kind" = *"does not exist"* ]]; then
    original[i]=absent
  else
    native_available=no
    break
  fi
done

restore_accessibility() {
  local i failed=0
  for i in 0 1 2; do
    [[ "${changed[i]}" = yes ]] || continue
    if [[ "${original[i]}" = absent ]]; then
      /usr/bin/defaults delete "$domain" "${keys[i]}" >/dev/null || { failed=1; continue; }
    else
      /usr/bin/defaults write "$domain" "${keys[i]}" -bool "${original[i]}" >/dev/null || { failed=1; continue; }
    fi
    changed[i]=no
  done
  killall cfprefsd 2>/dev/null || true
  return "$failed"
}
cleanup() {
  local status=$?
  if ! restore_accessibility; then
    echo "Attempted settings did not restore on the disposable runner." >&2
    status=1
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

try_native() {
  local i value
  local requested=("$@")
  [[ "$native_available" = yes ]] || return 1
  for i in 0 1 2; do
    value="${requested[i]}"
    if [[ "${original[i]}" = "$value" || "${original[i]}" = absent && "$value" = 0 ]]; then continue; fi
    # Track only successful writes. Always restore before trying another case.
    /usr/bin/defaults write "$domain" "${keys[i]}" -bool "$value" >/dev/null 2>&1 || return 1
    changed[i]=yes
  done
  # 9.0-n: without this a process that starts now still reads the old value,
  # and the pictures showed AOM's own branches under the system's plain ink.
  killall cfprefsd 2>/dev/null || true
  sleep 1
}
modes="light dark"
status=0
for study in ${SNAPSHOT_CASES:?}; do
  extras=none
  case "$study" in
    standard) request=(0 0 0); extras="${SNAPSHOT_EXTRAS:-none}";;
    reduce-transparency) request=(1 0 0);;
    increase-contrast) request=(0 1 0);;
    reduce-motion) request=(0 0 1);;
    combined) request=(1 1 1);;
    *) echo "Unknown accessibility case" >&2; exit 1;;
  esac
  if ! try_native "${request[@]}"; then
    restore_accessibility
    echo "$study: runner preference unavailable; will check app fixture unless OS already matches."
  fi
  SNAPSHOT_MODES="$modes" SNAPSHOT_DESIGN_CASE="$study" SNAPSHOT_EXTRAS="$extras" \
    bash "$script/ui-snapshot-matrix.sh" "$bin" "$out/$study" "${scope[@]}" || status=1
  python3 -I "$script/ui-snapshot-plan.py" --check-design "$out/$study" "$study" 2>&1 |
    tee "$out/$study/verification.txt" || status=1
  if [[ "$study" = standard && -n "$baseline_bin" ]]; then
    # Both sides see the same native OS flags. If the standard case had to
    # simulate any flag within AOM, render today's app once without overrides.
    if comparison="$(python3 -I "$script/ui-snapshot-plan.py" --comparison-case "$out/standard")"; then
      if [[ "$comparison" = runner-native ]]; then
        echo "Standard used app fixtures; adding 26 native-context comparison frames."
        SNAPSHOT_MODES="$modes" SNAPSHOT_DESIGN_CASE="$comparison" SNAPSHOT_EXTRAS=none \
          bash "$script/ui-snapshot-matrix.sh" "$bin" "$out/$comparison" "${scope[@]}" || status=1
      fi
      SNAPSHOT_MODES="$modes" SNAPSHOT_DESIGN_CASE= SNAPSHOT_EXTRAS=none \
        bash "$script/ui-snapshot-matrix.sh" "$baseline_bin" "$out/baseline" "${scope[@]}" || status=1
    else
      status=1
    fi
  elif [[ -n "$baseline_bin" ]]; then
    # 9.0-n: before and after under every setting, not only the standard one.
    SNAPSHOT_MODES="$modes" SNAPSHOT_DESIGN_CASE="$study" SNAPSHOT_EXTRAS=none \
      bash "$script/ui-snapshot-matrix.sh" "$baseline_bin" "$out/baseline-$study" "${scope[@]}" || status=1
  fi
  restore_accessibility
done
if [[ -n "$baseline_bin" ]]; then
  python3 -I "$script/ui-snapshot-plan.py" --compare-design "$out" "${SNAPSHOT_COMPARE:?}" "${GITHUB_SHA:?}" || status=1
fi
exit "$status"
