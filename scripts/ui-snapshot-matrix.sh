#!/bin/bash
# Renders AOM's preview windows with AOM's own renderer (--aom-preview-snapshot),
# so no Screen Recording permission is needed. Used by .github/workflows/ui-snapshots.yml.
# usage: scripts/ui-snapshot-matrix.sh <AllOfMacOS binary> <output dir> [sizes] [tabs]
# SNAPSHOT_EXTRAS defaults to all (baseline). Request launcher-results and
# launcher-detail and launcher-actions explicitly for search fixtures. "none" suppresses previews;
# use "none" for tabs to capture only auxiliary windows. The Linux plan check
# sets SNAPSHOT_LIST_ONLY=1 to exercise this same selection without writes.
#
# 7.38 (review): a size is the main window's frame, title bar and toolbar
# included, and a picture is named for the frame it really has. A frame below
# the window's minimum (980x600: the page needs 600 pt of content under a
# 52 pt toolbar) is drawn at the minimum and named for it; the size asked is
# kept in sizes.txt. The default asks for that minimum, 980x652.
set -u
BIN="$1"; OUT="$2"
SIZES="${3:-980x652 1320x860}"
TABS="${4:-$(seq 1 13)}"
EXTRAS="${SNAPSHOT_EXTRAS:-all}"
LIST_ONLY="${SNAPSHOT_LIST_ONLY:-0}"
wants() { [[ "$EXTRAS" = all || " $EXTRAS " = *" $1 "* ]]; }
if [[ "$LIST_ONLY" != 1 && "$EXTRAS" != all ]] && wants feedback-hud-textedit &&
   [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
  echo "TextEdit focus fixture runs only on GitHub-hosted macOS." >&2
  exit 1
fi
DOMAIN=AllOfMacOS
BIN_UUID=""
SAMPLES=unused
if [ "$LIST_ONLY" != 1 ]; then
  mkdir -p "$OUT" || exit 1
  printf 'scope=%s\nmodes=%s\nsizes=%s\ntabs=%s\nextras=%s\n' \
    "${SNAPSHOT_SCOPE:-full}" "${SNAPSHOT_MODES:-light dark}" "$SIZES" "$TABS" "$EXTRAS" > "$OUT/plan.txt"
  defaults write "$DOMAIN" AOMHasSeenTutorial -bool true
  BIN_UUID="$(dwarfdump --uuid "$BIN" 2>/dev/null | awk 'NR==1 {print $2}')"
  # 9.0: room for a 1320 pt window, for the window server's own pictures.
  [ "${GITHUB_ACTIONS:-}" = true ] && python3 -I "$(dirname "$0")/ci-largest-display.py"
fi

# 9.0: beside the picture AOM draws of itself (`cacheDisplay`, which leaves out
# glass, vibrancy, blur and shadows), the window as macOS shows it, in real/.
# The shell on a GitHub-hosted runner may capture the screen; where it may not,
# there is simply no second picture and nothing fails.
real_pictures() { # snapshot folder, name
  [ "${GITHUB_ACTIONS:-}" = true ] || return 0
  mkdir -p "$OUT/real"
  local n=0 f number
  for f in "$1"/window-*.json; do
    [ -f "$f" ] || continue
    number="$(python3 -I -c 'import json, sys
n = json.load(open(sys.argv[1])).get("windowNumber") or 0
print(int(n) if int(n) > 0 else "")' "$f")"
    # The window alone, as the window server composites it, even where another
    # one covers it or the display is smaller.
    [ -n "$number" ] && /usr/sbin/screencapture -x -l"$number" "$OUT/real/$2-w$n.png" 2>/dev/null
    n=$((n+1))
  done
}

if [ "$LIST_ONLY" != 1 ] && { wants tool-archives || wants tool-convert || wants tool-compare || wants tool-panes; }; then
SAMPLES="$(mktemp -d "${TMPDIR:-/tmp}/AOMSamples-XXXX")" || exit 1
trap 'rm -rf "$SAMPLES"' EXIT
mkdir -p "$SAMPLES/프로젝트/docs" "$SAMPLES/프로젝트/images"
for i in $(seq 1 18); do printf 'line %s\n' "$i" > "$SAMPLES/프로젝트/docs/노트-$i.txt"; done
cp /System/Library/Sounds/Glass.aiff "$SAMPLES/프로젝트/images/" 2>/dev/null || true
(cd "$SAMPLES" && /usr/bin/tar -cJf sample.tar.xz 프로젝트)
seq 1 160 | sed 's/^/let value = /' > "$SAMPLES/before.swift"
seq 1 160 | sed 's/^/let value = /; 40s/.*/let value = 40 \/\/ changed/; 80,82d; 120a\
let added = true' > "$SAMPLES/after.swift"
for s in Glass Ping Submarine; do cp "/System/Library/Sounds/$s.aiff" "$SAMPLES/" 2>/dev/null || true; done
mkdir -p "$SAMPLES/Notes" && cp "$SAMPLES/프로젝트/docs"/노트-1*.txt "$SAMPLES/Notes/" && mkdir -p "$SAMPLES/Desktop" \
  && cp "$SAMPLES/프로젝트/docs/노트-1.txt" "$SAMPLES/프로젝트/docs/노트-10.txt" "$SAMPLES/Desktop/"
fi

# 7.35 (P1-11): a shot that captures fewer windows than it needs, or a page
# that logs a SwiftUI runtime issue, fails the run (named, with the reason);
# the pictures are still uploaded. MIN_WINDOWS: the main window plus a tool or
# settings window is 2.
shot() { # name, extra args...
  local name="$1"; shift
  local need="${MIN_WINDOWS:-1}"
  if [ "$LIST_ONLY" = 1 ]; then
    printf '%s %s %s\n' "$name" "$need" "$*"
    return 0
  fi
  local pdir; pdir="$(mktemp -d "${TMPDIR:-/tmp}/AOMPreview-XXXX")"
  local sdir; sdir="$(mktemp -d "${TMPDIR:-/tmp}/AOMSnap-XXXX")"
  local started; started="$(date '+%Y-%m-%d %H:%M:%S')"
  # 9.1: a redesign step's pictures show each window under one setting.
  local setting=()
  if [ -n "${SNAPSHOT_STEP_CASE:-}" ]; then setting=(--aom-preview-accessibility "$SNAPSHOT_STEP_CASE"); fi
  # A value after two flags in a row ("--aom-preview-settings-width 780") is a
  # file to open for AppKit, and an app started to open a file shows no window
  # of its own.
  "$BIN" -NSTreatUnknownArgumentsAsOpen NO -NSApplicationCrashOnExceptions YES --aom-ui-preview "$pdir" --aom-preview-snapshot "$sdir" --aom-preview-snapshot-delay "${SNAPSHOT_DELAY:-7}" "$@" ${setting[@]+"${setting[@]}"} >/dev/null 2>"$sdir.err" &
  local pid=$!
  for _ in $(seq 1 $((${SNAPSHOT_DELAY:-7} + 33))); do
    sleep 1
    # Workspace may be written before the launcher. Do not kill the
    # renderer on the first PNG; retain the same hard bound.
    if [[ "$name" == launcher-quick-copy-* || "$name" == launcher-favorites-* ]]; then
      local pairs=0 file
      for file in "$sdir"/window-*.png; do
        [ -s "$file" ] && [ -s "${file%.png}.json" ] && pairs=$((pairs+1))
      done
      [ "$pairs" -ge "$need" ] || continue
    fi
    ls "$sdir"/window-*.png >/dev/null 2>&1 && { sleep 1; break; }
  done
  real_pictures "$sdir" "$name"
  # 9.0: a preview that never drew a window: where it is, and what it said
  # (an exception AppKit catches leaves the app running and only a log line).
  if ! ls "$sdir"/window-*.png >/dev/null 2>&1; then
    { tail -c 20000 "$sdir.err"
      /usr/bin/log show --start "$started" --style compact --predicate 'process == "AllOfMacOS" AND (messageType == error OR messageType == fault OR eventMessage CONTAINS[c] "exception")' 2>/dev/null | tail -120
    } > "$OUT/$name-said.txt"
    kill -0 "$pid" 2>/dev/null && /usr/bin/sample "$pid" 2 -file "$OUT/$name-stuck.txt" >/dev/null 2>&1
  fi
  kill "$pid" 2>/dev/null; sleep 0.5; kill -9 "$pid" 2>/dev/null
  local n=0
  for f in "$sdir"/window-*.png; do
    [ -f "$f" ] || continue
    cp "$f" "$OUT/${name}-w${n}.png"
    # 7.37 (D6): the size asked for and the size drawn, beside the picture.
    [ -f "${f%.png}.json" ] && cp "${f%.png}.json" "$OUT/${name}-w${n}.json"
    n=$((n+1))
  done
  echo "$name: $n window(s)"
  check_size "$name" || echo "$name: invalid window report" >> "$OUT/failures.txt"
  if [ "$n" -lt "$need" ]; then
    echo "$name: $n window(s) captured, $need needed" >> "$OUT/failures.txt"
  fi
  # 7.21: SwiftUI runtime issues (e.g. "Publishing changes from within view
  # updates") per rendered page, so a fault in the field can be traced to a page.
  # 9.0: only those with AOM on the stack. The Settings window makes SwiftUI's
  # own split view ask for a negative width once; that is kept apart, in
  # runtime-issues-system.txt, and fails nothing.
  local issues raw
  raw="$(/usr/bin/log show --start "$started" --predicate "process == \"AllOfMacOS\" AND (subsystem == \"com.apple.runtime-issues\" OR eventMessage CONTAINS \"Publishing changes\")" --style compact --backtrace 2>/dev/null | grep -v '^Timestamp' |
    python3 -I -c 'import re, sys
own, system = sys.argv[1].upper(), open(sys.argv[2], "a")
entry = []
def flush():
    if not entry: return
    trace = [line for line in entry[1:] if re.match(r"\s+[0-9A-F-]{36} ", line)]
    ours = not trace or any(own in line for line in trace)
    if ours: print("\n".join([line for line in entry if line not in trace]))
    else: system.write("== %s\n%s\n" % (sys.argv[3], "\n".join(entry[:8])))
for line in sys.stdin.read().splitlines():
    if re.match(r"\d{4}-\d\d-\d\d ", line): flush(); entry = [line]
    elif line.strip(): entry.append(line)
flush()' "$BIN_UUID" "$OUT/runtime-issues-system.txt" "$name")"
  issues="$(printf '%s\n' "$raw" | sed -E 's/^[0-9-]+ [0-9:.]+ //' | grep -v '^$' | sort | uniq -c)"
  if [ -n "$issues" ]; then
    # 7.53.4: each one with its time too, to set beside a probe's step times.
    { echo "== $name"; printf '%s\n' "$raw"; } >> "$OUT/runtime-issues-timed.txt"
    { echo "== $name"; echo "$issues"; } >> "$OUT/runtime-issues.txt"
    echo "$name: runtime issues"; echo "$issues"
  fi
  rm -rf "$pdir" "$sdir" "$sdir.err"
}

# 7.37 (D6): a main window drawn smaller than the size asked for leaves that
# size unverified — named in unverified.txt — instead of passing as if it had
# been drawn (7.36's "1320×860" pictures were 1024×674 on CI's screen).
# 7.38 (review): a window drawn at another frame (larger: held at its minimum;
# smaller: fitted to the screen) is renamed for that frame, and the size
# asked is written beside it in sizes.txt.
check_size() { # name
  python3 -I - "$OUT" "$1" <<'PY'
import glob, json, os, sys
out, name = sys.argv[1], sys.argv[2]
expected = {os.path.splitext(p)[0] for p in glob.glob(f"{out}/{name}-w*.png") if os.path.getsize(p)}
actual = {os.path.splitext(p)[0] for p in glob.glob(f"{out}/{name}-w*.json")}
if not expected or expected != actual:
    sys.exit(f"{name}: incomplete window PNG/JSON pairs (PNG {len(expected)}, JSON {len(actual)})")
for stem in sorted(actual):
    with open(f"{stem}.json") as handle:
        info = json.load(handle)
    if "requested" not in info:
        continue
    frame, asked, png, scale = info["frame"], info["requested"], info["png"], info["backingScaleFactor"]
    fit = info.get("fit", "asked" if info.get("reached") else "smaller")
    line = (f"{name}: frame asked {asked[0]:.0f}×{asked[1]:.0f} pt, window {frame[0]:.0f}×{frame[1]:.0f} pt, "
            f"content {info['contentLayoutRect'][0]:.0f}×{info['contentLayoutRect'][1]:.0f} pt, "
            f"PNG {png[0]}×{png[1]} px at {scale:g}x")
    print(line)
    if fit == "asked":
        continue
    label, drawn = f"-{asked[0]:.0f}x{asked[1]:.0f}-", f"-{frame[0]:.0f}x{frame[1]:.0f}-"
    renamed = name.replace(label, drawn) if label in name else name
    if renamed != name and not glob.glob(f"{out}/{renamed}-w*"):
        for old in glob.glob(f"{out}/{name}-w*"):
            os.rename(old, old.replace(f"/{name}-w", f"/{renamed}-w"))
    why = ("held at the window's minimum, the frame asked being below it" if fit == "minimum"
           else "smaller than asked (the screen?)")
    with open(f"{out}/sizes.txt", "a") as handle:
        handle.write(f"{renamed}: {why}; {line}\n")
    if fit == "smaller":
        with open(f"{out}/unverified.txt", "a") as handle:
            handle.write(line + " — not verified at this size\n")
PY
}

# 7.37 (D6): at 1320 pt the window must really be that size and the page's
# panes on screen — Automation's list, steps and step inspector, Folder
# Rules' list, detail and inspector — read from the layout the app reports,
# not from the picture.
check_wide() { # name, page, panes...
  python3 -I - "$OUT" "$@" <<'PY' || echo "$1: $2 is not laid out wide at 1320 pt" >> "$OUT/failures.txt"
import glob, json, sys
out, name, page, panes = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
for path in sorted(glob.glob(f"{out}/{name}-w*.json")):
    info = json.load(open(path))
    if "requested" not in info:
        continue
    layout = info.get("layout", {}).get(page) or {}
    print(f"{name}: {page} {layout}, window reached the size asked: {info.get('reached')}")
    sys.exit(0 if info.get("reached") and all(layout.get(pane) is True for pane in panes) else 1)
print(f"{name}: no main-window report")
sys.exit(1)
PY
}

# 7.38 (review): Compare Files opens at its first change (line 40 of the
# sample). The app notes the row it scrolled to and reports the rows its list
# shows; a picture taken before the scroll says so instead of passing.
check_compare() { # name
  python3 -I - "$OUT" "$1" <<'PY' || echo "$1: Compare Files did not open at its first change" >> "$OUT/failures.txt"
import glob, json, sys
out, name = sys.argv[1], sys.argv[2]
noted = False
for path in sorted(glob.glob(f"{out}/{name}-w*.json")):
    info = json.load(open(path))
    compare = info.get("layout", {}).get("Compare")
    if not compare:
        continue
    noted = True
    tables = [t for t in info.get("tables", []) if t.get("rows") == compare["rows"] and "visible" in t]
    if not tables:
        continue
    first, visible = compare["firstChange"], tables[0]["visible"]
    print(f"{name}: first change at row {first} (line {first + 1}), the list shows rows {visible[0]}–{visible[1]}")
    sys.exit(0 if visible[0] <= first <= visible[1] else 1)
print(f"{name}: " + ("no list of the compared rows on screen" if noted
                     else "the list had not scrolled to the first change when the picture was taken"))
sys.exit(1)
PY
}

# 7.38 (review): every tab shows the same 18 sample menu bar items, 9 shown,
# 6 hidden and 3 always hidden, in one order — a read of the runner's own
# menu bar used to replace them in some pictures.
check_menubar_sample() { # mode
  python3 -I - "$OUT" "$1" <<'PY' || echo "menu bar sample ($1): not 9 · 6 · 3 in one order on every tab" >> "$OUT/failures.txt"
import glob, json, os, sys
out, mode = sys.argv[1], sys.argv[2]
expected = {os.path.splitext(p)[0] for p in glob.glob(f"{out}/tab*-{mode}-w*.png") if os.path.getsize(p)}
actual = {os.path.splitext(p)[0] for p in glob.glob(f"{out}/tab*-{mode}-w*.json")}
if not expected or actual != expected:
    sys.exit(f"{mode}: incomplete tab PNG/JSON pairs")
lanes = {}
for stem in sorted(actual):
    with open(f"{stem}.json") as handle:
        sample = json.load(handle).get("menuBarSample")
    if not sample:
        sys.exit(f"{stem}: missing menuBarSample")
    lanes[stem] = tuple(tuple(sample[lane]) for lane in ("shown", "hidden", "alwaysHidden"))
orders = set(lanes.values())
counts = sorted({tuple(len(lane) for lane in order) for order in orders})
print(f"menu bar sample ({mode}): {len(lanes)} pictures, lanes {counts}, {len(orders)} order(s)")
sys.exit(0 if lanes and len(orders) == 1 and counts == [(9, 6, 3)] else 1)
PY
}

# Check the popover itself (not the Workspace behind it) and the frames
# of all 18 configured icons, not just the source IDs and their order.
check_menu() {
  if [ "$LIST_ONLY" != 1 ]; then
    python3 -I "$(dirname "$0")/ui-snapshot-menu.py" "$OUT" "$1" ||
      echo "$1: missing or clipped menu bar content" >> "$OUT/failures.txt"
  fi
}

# Two arbitrary windows aren't evidence that the launcher was visible.
check_launcher() {
  python3 -I - "$OUT" "$1" <<'PY_LAUNCHER' || echo "$1: launcher or keyboard handoff missing" >> "$OUT/failures.txt"
import json, pathlib, sys
reports = pathlib.Path(sys.argv[1]).glob(sys.argv[2] + "-w*.json")
for path in reports:
    info = json.loads(path.read_text())
    if "launcherReplayStage" in info:
        print(sys.argv[2], "replay:", info["launcherReplayStage"])
    if not path.with_suffix(".png").is_file() or info.get("title") != "All of MacOS Launcher":
        continue
    if sys.argv[2].startswith("launcher-actions-"):
        name, _, _ = sys.argv[2].rpartition("-")
        facts = info.get("layout", {}).get("Launcher Actions", {})
        expected = {"launcher-actions": (False, "none"), "launcher-actions-filter": (True, "none"),
                    "launcher-actions-hotkey": (False, "hotkey"), "launcher-actions-alias": (False, "alias")}
        filtered, editor = expected[name]
        all_rows, visible = facts.get("count", 0), facts.get("visibleCount", 0)
        print(sys.argv[2], facts)
        ok = facts.get("visible") is True and facts.get("filtered") is filtered and facts.get("editor") == editor
        ok = ok and all_rows > 1 and (0 < visible < all_rows if filtered else visible == all_rows)
        sys.exit(0 if ok else 1)
    if not sys.argv[2].startswith("launcher-results-"):
        sys.exit(0)
    # An isolated callback test, not a claim that a physical hotkey fired.
    keyboard = info.get("launcherKeyboard", {})
    print(sys.argv[2], keyboard)
    sys.exit(0 if keyboard.get("globalEditorKept") == [False, True] and info.get("launcherReplayStage") == "verified" and
             all(keyboard.get(k) is True for k in ("active", "front", "key", "visible", "editor", "sameHost")) else 1)
sys.exit(1)
PY_LAUNCHER
}

# 9.2: with TextEdit over the open main window, and with that window closed, a
# capture, the launcher, a question, a file picker, the editor, Settings and an
# activation nothing follows never bring it forward; TextEdit stays the app in
# front for the first two and has the keys again after every one; and the window
# opens when it is asked for.
check_overlay_raise() {
  python3 -I - "$OUT" "$1" <<'PY_RAISE' || echo "$1: the main window jumped up, or the overlay did not behave" >> "$OUT/failures.txt"
import json, pathlib, sys
for path in sorted(pathlib.Path(sys.argv[1]).glob(sys.argv[2] + "-w*.json")):
    facts = json.loads(path.read_text()).get("layout", {}).get("Overlay Raise")
    if not facts:
        continue
    print(sys.argv[2], json.dumps(facts, ensure_ascii=False, sort_keys=True))
    ok = facts.get("end") == "done" and facts.get("looks", 0) > 200
    ok = ok and all(facts.get(key) == [] for key in ("jumps", "frontTaken", "notGivenBack"))
    ok = ok and all(facts.get(key) is True for key in ("captureHasTheKeys", "escEndsTheCapture", "launcherHasTheKeys",
                                                       "questionHasTheKeys", "answered", "pickerShows", "pickerCancelled", "editorHasTheKeys",
                                                       "settingsHasTheKeys", "opensOnPurpose", "closedAndVeiled", "opensAgain"))
    sys.exit(0 if ok else 1)
print(sys.argv[2], "no record")
sys.exit(1)
PY_RAISE
}

# 9.2: started at login, AOM shows no window until it is asked for.
check_login_start() {
  python3 -I - "$OUT" "$1" <<'PY_LOGIN' || echo "$1: a window showed at login, or did not open when asked for" >> "$OUT/failures.txt"
import json, pathlib, sys
for path in sorted(pathlib.Path(sys.argv[1]).glob(sys.argv[2] + "-w*.json")):
    facts = json.loads(path.read_text()).get("layout", {}).get("Login Start")
    if not facts:
        continue
    print(sys.argv[2], json.dumps(facts, ensure_ascii=False, sort_keys=True))
    sys.exit(0 if facts.get("seen") == {} and facts.get("looks", 0) > 30 and facts.get("opensOnPurpose") is True else 1)
print(sys.argv[2], "no record")
sys.exit(1)
PY_LOGIN
}

# 7.53: the launcher opened over another app. Characters typed before the
# field existed reach it in order, Return and Tab typed then are dropped, AOM
# never comes to the front or shows another window, and Esc closes it. The
# Korean line and AppKit's activation are printed as found.
check_launcher_inactive() {
  python3 -I - "$OUT" "$1" <<'PY_INACTIVE' || echo "$1: launcher over another app did not take typing as expected" >> "$OUT/failures.txt"
import json, pathlib, sys
for path in sorted(pathlib.Path(sys.argv[1]).glob(sys.argv[2] + "-w*.json")):
    probe = json.loads(path.read_text()).get("launcherInactive")
    if not probe:
        continue
    print(sys.argv[2], json.dumps(probe, ensure_ascii=False, sort_keys=True))
    # What the person sees: AOM never comes to the front and shows no other
    # window; NSApp.isActive and didBecomeActive are printed above as found.
    ok = (probe.get("stage") == "done" and probe.get("frontIsAOMAtReveal") is False and
          probe.get("windowsAtReveal") == probe.get("windowsBefore") and
          probe.get("key") is True and probe.get("editor") is True and
          probe.get("openingDelivery") == [0, 36, 48, 11] and probe.get("early") == "ab" and
          probe.get("afterTyping") == "abc" and probe.get("closedByEsc") is True)
    # 7.53.4 (Astra): Kill Process on a test-only sleep. Every press before
    # the last left it running; only a plain Return pressed again after it
    # was let go ended it.
    kill = probe.get("kill") or {}
    steps = kill.get("steps") or []
    ok = ok and kill.get("screen") is True and kill.get("listed") is True and len(steps) >= 7 and \
        all(step.get("alive") is True for step in steps[:-1]) and steps[-1].get("alive") is False and \
        steps[-1].get("step") == "return-after-release" and steps[0].get("armed") is True and \
        not kill.get("failure")
    sys.exit(0 if ok else 1)
sys.exit(1)
PY_INACTIVE
}

# Consume the planner's fixed argument vectors. Read each field literally,
# including Korean phrases with spaces, without evaluating shell code.
planner="$(dirname "$0")/ui-snapshot-plan.py"
fixture_rows=""
if [ "$EXTRAS" != all ] && [ "$EXTRAS" != none ]; then
  fixture_rows="$(python3 -I "$planner" --fixture-args "$EXTRAS")" || exit 1
fi

# 7.32: SNAPSHOT_MODES picks the appearances (the workflow runs one per runner).
for mode in ${SNAPSHOT_MODES:-light dark}; do
  if [ "$LIST_ONLY" != 1 ]; then defaults write "$DOMAIN" AOMAppearance "$mode"; fi
  if [ "$TABS" != none ]; then
    for size in $SIZES; do
      for tab in $TABS; do
        args=(--aom-preview-size "$size" --aom-preview-tab "$tab" --aom-preview-activate
              --aom-preview-insights-sample --aom-preview-menubar-sample --aom-preview-sample-data)
        if [ -n "${SNAPSHOT_DESIGN_CASE:-}" ]; then
          args+=(--aom-preview-journey --aom-preview-accessibility "$SNAPSHOT_DESIGN_CASE")
        fi
        shot "tab$(printf %02d "$tab")-${size}-${mode}" "${args[@]}"
      done
    done
    if [ "$LIST_ONLY" != 1 ]; then check_menubar_sample "$mode"; fi
    if [[ " $TABS " = *" 13 "* ]]; then check_menu "tab13-*-$mode"; fi
  fi
  if [ "$EXTRAS" != all ]; then
    if wants setup-guide; then
      shot "setup-guide-${mode}" --aom-preview-tab 1 --aom-preview-size 980x652 --aom-preview-setup-guide --aom-preview-activate
    fi
    if wants system-stats; then
      shot "system-stats-${mode}" --aom-preview-tab 13 --aom-preview-size 980x652 --aom-preview-menubar-tab stats --aom-preview-activate
    fi
    if wants menu-live; then
      MIN_WINDOWS=2 shot "menu-live-$mode" --aom-preview-menubar-panel --aom-preview-menubar-sample --aom-preview-menu-live --aom-preview-journey --aom-preview-activate
      check_menu "menu-live-$mode"
    fi
    if wants menu-selection; then
      shot "menu-selection-$mode" --aom-preview-tab 13 --aom-preview-size 980x652 --aom-preview-menubar-sample --aom-preview-menu-selection --aom-preview-scroll-to menu.selected --aom-preview-journey --aom-preview-activate
      check_menu "menu-selection-$mode"
    fi
    if wants menu-customize; then
      shot "menu-customize-$mode" --aom-preview-tab 13 --aom-preview-size 980x652 --aom-preview-menubar-sample --aom-preview-menubar-tab aomMenu --aom-preview-activate
      check_menu "menu-customize-$mode"
    fi
    if wants menu-settings; then
      MIN_WINDOWS=2 shot "menu-settings-${mode}" --aom-preview-settings --aom-preview-menu-settings --aom-preview-activate
      check_menu "menu-settings-$mode"
    fi
  fi
  if [ -n "$fixture_rows" ]; then
    while IFS=$'\t' read -r -a row; do
      state="${row[0]}"
      MIN_WINDOWS="${row[1]}" shot "$state-$mode" "${row[@]:2}"
      if [ "$LIST_ONLY" != 1 ]; then
        python3 -I "$planner" --check-fixture "$OUT" "$state" "$mode" ||
          echo "$state-$mode: requested section or frame not verified" >> "$OUT/failures.txt"
      fi
    done <<< "$fixture_rows"
  fi
  if [ "$EXTRAS" != all ] && wants feedback-hud; then
    MIN_WINDOWS=2 shot "feedback-hud-$mode" --aom-preview-hud --aom-preview-tab 3 \
      --aom-preview-size 980x652 --aom-preview-activate
    if [ "$LIST_ONLY" != 1 ]; then
      python3 -I "$planner" --check-hud "$OUT" "$mode" ||
        echo "feedback-hud-$mode: HUD window, passive focus or replay not verified" >> "$OUT/failures.txt"
    fi
  fi
  if [ "$EXTRAS" != all ] && wants feedback-hud-textedit; then
    shot "feedback-hud-textedit-$mode" --aom-preview-hud-textedit --aom-preview-tab 3 \
      --aom-preview-size 980x652 --aom-preview-activate
    if [ "$LIST_ONLY" != 1 ]; then
      python3 -I "$planner" --check-hud-textedit "$OUT" "$mode" ||
        echo "feedback-hud-textedit-$mode: TextEdit focus was not verified" >> "$OUT/failures.txt"
    fi
  fi
  if wants settings; then
    MIN_WINDOWS=2 shot "settings-${mode}" --aom-preview-settings --aom-preview-activate
  fi
  if wants launcher; then
    MIN_WINDOWS=2 shot "launcher-${mode}" --aom-preview-launcher --aom-preview-activate
    if [ "$LIST_ONLY" != 1 ]; then check_launcher "launcher-${mode}"; fi
  fi
  # 7.53 (Astra's review): opened while another app is in front, keys posted
  # at once; by name only. The record is on the main window (Esc closed the
  # launcher before the picture).
  if [ "$EXTRAS" != all ] && wants launcher-inactive; then
    # 7.53.4: the probe goes on to Kill Process, so the picture waits for it.
    SNAPSHOT_DELAY=22 MIN_WINDOWS=1 shot "launcher-inactive-${mode}" --aom-preview-launcher-inactive
    if [ "$LIST_ONLY" != 1 ]; then check_launcher_inactive "launcher-inactive-${mode}"; fi
  fi
  if [ "$EXTRAS" != all ] && wants overlay-raise; then
    SNAPSHOT_DELAY=60 shot "overlay-raise-${mode}" --aom-preview-overlay-raise
    if [ "$LIST_ONLY" != 1 ]; then check_overlay_raise "overlay-raise-${mode}"; fi
  fi
  if [ "$EXTRAS" != all ] && wants login-start; then
    SNAPSHOT_DELAY=14 shot "login-start-${mode}" --aom-preview-login-start
    if [ "$LIST_ONLY" != 1 ]; then check_login_start "login-start-${mode}"; fi
  fi
  if [ "$EXTRAS" != all ]; then
    for state in launcher-results launcher-detail launcher-actions launcher-actions-filter launcher-actions-hotkey launcher-actions-alias; do
      wants "$state" || continue
      args=(--aom-preview-launcher --aom-preview-palette-query window)
      if [ "$state" = launcher-results ]; then args+=(--aom-preview-launcher-global --aom-preview-launcher-reopen); fi
      if [ "$state" = launcher-detail ]; then args+=(--aom-preview-palette-detail); fi
      case "$state" in
        launcher-actions) args+=(--aom-preview-palette-actions);;
        launcher-actions-filter) args+=(--aom-preview-palette-actions --aom-preview-action-query set);;
        launcher-actions-hotkey|launcher-actions-alias)
          args+=(--aom-preview-palette-actions --aom-preview-action-editor "${state##*-}");;
      esac
      MIN_WINDOWS=2 shot "${state}-${mode}" "${args[@]}" --aom-preview-activate
      if [ "$LIST_ONLY" != 1 ]; then check_launcher "${state}-${mode}"; fi
    done
  fi
  if wants menubarpanel; then
    MIN_WINDOWS=2 shot "menubarpanel-${mode}" --aom-preview-menubar-panel --aom-preview-menubar-sample --aom-preview-journey --aom-preview-activate
    check_menu "menubarpanel-$mode"
  fi
  if wants jobs; then
    MIN_WINDOWS=2 shot "jobs-${mode}" --aom-preview-jobs --aom-preview-activate
  fi
  if wants parts; then
    MIN_WINDOWS=2 shot "parts-${mode}" --aom-preview-parts --aom-preview-activate
    for name in agent-accounts agy folder layout new-automation new-automation-action new-automation-review rewrite run-all run-all-done steps; do
      MIN_WINDOWS=2 shot "review-$name-$mode" "--aom-preview-review-$name" --aom-preview-tab 1 --aom-preview-activate
    done
    MIN_WINDOWS=2 shot "expanded-usage-$mode" --aom-preview-menubar-panel --aom-preview-menubar-sample --aom-preview-journey --aom-preview-expanded-usage --aom-preview-activate
    MIN_WINDOWS=2 shot "menubarpanel-free-${mode}" --aom-preview-menubar-panel --aom-preview-menubar-sample --aom-preview-free-day --aom-preview-activate
  fi
  if wants new-windows; then
    for name in tables servers repositories save-open phone-scan; do
      MIN_WINDOWS=2 shot "new-${name}-${mode}" "--aom-preview-${name}" --aom-preview-activate
    done
    MIN_WINDOWS=2 shot "new-tables-estimate-${mode}" --aom-preview-tables --aom-preview-table-estimate --aom-preview-activate
  fi
  # 9.15: every page of Settings, as tall as the screen; and the panel with its month.
  if wants settings-pages; then
    for name in general appearance menuBar windows input capture clipboard automation ai shortcuts contexts modules permissions data about; do
      MIN_WINDOWS=2 shot "settings-page-${name}-${mode}" --aom-preview-settings --aom-preview-settings-width 780 --aom-preview-settings-tall --aom-preview-settings-pane "$name" --aom-preview-journey --aom-preview-activate
    done
  fi
  # The long pages from a section further down.
  if wants settings-lower; then
    for place in menuBar:panelCalendar windows:spaceSwipe input:appKeys capture:historyCapacity capture:clickIndicators automation:hyperKey automation:pointerEngine modules:moduleSettings general:windowDim general:scratchpad general:connectionAlerts general:linkRules menuBar:sensors shortcuts:freeTimes; do
      MIN_WINDOWS=2 shot "settings-lower-${place#*:}-${mode}" --aom-preview-settings --aom-preview-settings-width 780 --aom-preview-settings-tall --aom-preview-settings-pane "${place%%:*}" --aom-preview-settings-section "${place#*:}" --aom-preview-journey --aom-preview-activate
    done
  fi
  if wants panel-calendar; then
    MIN_WINDOWS=2 shot "panel-calendar-${mode}" --aom-preview-menubar-panel --aom-preview-menubar-sample --aom-preview-journey --aom-preview-activate -AOMPanelCalendarEnabled YES -AOMWorldClocks '("America/New_York","Europe/London")'
  fi
  if wants recording-editor; then
    MIN_WINDOWS=2 shot "recording-editor-${mode}" --aom-preview-recording --aom-preview-activate
  fi
  if wants utilities; then
    for name in color-studio qr fit-size snap-assist app-keys; do
      MIN_WINDOWS=2 shot "utility-${name}-${mode}" "--aom-preview-${name}" --aom-preview-activate
    done
    # Switched on by argument, so nothing is stored.
    on=()
    for key in AOMSoundOutputOrder AOMAppKeys AOMReopenClosed AOMStashWindows AOMFinderPastesPictures AOMWholeFileNames; do on+=("-$key" YES); done
    MIN_WINDOWS=2 shot "utilities-${mode}" --aom-preview-utilities --aom-preview-activate "${on[@]}"
    for name in app-updates copy-rules dialog-folders; do
      MIN_WINDOWS=2 shot "utility-${name}-${mode}" "--aom-preview-${name}" --aom-preview-activate
    done
    on=()
    for key in windowReturn workspaces fileNames downloadNotice appRest; do on+=("-AOMExtra.$key" YES); done
    MIN_WINDOWS=2 shot "utility-new-rows-${mode}" --aom-preview-new-rows --aom-preview-activate "${on[@]}"
    MIN_WINDOWS=2 shot "utility-agent-rings-${mode}" --aom-preview-agent-rings --aom-preview-activate -AOMExtra.agentLimits YES
  fi
  if wants clip-shelf; then
    MIN_WINDOWS=2 shot "clip-shelf-${mode}" --aom-clipboard-preview
  fi
  if wants settings-keys; then
    MIN_WINDOWS=2 shot "settings-keys-${mode}" --aom-preview-settings --aom-preview-settings-pane shortcuts --aom-preview-activate
  fi
  if wants capture-surfaces; then
    MIN_WINDOWS=5 shot "capture-surfaces-${mode}" --aom-preview-capture-surfaces --aom-preview-sample-data \
      --aom-preview-pointer --aom-preview-activate
  fi
  if wants island; then
    MIN_WINDOWS=2 shot "island-${mode}" --aom-preview-island --aom-preview-activate
  fi
  if wants automation-inspector; then
    shot "automation-inspector-${mode}" --aom-preview-size 1320x860 --aom-preview-tab 2 --aom-preview-activate \
      --aom-preview-sample-data --aom-preview-editor-open --aom-preview-step-inspector
    if [ "$LIST_ONLY" != 1 ]; then check_wide "automation-inspector-${mode}" "Automation" list steps inspector; fi
  fi
  if wants folderrules-inspector; then
    if [ "$LIST_ONLY" != 1 ]; then defaults write "$DOMAIN" AOMFolderRulesInspector -bool true; fi
    shot "folderrules-inspector-${mode}" --aom-preview-size 1320x860 --aom-preview-tab 9 --aom-preview-activate \
      --aom-preview-sample-data
    if [ "$LIST_ONLY" != 1 ]; then
      defaults delete "$DOMAIN" AOMFolderRulesInspector 2>/dev/null || true
      check_wide "folderrules-inspector-${mode}" "Folder Rules" list detail inspector
    fi
  fi
  if wants files-inspector; then
    shot "files-inspector-${mode}" --aom-preview-size 1320x860 --aom-preview-tab 11 --aom-preview-activate \
      --aom-preview-sample-data --aom-preview-files-selection
  fi
  if wants tool-archives; then
    MIN_WINDOWS=2 shot "tool-archives-${mode}" --aom-preview-file-tool "archives:$SAMPLES/sample.tar.xz" --aom-preview-activate
  fi
  if wants tool-convert; then
    MIN_WINDOWS=2 shot "tool-convert-${mode}" --aom-preview-file-tool "convert:$SAMPLES/Glass.aiff|$SAMPLES/Ping.aiff|$SAMPLES/Submarine.aiff" --aom-preview-activate
  fi
  if wants tool-submission; then
    for kind in over partial good; do
      MIN_WINDOWS=2 shot "tool-submission-${kind}-${mode}" --aom-preview-file-tool "submission:${kind}" --aom-preview-activate
    done
  fi
  if wants tool-returns; then
    MIN_WINDOWS=2 shot "tool-returns-receipts-${mode}" --aom-preview-file-tool "receipts:3" --aom-preview-activate
    MIN_WINDOWS=2 shot "tool-returns-quote-${mode}" --aom-preview-file-tool "quote:known" --aom-preview-activate
    MIN_WINDOWS=2 shot "tool-returns-reminder-${mode}" --aom-preview-file-tool "reminder:1" --aom-preview-activate
    MIN_WINDOWS=2 shot "tool-returns-tabs-${mode}" --aom-preview-launcher --aom-preview-palette-route sameTabs --aom-preview-activate
    MIN_WINDOWS=2 shot "tool-returns-files-${mode}" --aom-preview-launcher --aom-preview-palette-route fileReminders --aom-preview-activate
    shot "tool-returns-today-${mode}" --aom-preview-tab 1 --aom-preview-size 980x652 --aom-preview-file-reminder --aom-preview-activate
  fi
  if wants tool-compare; then
    MIN_WINDOWS=2 shot "tool-compare-${mode}" --aom-preview-file-tool "compare:$SAMPLES/before.swift|$SAMPLES/after.swift" --aom-preview-activate
    if [ "$LIST_ONLY" != 1 ]; then check_compare "tool-compare-${mode}"; fi
  fi
  if wants tool-panes; then
    MIN_WINDOWS=2 shot "tool-panes-${mode}" --aom-preview-file-tool "panes:$SAMPLES/Notes|$SAMPLES/Desktop" --aom-preview-activate
  fi
  if wants tool-pdf-empty; then
    MIN_WINDOWS=2 shot "tool-pdf-empty-${mode}" --aom-preview-file-tool "pdf-empty:sample" --aom-preview-activate
  fi
  if wants tool-cheat-empty; then
    MIN_WINDOWS=2 shot "tool-cheat-empty-${mode}" --aom-preview-file-tool "cheat-empty:sample" --aom-preview-activate
  fi
  if wants tool-twofactor; then
    MIN_WINDOWS=2 shot "tool-twofactor-${mode}" --aom-preview-file-tool "twofactor:sample" --aom-preview-activate
  fi
done
if [ "$LIST_ONLY" = 1 ]; then exit 0; fi
defaults delete "$DOMAIN" AOMAppearance 2>/dev/null || true
ls "$OUT" | wc -l
status=0
if [ -s "$OUT/failures.txt" ]; then echo "Missing windows:"; cat "$OUT/failures.txt"; status=1; fi
if [ -s "$OUT/runtime-issues.txt" ]; then echo "SwiftUI runtime issues:"; cat "$OUT/runtime-issues.txt"; status=1; fi
if [ -s "$OUT/unverified.txt" ]; then echo "Sizes not verified (window smaller than asked):"; cat "$OUT/unverified.txt"; fi
if [ -s "$OUT/sizes.txt" ]; then echo "Pictures named for the frame drawn, not the one asked:"; cat "$OUT/sizes.txt"; fi
exit "$status"
