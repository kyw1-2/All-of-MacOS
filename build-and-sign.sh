#!/bin/bash
# Build All of MacOS from the independent SwiftPM snapshot and sign with the local user development identity.
# Preserve the certificate and bundle identifier in the designated requirement
# so TCC can recognize updates. The CDHash changes with every changed binary.
set -euo pipefail
cd "$(dirname "$0")"

# Wall clock, not CPU time. Helper work overlaps Swift; do not add the rows.
checkpoint() {
    local label="$1" elapsed="$(( SECONDS - $2 ))"
    echo "==> $label: $elapsed s"
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
        printf '| %s | %s s |\n' "$label" "$elapsed" >> "$GITHUB_STEP_SUMMARY"
    fi
}
build_start=$SECONDS
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    printf '### Release build (helpers overlap SwiftPM)\n\n| Stage | Wall time |\n|---|---:|\n' >> "$GITHUB_STEP_SUMMARY"
fi

# SwiftUI macros (@State, @Preview) ship only in the Xcode toolchain; the
# Command Line Tools toolchain has no libSwiftUIMacros, so a CLT-selected
# environment fails to compile the Views layer. Prefer Xcode when it is
# installed, without overriding a DEVELOPER_DIR the caller already chose.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

# Stable local self-signed Code Signing certificate, created in Keychain Access.
# CI passes ALLOFMACOS_SIGN_ID=- for an ad-hoc, non-distributable test build.
SIGN_ID="$("$PWD/scripts/resolve-signing-identity.sh" "${ALLOFMACOS_SIGN_ID:-AOM Dev}")"
APP="build/All of MacOS.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
BINARY_NAME="AllOfMacOS"

# 7.32.2 (release timing, docs/design-7.32.md §6): the bundle's skeleton, its
# Info.plist and icon come first, and the helper tools (ScriptRunner XPC, the
# hardware helper, the WebP codec, the three annotation extensions) build in the
# background while the app compiles. They took about 100 s after the app's
# build and now finish inside it.
echo "==> Assembling app bundle at $APP"
rm -rf "$APP"
mkdir -p "$MACOS"
cp AllOfMacOS/App/Info.plist "$CONTENTS/Info.plist"
if git rev-parse --verify HEAD >/dev/null 2>&1; then
    SOURCE_REVISION="$(git rev-parse HEAD)"
    /usr/libexec/PlistBuddy -c "Add :AOMSourceRevision string $SOURCE_REVISION" "$CONTENTS/Info.plist"
    if [ -n "$(git status --porcelain --untracked-files=normal)" ]; then
        /usr/libexec/PlistBuddy -c 'Add :AOMSourceDirty bool true' "$CONTENTS/Info.plist"
    else
        /usr/libexec/PlistBuddy -c 'Add :AOMSourceDirty bool false' "$CONTENTS/Info.plist"
    fi
fi
# SwiftPM excludes asset catalogs. Package the same complete icon set used by Xcode.
ICON_SET="$PWD/AllOfMacOS/Assets.xcassets/AppIcon.appiconset"
ICON_WORK="$(mktemp -d)"
SIDE_LOG="$ICON_WORK/helpers.log"
SIDE_PID=""
trap 'rm -rf "$ICON_WORK"; if [ -n "$SIDE_PID" ]; then kill "$SIDE_PID" 2>/dev/null || true; fi' EXIT
mkdir -p "$ICON_WORK/AppIcon.iconset" "$CONTENTS/Resources"
cp "$ICON_SET"/icon_*.png "$ICON_WORK/AppIcon.iconset/"
iconutil -c icns "$ICON_WORK/AppIcon.iconset" -o "$CONTENTS/Resources/AppIcon.icns"
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$CONTENTS/Info.plist"

