#!/bin/bash
# Renders AOM's preview windows with AOM's own renderer (--aom-preview-snapshot),
# so no Screen Recording permission is needed. Used by .github/workflows/ui-snapshots.yml.
# usage: scripts/ui-snapshot-matrix.sh <AllOfMacOS binary> <output dir> [sizes] [tabs]
set -u
BIN="$1"; OUT="$2"
SIZES="${3:-980x600 1320x860}"
TABS="${4:-$(seq 1 13)}"
mkdir -p "$OUT"
DOMAIN=AllOfMacOS
defaults write "$DOMAIN" AOMHasSeenTutorial -bool true

# 7.30: sample files for the tool windows (Archives, Convert Media, Compare Files).
SAMPLES="$(mktemp -d "${TMPDIR:-/tmp}/AOMSamples-XXXX")"
mkdir -p "$SAMPLES/프로젝트/docs" "$SAMPLES/프로젝트/images"
for i in $(seq 1 18); do printf 'line %s\n' "$i" > "$SAMPLES/프로젝트/docs/노트-$i.txt"; done
cp /System/Library/Sounds/Glass.aiff "$SAMPLES/프로젝트/images/" 2>/dev/null || true
(cd "$SAMPLES" && /usr/bin/tar -cJf sample.tar.xz 프로젝트)
seq 1 160 | sed 's/^/let value = /' > "$SAMPLES/before.swift"
seq 1 160 | sed 's/^/let value = /; 40s/.*/let value = 40 \/\/ changed/; 80,82d; 120a\
let added = true' > "$SAMPLES/after.swift"
for s in Glass Ping Submarine; do cp "/System/Library/Sounds/$s.aiff" "$SAMPLES/" 2>/dev/null || true; done

# 7.35 (P1-11): a shot that captures fewer windows than it needs, or a page
# that logs a SwiftUI runtime issue, fails the run (named, with the reason);
# the pictures are still uploaded. MIN_WINDOWS: the main window plus a tool or
# settings window is 2.
shot() { # name, extra args...
  local name="$1"; shift
  local need="${MIN_WINDOWS:-1}"
  local pdir; pdir="$(mktemp -d "${TMPDIR:-/tmp}/AOMPreview-XXXX")"
  local sdir; sdir="$(mktemp -d "${TMPDIR:-/tmp}/AOMSnap-XXXX")"
  local started; started="$(date '+%Y-%m-%d %H:%M:%S')"
  "$BIN" --aom-ui-preview "$pdir" --aom-preview-snapshot "$sdir" --aom-preview-snapshot-delay 7 "$@" >/dev/null 2>&1 &
  local pid=$!
  for _ in $(seq 1 40); do
    sleep 1
    ls "$sdir"/window-*.png >/dev/null 2>&1 && { sleep 1; break; }
  done
  kill "$pid" 2>/dev/null; sleep 0.5; kill -9 "$pid" 2>/dev/null
  local n=0
  for f in "$sdir"/window-*.png; do
    [ -f "$f" ] || continue
    cp "$f" "$OUT/${name}-w${n}.png"; n=$((n+1))
  done
  echo "$name: $n window(s)"
  if [ "$n" -lt "$need" ]; then
    echo "$name: $n window(s) captured, $need needed" >> "$OUT/failures.txt"
  fi
  # 7.21: SwiftUI runtime issues (e.g. "Publishing changes from within view
  # updates") per rendered page, so a fault in the field can be traced to a page.
  local issues
  issues="$(/usr/bin/log show --start "$started" --predicate "process == \"AllOfMacOS\" AND (subsystem == \"com.apple.runtime-issues\" OR eventMessage CONTAINS \"Publishing changes\")" --style compact 2>/dev/null | grep -v '^Timestamp' | sed -E 's/^[0-9-]+ [0-9:.]+ //' | sort | uniq -c)"
  if [ -n "$issues" ]; then
    { echo "== $name"; echo "$issues"; } >> "$OUT/runtime-issues.txt"
    echo "$name: runtime issues"; echo "$issues"
  fi
  rm -rf "$pdir" "$sdir"
}

# 7.32: SNAPSHOT_MODES picks the appearances (the workflow runs one per runner).
for mode in ${SNAPSHOT_MODES:-light dark}; do
  defaults write "$DOMAIN" AOMAppearance "$mode"
  for size in $SIZES; do
    for tab in $TABS; do
      shot "tab$(printf %02d "$tab")-${size}-${mode}" --aom-preview-size "$size" --aom-preview-tab "$tab" \
        --aom-preview-activate --aom-preview-insights-sample --aom-preview-menubar-sample --aom-preview-sample-data
    done
  done
  MIN_WINDOWS=2 shot "settings-${mode}" --aom-preview-settings --aom-preview-activate
  MIN_WINDOWS=2 shot "launcher-${mode}" --aom-preview-launcher --aom-preview-activate
  MIN_WINDOWS=2 shot "menubarpanel-${mode}" --aom-preview-menubar-panel --aom-preview-menubar-sample --aom-preview-activate
  # 7.32: Automation's three panes (list | When→Then | step inspector) with a step inspected.
  shot "automation-inspector-${mode}" --aom-preview-size 1320x860 --aom-preview-tab 2 --aom-preview-activate \
    --aom-preview-sample-data --aom-preview-editor-open --aom-preview-step-inspector
  MIN_WINDOWS=2 shot "tool-archives-${mode}" --aom-preview-file-tool "archives:$SAMPLES/sample.tar.xz" --aom-preview-activate
  MIN_WINDOWS=2 shot "tool-convert-${mode}" --aom-preview-file-tool "convert:$SAMPLES/Glass.aiff|$SAMPLES/Ping.aiff|$SAMPLES/Submarine.aiff" --aom-preview-activate
  MIN_WINDOWS=2 shot "tool-compare-${mode}" --aom-preview-file-tool "compare:$SAMPLES/before.swift|$SAMPLES/after.swift" --aom-preview-activate
  MIN_WINDOWS=2 shot "tool-twofactor-${mode}" --aom-preview-file-tool "twofactor:sample" --aom-preview-activate
done
defaults delete "$DOMAIN" AOMAppearance 2>/dev/null || true
ls "$OUT" | wc -l
status=0
if [ -s "$OUT/failures.txt" ]; then echo "Missing windows:"; cat "$OUT/failures.txt"; status=1; fi
if [ -s "$OUT/runtime-issues.txt" ]; then echo "SwiftUI runtime issues:"; cat "$OUT/runtime-issues.txt"; status=1; fi
exit "$status"
