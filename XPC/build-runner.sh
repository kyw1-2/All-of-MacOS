#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
minos="$(bash "$ROOT/scripts/aom-min-macos.sh")"
CONTENTS="${1:?Usage: build-runner.sh Contents [signing-identity]}"
SIGN_ID="$("$ROOT/scripts/resolve-signing-identity.sh" "${2:-${ALLOFMACOS_SIGN_ID:-AOM Dev}}")"
HELPER="$CONTENTS/XPCServices/ScriptRunner.xpc"
mkdir -p "$HELPER/Contents/MacOS"
# 7.27: the same architectures as the hardware helper (ARCHS, default this
# Mac's), with the SDK named, combined with lipo.
SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCHES="${ARCHS:-$(uname -m)}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
BINARIES=()
for ARCH in $ARCHES; do
    xcrun swiftc -O -swift-version 5 -target "$ARCH-apple-macosx${minos}" -sdk "$SDK" \
        "$ROOT/AOMCore/Services/ScriptRunnerClient.swift" "$ROOT/XPC/ScriptRunnerMain.swift" -o "$WORK/$ARCH"
    BINARIES+=("$WORK/$ARCH")
done
xcrun lipo -create "${BINARIES[@]}" -output "$HELPER/Contents/MacOS/ScriptRunner"
cp "$ROOT/XPC/Info.plist" "$HELPER/Contents/Info.plist"
codesign --force --sign "$SIGN_ID" "$HELPER"