echo "==> Helper tools (in the background)"
(
    helper_start=$SECONDS
    "$PWD/XPC/build-runner.sh" "$CONTENTS" "$SIGN_ID"
    bash "$PWD/HardwareHelper/build-helper.sh" "$CONTENTS" "$SIGN_ID"
    # 7.56: CI asks for the codec here (AOM_WEBP_BUILD_TARGET), beside the
    # app's compile, instead of in a step before it (26 s on the critical path).
    if [ -n "${AOM_WEBP_BUILD_TARGET:-}" ]; then
        bash "$PWD/scripts/build-webp.sh" "${AOM_WEBP_ROOT:?}" "$AOM_WEBP_BUILD_TARGET" arm64
    fi
    bash "$PWD/scripts/bundle-webp.sh" "$CONTENTS" "$SIGN_ID"
    bash "$PWD/scripts/bundle-annotation-preview.sh" "$CONTENTS" "$SIGN_ID"
    checkpoint "Helpers, extensions and WebP bundling (parallel)" "$helper_start"
) > "$SIDE_LOG" 2>&1 &
SIDE_PID=$!

echo "==> swift build (release; limited parallelism)"
SCRATCH="${ALLOFMACOS_SCRATCH_PATH:-$PWD/.build}"
# 9.5.2: the app is compiled file by file, on every core, instead of as one
# whole on one of them: 813 s against 2,057 s (docs/design-9.5.2-build.md).
# Only SwiftPM's own engine can do that, and Xcode 27 calls it deprecated: a
# toolchain without it builds as before, and so does a run with the release's
# compiler cache, which is written for the other engine's files.
engine=()
compile_mode="as one whole"
if [ "${ALLOFMACOS_COMPILE:-files}" = files ] && [ "${ALLOFMACOS_RELEASE_CACHE:-disabled}" = disabled ] \
    && [[ "$(swift build --help 2>/dev/null)" == *" native "* ]]; then
    engine=(--build-system native)
    export AOM_COMPILE_BY_FILE=1
    compile_mode="file by file"
fi
echo "==> The app is compiled $compile_mode"
compile_release() {
    swift build ${engine[@]+"${engine[@]}"} -c release --scratch-path "$SCRATCH" -j "${ALLOFMACOS_BUILD_JOBS:-2}" || return $?
    # The cache excludes the executable. Even an apparently successful
    # incremental build must actually recreate a nonempty linked product.
    BIN="$(swift build ${engine[@]+"${engine[@]}"} -c release --scratch-path "$SCRATCH" --show-bin-path)/AllOfMacOS" || return $?
    if [ ! -s "$BIN" ] || [ ! -x "$BIN" ]; then
        echo "SwiftPM did not produce a release executable" >&2
        return 1
    fi
}
swift_start=$SECONDS
status=0
compile_release || status=$?
if [ "$status" -ne 0 ]; then
    checkpoint "SwiftPM (failed attempt)" "$swift_start"
    # A partial or incompatible compiler cache must never supply a product
    # after a failed build. Only discard this job's dedicated scratch tree.
    case "${ALLOFMACOS_RELEASE_CACHE:-}" in
        exact|core-only)
            if [ "${GITHUB_ACTIONS:-}" != true ] || [ "$SCRATCH" != "$PWD/build/ci-signed-spm" ]; then
                exit "$status"
            fi
            echo "::warning::Warm SwiftPM build failed; retrying once with no restored compiler state."
            rm -rf "$SCRATCH"
            swift_start=$SECONDS
            compile_release
            checkpoint "SwiftPM (cold retry)" "$swift_start"
            ;;
        *) exit "$status" ;;
    esac
else
    checkpoint "SwiftPM ($compile_mode, including link)" "$swift_start"
fi

wait_start=$SECONDS
if ! wait "$SIDE_PID"; then
    SIDE_PID=""
    cat "$SIDE_LOG"
    echo "ERROR: a helper tool failed to build" >&2
    exit 1
fi
SIDE_PID=""
cat "$SIDE_LOG"
checkpoint "Wait for helpers after SwiftPM" "$wait_start"

echo "==> App binary"
cp "$BIN" "$MACOS/$BINARY_NAME"
# SwiftPM's build records the deployment target (14.0) as the SDK version, so
# macOS 26 and later ran AOM in its compatibility appearance: no Liquid Glass
# toolbar, sidebar or controls. Record the SDK the binary was built with; the
# minimum system version stays the Info.plist's.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || true)"
MIN_SYSTEM="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' AllOfMacOS/App/Info.plist 2>/dev/null || echo 14.0)"
if [ -n "$SDK_VERSION" ]; then
    xcrun vtool -set-build-version macos "$MIN_SYSTEM" "$SDK_VERSION" -replace \
        -output "$MACOS/$BINARY_NAME.sdk" "$MACOS/$BINARY_NAME" 2>/dev/null
    mv "$MACOS/$BINARY_NAME.sdk" "$MACOS/$BINARY_NAME"
    echo "==> Recorded build SDK macOS $SDK_VERSION (minimum $MIN_SYSTEM)"
