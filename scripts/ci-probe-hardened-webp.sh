#!/bin/bash
# CI only. Test the real WebP loader under Hardened Runtime in a disposable
# copy signed by the SAME release identity. Never re-sign or launch the shippable
# app. A negative result is evidence against rollout, not a reason to relax LV.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_OS:-} == macOS && -d ${RUNNER_TEMP:?} ]] ||
    { echo 'This experiment is for a disposable macOS CI runner only.' >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/build/All of MacOS.app"
[[ -d "$app" ]]
codesign --verify --deep --strict "$app"
codesign -d --verbose=2 "$app" 2>&1 | grep -Fx 'Authority=AOM Dev' >/dev/null
selector="$("$root/scripts/resolve-signing-identity.sh" 'AOM Dev')"
trial="$(mktemp -d "$RUNNER_TEMP/aom-hr-trial.XXXXXX")"
trap 'rm -rf "$trial"' EXIT
candidate="$trial/All of MacOS.app"
/usr/bin/ditto "$app" "$candidate"
/usr/bin/codesign --force --options runtime --sign "$selector" --entitlements "$root/AllOfMacOS/AllOfMacOS.entitlements" "$candidate"
codesign --verify --deep --strict "$candidate"
codesign -d --verbose=4 "$candidate" 2>&1 | grep -E '^CodeDirectory .*flags=.*\([^)]*runtime' >/dev/null
status=0
"$candidate/Contents/MacOS/AllOfMacOS" --aom-selftest-webp "$trial/result.json" || status=$?
{
    echo '### Hardened copy: bundled WebP compatibility (experimental)'
    if [[ "$status" -eq 0 ]] && python3 -I -c 'import json,sys; sys.exit(json.load(open(sys.argv[1])).get("success") is not True)' "$trial/result.json"; then
        echo 'Encode/decode passed with CS_RUNTIME and the release identity on this runner.'
    else
        echo "Encode/decode did **not** verify (process exit $status). Do not enable full-app hardening on this evidence."
    fi
    echo 'The published app was not re-signed. AU loading, camera, Apple Events, prior TCC grants, and hardware-helper recovery were not exercised by this check.'
} | tee -a "${GITHUB_STEP_SUMMARY:?}"
