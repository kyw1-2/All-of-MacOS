#!/bin/bash
# Local automatic updates from PRIVATE GitHub Releases; uses the owner's gh login.
# Intentionally never downloads or executes an unauthenticated URL or unpinned signer.
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
umask 077
REPO="kyw1-2/All-of-MacOS"
APP="/Applications/All of MacOS.app"
HELPER="Contents/XPCServices/ScriptRunner.xpc"
PB="/usr/libexec/PlistBuddy"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATE="$HOME/Library/Application Support/AllOfMacOS/AutoUpdate"
mkdir -p "$STATE"
# The lock is the system's and ends with the process that holds it. A folder
# stood for it, and one left by a power cut stopped every later update.
if [ -z "${AOM_UPDATE_LOCKED:-}" ]; then
  code=0
  AOM_UPDATE_LOCKED=1 /usr/bin/lockf -s -k -t 0 "$STATE/update.lock" /bin/bash "$0" "$@" || code=$?
  if [ "$code" = 75 ]; then echo "Another update attempt is active."; exit 0; fi
  exit "$code"
fi
TMP="$(mktemp -d -t aom-autoupdate)"
STAGE="/Applications/.All-of-MacOS-update-$$.app"
MOUNT="$TMP/mount"
mounted=0
cleanup() {
  if [ "$mounted" = 1 ]; then hdiutil detach -quiet "$MOUNT" >/dev/null 2>&1 || true; fi
  if [ -d "$STAGE" ]; then rm -rf "$STAGE"; fi
  rm -rf "$TMP"
}
trap cleanup EXIT
mkdir -p "$MOUNT"
mode="${1:---check}"
if [ "$mode" = "--self-test" ]; then
  command -v gh >/dev/null
  gh auth status -h github.com >/dev/null 2>&1
  test -d "$APP"
  codesign --verify --deep --strict "$APP"
  echo "SELF_TEST_OK: gh authenticated, existing app signature valid"
  exit 0
fi
[ "$mode" = "--check" ] || { echo "Usage: $0 [--check|--self-test]" >&2; exit 2; }
command -v gh >/dev/null || { echo "gh not installed; skip auto-update" >&2; exit 3; }
gh auth status -h github.com >/dev/null 2>&1 || { echo "gh login unavailable; skip auto-update" >&2; exit 3; }
test -d "$APP" || { echo "App is not installed at $APP" >&2; exit 4; }
codesign --verify --deep --strict "$APP"
gh api "repos/$REPO/releases/latest" > "$TMP/release.json"
python3 - "$TMP/release.json" "$TMP/metadata" <<'PY'
import json, re, sys
d=json.load(open(sys.argv[1]))
tag=d.get("tag_name","")
match=re.fullmatch(r"aom(?:-dev)?-v([0-9]+(?:\.[0-9]+){1,3})-b([0-9]+)-[A-Za-z0-9]+",tag)
if not match: raise SystemExit("Rejected unrecognized release tag")
all_dmgs=[a for a in d.get("assets",[]) if a.get("name","").endswith(".dmg")]
# A release may contain both a locally uploaded test DMG and the CI-signed
# canonical DMG. Never choose an arbitrary first asset when two are present.
canonical=[a for a in all_dmgs if a["name"].endswith("-AOM-Dev.dmg")]
assets=canonical if len(canonical)==1 else all_dmgs
if len(assets)!=1: raise SystemExit("Could not identify one canonical CI-signed DMG asset")
name=assets[0]["name"]; digest=assets[0].get("digest","")
if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*\.dmg",name) or ".." in name:
 raise SystemExit("Rejected asset name")
if not re.fullmatch(r"sha256:[0-9a-f]{64}",digest):
 raise SystemExit("Release is missing a verifiable GitHub SHA-256 digest")
with open(sys.argv[2],"w") as f:
 for v in (tag,match.group(1),match.group(2),name,digest.split(":",1)[1]):f.write(str(v)+"\n")