fi
# 7.29 (audit §4.3): the symbol table was 60 of the binary's 93 MB. The
# debug symbols go to a dSYM first (kept by release.yml for symbolicating
# crash reports), then local symbols are stripped (93 → 34 MB, measured on
# 7.28.1). AOM looks up no symbol of its own with dlsym, only frameworks'.
if [ "${ALLOFMACOS_STRIP:-1}" = "1" ]; then
    symbols_start=$SECONDS
    DSYM_DIR="$PWD/build/dsym"
    rm -rf "$DSYM_DIR"
    mkdir -p "$DSYM_DIR"
    xcrun dsymutil "$MACOS/$BINARY_NAME" -o "$DSYM_DIR/AllOfMacOS.dSYM"
    xcrun strip -x "$MACOS/$BINARY_NAME"
    checkpoint "dSYM and strip" "$symbols_start"
    echo "==> dSYM at $DSYM_DIR/AllOfMacOS.dSYM; local symbols stripped ($(stat -f %z "$MACOS/$BINARY_NAME") bytes)"
fi

mkdir -p "$CONTENTS/Resources/bin"
# AppleScript dictionary (Info.plist OSAScriptingDefinition).
cp "$PWD/AllOfMacOS/App/AllOfMacOS.sdef" "$CONTENTS/Resources/AllOfMacOS.sdef"
cp "$PWD/scripts/aomctl.py" "$CONTENTS/Resources/bin/aomctl"
chmod 755 "$CONTENTS/Resources/bin/aomctl"
# Official Ulanzi Studio companion plugin (macOS, no direct HID takeover).
mkdir -p "$CONTENTS/Resources/Ulanzi"
ditto "$PWD/Extensions/Ulanzi/com.ulanzi.aom.ulanziPlugin" \
    "$CONTENTS/Resources/Ulanzi/com.ulanzi.aom.ulanziPlugin"

sign_start=$SECONDS
echo "==> Codesigning with '$SIGN_ID'"
codesign --force --sign "$SIGN_ID" \
    --entitlements AllOfMacOS/AllOfMacOS.entitlements \
    "$APP"

echo "==> Verifying"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E "Identifier|TeamIdentifier|Authority" || true
codesign --verify --deep --strict "$APP" 2>&1

checkpoint "App signing and verification" "$sign_start"
checkpoint "Build and sign total" "$build_start"
echo "==> Done: $APP"
echo "    Install separately to avoid overwriting an existing application"

# CI uses ad-hoc signing for disposable test artifacts. Only a local AOM Dev
# identity can publish to the private development release channel.
# Set ALLOFMACOS_SKIP_AUTO_RELEASE=1 to build without publishing.
skip_auto_release="$(printenv ALLOFMACOS_SKIP_AUTO_RELEASE || true)"
if [ "$SIGN_ID" != "-" ] && [ "$skip_auto_release" != "1" ] && [ "${CI:-false}" != "true" ]; then
    echo "==> Packaging and publishing verified AOM Dev DMG"
    if bash "$PWD/scripts/publish-dmg.sh" --from-build; then
        echo "==> DMG uploaded to the private GitHub development release"
        # One-time historical import. Failures leave the marker unset for retry.
        if [ ! -f "$PWD/build/.aom-historical-release-imported" ]; then
            if bash "$PWD/scripts/publish-dmg.sh" --import-existing; then
                touch "$PWD/build/.aom-historical-release-imported"
            else
                echo "WARNING: Historical DMG import incomplete; will retry on the next build." >&2
            fi
        fi
    else
        echo "WARNING: Application was built and signed, but GitHub publishing failed." >&2
        echo "         Check gh auth, network and release permissions; no build output was deleted." >&2
    fi
fi

