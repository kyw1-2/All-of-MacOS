#!/bin/bash
# 7.38: the XPC script runner, the hardware helper and the annotation app
# extensions compile app source files themselves (XPC/build-runner.sh,
# HardwareHelper/build-helper.sh, scripts/bundle-annotation-preview.sh). The
# app build and a dead-code scan of the app don't see those builds, so a
# member only they call can go without the app noticing: 7.38 removed
# ScriptRunnerKinds.command, which only the XPC runner calls, and only the
# packaged build (25 minutes in) caught it. This type-checks the same source
# sets with the same flags in seconds, so every test run catches it.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
minos="$(bash "$root/scripts/aom-min-macos.sh")"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
target="$(uname -m)-apple-macosx${minos}"

# 7.56: the seven source sets are independent, so they run side by side
# (33 s one after another on a three-core runner). Each writes its own log,
# printed in order, and any failure fails the script after all have finished.
logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT
pids=()
names=()
check() {
    local name="$1"; shift
    local log="$logs/${#pids[@]}.log"
    xcrun swiftc -typecheck -target "$target" -sdk "$sdk" "$@" > "$log" 2>&1 &
    pids+=("$!")
    names+=("$name")
}

check "XPC script runner" -swift-version 5 \
    "$root/AOMCore/Services/ScriptRunnerClient.swift" "$root/XPC/ScriptRunnerMain.swift"

sensors="$root/AOMCore/Services/SystemTools/Sensors"
battery="$root/AOMCore/Services/BatteryCare"
check "hardware helper" -swift-version 5 -D AOM_HELPER \
    "$root/AOMCore/Services/AOMPerformance.swift" \
    "$sensors/SMCValue.swift" "$sensors/SMCTransport.swift" "$sensors/HardwareReader.swift" \
    "$battery/BatteryCarePolicy.swift" "$battery/HardwareHelperProtocol.swift" \
    "$battery/SMCWriteSession.swift" "$battery/HardwareController.swift" "$battery/LidHold.swift" \
    "$root/HardwareHelper/main.swift"

annotation=("$root"/AOMCore/Models/Annotation*.swift
            "$root"/AOMCore/Models/AnnotationDocument/*.swift
            "$root/AOMCore/Models/AOMContrast.swift"
            "$root/AOMCore/Services/Core/AOMPathPolicy.swift"
            "$root/AOMCore/Services/Core/AOMRawValueID.swift"
            "$root/AOMCore/Services/AnnotationProject.swift")
check "annotation preview extension" -parse-as-library -application-extension -module-name AOMAnnotationPreview \
    "$root/Extensions/AnnotationPreview/PreviewViewController.swift" "${annotation[@]}"
check "annotation thumbnail extension" -parse-as-library -application-extension -module-name AOMAnnotationThumbnail \
    "$root/Extensions/AnnotationThumbnail/ThumbnailProvider.swift" "${annotation[@]}"
check "annotation share extension" -parse-as-library -application-extension -module-name AOMAnnotationShare \
    "$root/Extensions/AnnotationShare/ShareViewController.swift" \
    "$root/AOMCore/Services/AOMSharedImageStaging.swift"
check "Finder menu extension" -parse-as-library -application-extension -module-name AOMFinderMenu \
    "$root/Extensions/FinderMenu/FinderMenu.swift" "$root/AOMCore/Services/Files/FinderMenuPlan.swift"
check "archive preview extension" -parse-as-library -application-extension -module-name AOMArchivePreview \
    "$root/Extensions/ArchivePreview/ArchivePreview.swift" "$root/AOMCore/Services/Files/ArchivePage.swift" \
    "$root/AOMCore/Services/Files/ZipArchive.swift" "$root/AOMCore/Services/Files/AOMFileBytes.swift" \
    "$root/AOMCore/Services/Files/AOMQuarantine.swift" "$root/AOMCore/Services/Core/AOMFormatters.swift" \
    "$root/AOMCore/Services/Core/AOMPathPolicy.swift" "$root/AOMCore/Services/Jobs/AOMJobState.swift" \
    "$root/AOMCore/Services/Agents/AgentSignal.swift"
failed=0
for i in "${!pids[@]}"; do
    if wait "${pids[$i]}"; then
        echo "type-check: ${names[$i]}"
    else
        echo "type-check FAILED: ${names[$i]}"
        failed=1
    fi
    cat "$logs/$i.log"
done
[ "$failed" -eq 0 ] || exit 1
echo "type-check: all helper and extension source sets compile"