PY
{
  IFS= read -r tag
  IFS= read -r remote_version
  IFS= read -r remote_build
  IFS= read -r name
  IFS= read -r digest
} < "$TMP/metadata"
# A manual release delivery can constrain this invocation to exactly the CI
# revision it reviewed. Normal background updates still follow the latest
# eligible release; a racing publication must not change the requested install.
if [ -n "${AOM_EXPECT_RELEASE_SHA:-}" ]; then
  [[ "$AOM_EXPECT_RELEASE_SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid expected release revision" >&2; exit 4; }
  [ "$tag" = "aom-v${remote_version}-b${remote_build}-g${AOM_EXPECT_RELEASE_SHA:0:12}" ] ||
    { echo "Latest release is not the requested revision; nothing installed" >&2; exit 4; }
fi
installed_version="$("$PB" -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
installed_build="$("$PB" -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
decision="$(python3 - "$installed_version" "$installed_build" "$remote_version" "$remote_build" <<'PY'
import sys
old_v,old_b,new_v,new_b=sys.argv[1:]
try:
 # Pad before comparing: 6.3 and 6.3.0 are the same version, so the build
 # number decides (Codex F17: 6.3 build 10 vs 6.3.0 build 11 read up-to-date).
 old=tuple(int(x) for x in old_v.split(".")); old=old+(0,)*(4-len(old))
 new=tuple(int(x) for x in new_v.split(".")); new=new+(0,)*(4-len(new))
 newer=new > old
 if new == old and old_b.isdecimal() and new_b.isdecimal():
  newer=int(new_b)>int(old_b)
 print("update" if newer else "up-to-date")
except (ValueError,TypeError): raise SystemExit("Invalid version")
PY
)"
echo "Installed $installed_version ($installed_build); latest $remote_version ($remote_build): $decision"
[ "$decision" = "update" ] || exit 0
gh release download "$tag" --repo "$REPO" --pattern "$name" --dir "$TMP" --clobber
[ "$(shasum -a 256 "$TMP/$name" | awk '{print $1}')" = "$digest" ] || { echo "DMG digest mismatch" >&2; exit 5; }
hdiutil verify "$TMP/$name" >/dev/null
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$TMP/$name"
mounted=1
newapp="$MOUNT/All of MacOS.app"
test -d "$newapp" || { echo "No AOM bundle in DMG" >&2; exit 6; }
test "$("$PB" -c 'Print :CFBundleIdentifier' "$newapp/Contents/Info.plist")" = 'com.kyw.allofmacos'
test "$("$PB" -c 'Print :CFBundleShortVersionString' "$newapp/Contents/Info.plist")" = "$remote_version"
test "$("$PB" -c 'Print :CFBundleVersion' "$newapp/Contents/Info.plist")" = "$remote_build"
codesign --verify --deep --strict "$newapp"
if [ -n "${AOM_EXPECT_RELEASE_SHA:-}" ]; then
  [ "$("$PB" -c 'Print :AOMSourceRevision' "$newapp/Contents/Info.plist")" = "$AOM_EXPECT_RELEASE_SHA" ] &&
    [ "$("$PB" -c 'Print :AOMSourceDirty' "$newapp/Contents/Info.plist")" = "false" ] ||
    { echo "Signed DMG does not contain the requested clean source revision" >&2; exit 7; }
fi
test -d "$newapp/$HELPER"
codesign --verify --strict "$newapp/$HELPER"
# Compare the exact embedded leaf certificates (not just the easily duplicated CN).
signer() {
  local src="$1" out="$2"
  ( cd "$out"; codesign -d --extract-certificates "$src" >/dev/null 2>&1 )
  test -s "$out/codesign0"
  shasum -a 256 "$out/codesign0" | awk '{print $1}'
}
mkdir -p "$TMP/cert-installed" "$TMP/cert-new" "$TMP/cert-helper"
old_cert="$(signer "$APP" "$TMP/cert-installed")"
new_cert="$(signer "$newapp" "$TMP/cert-new")"
helper_cert="$(signer "$newapp/$HELPER" "$TMP/cert-helper")"
[ "$old_cert" = "$new_cert" ] && [ "$new_cert" = "$helper_cert" ] ||
  { echo "Refusing an update signed with a different identity" >&2; exit 7; }
ditto "$newapp" "$STAGE"
codesign --verify --deep --strict "$STAGE"
# Keep a roll-back copy; do not touch the current installation until validation passed.
backup="$STATE/previous-$installed_version-$installed_build.app"
if [ -e "$backup" ]; then
  backup="$STATE/previous-$installed_version-$installed_build-$(date +%s).app"
fi
aom_pids() {
  local matches status=0
  matches="$(pgrep -f '^/Applications/All of MacOS.app/Contents/MacOS/AllOfMacOS$')" || status=$?
  case "$status" in
    0) printf '%s\n' "$matches" ;;
    1) return 0 ;;
    *) return "$status" ;;
  esac
}
postpone_unverified_stop() {
  echo "Could not check whether AOM stopped; update postponed safely" >&2
  exit 8
}

# Ask running app to exit cleanly, then require it to be stopped before replacing.
osascript -e 'tell application id "com.kyw.allofmacos" to quit' >/dev/null 2>&1 || true
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  pids="$(aom_pids)" || postpone_unverified_stop
  [ -n "$pids" ] || break
  sleep 1
done
pids="$(aom_pids)" || postpone_unverified_stop
if [ -n "$pids" ]; then
  echo "App is still running; update postponed safely" >&2
  exit 8
fi
mv "$APP" "$backup"
if ! mv "$STAGE" "$APP"; then
  mv "$backup" "$APP"
  echo "Install failed; old app restored" >&2
  exit 9
fi
if ! codesign --verify --deep --strict "$APP"; then
  mv "$APP" "$STATE/failed-$(date +%s).app"
  mv "$backup" "$APP"
  echo "Verification failed; old app restored" >&2
  exit 9
fi
# 7.53.8 (A60): the replacement, the launch request and the running
# version are separate results. Only a running new version is "UPDATED".
echo "INSTALLED $installed_version ($installed_build) -> $remote_version ($remote_build); previous copy: $backup"
if ! open -a "$APP"; then
  echo "LAUNCH-FAILED: open \"$APP\" by hand; the previous version is at $backup" >&2
  exit 10
fi
running=""
for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  pids="$(aom_pids)" || {
    echo "LAUNCH-UNCONFIRMED: the new version was installed but the process check failed" >&2
    exit 11
  }
  pid="${pids%%$'\n'*}"
  if [ -n "$pid" ]; then
    exe="$(ps -p "$pid" -o comm= 2>/dev/null || true)"
    case "$exe" in "/Applications/All of MacOS.app/"*) running="$pid";; esac
    [ -n "$running" ] && break
  fi
  sleep 1
done
if [ -z "$running" ]; then
  echo "LAUNCH-UNCONFIRMED: the new version was installed but isn't running yet; open \"$APP\" by hand" >&2
  exit 11
fi
echo "UPDATED $installed_version ($installed_build) -> $remote_version ($remote_build), running as $running"
