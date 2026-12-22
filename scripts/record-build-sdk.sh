#!/bin/bash
# Records in a SwiftPM binary the SDK it was built with. SwiftPM writes the
# deployment target (macOS 14) there, and macOS 26 and later then draw the app
# in their compatibility appearance: square toolbar controls, white pop-ups
# with a blue stepper, no Liquid Glass. build-and-sign.sh does the same for the
# release; a preview picture taken without it shows controls nobody gets.
# usage: scripts/record-build-sdk.sh <binary> [minimum system]
set -euo pipefail
bin="$1"; minimum="${2:-14.0}"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
xcrun vtool -set-build-version macos "$minimum" "$sdk" -replace -output "$bin.sdk" "$bin" 2>/dev/null
mv "$bin.sdk" "$bin"
# The old signature no longer matches, and an arm64 binary needs one to run.
codesign --force --sign - "$bin" 2>/dev/null
echo "Recorded build SDK macOS $sdk (minimum $minimum) in $(basename "$bin")"
