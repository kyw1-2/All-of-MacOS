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
sdk="$(xcrun --sdk macosx --show-sdk-path)"
target="$(uname -m)-apple-macosx14.0"

check() {
    local name="$1"; shift
    echo "type-check: $name"
    xcrun swiftc -typecheck -target "$target" -sdk "$sdk" "$@"
}

check "XPC script runner" -swift-version 5 \
    "$root/AllOfMacOS/Services/ScriptRunnerClient.swift" "$root/XPC/ScriptRunnerMain.swift"

sensors="$root/AllOfMacOS/Services/SystemTools/Sensors"
battery="$root/AllOfMacOS/Services/BatteryCare"
check "hardware helper" -swift-version 5 -D AOM_HELPER \
    "$root/AllOfMacOS/Services/AOMPerformance.swift" \
    "$sensors/SMCValue.swift" "$sensors/SMCTransport.swift" "$sensors/HardwareReader.swift" \
    "$battery/BatteryCarePolicy.swift" "$battery/HardwareHelperProtocol.swift" \
    "$battery/SMCWriteSession.swift" "$battery/HardwareController.swift" \
    "$root/HardwareHelper/main.swift"

annotation=("$root"/AllOfMacOS/Models/Annotation*.swift
            "$root"/AllOfMacOS/Models/AnnotationDocument/*.swift
            "$root/AllOfMacOS/Services/Core/AOMPathPolicy.swift"
            "$root/AllOfMacOS/Services/AnnotationProject.swift")
check "annotation preview extension" -parse-as-library -application-extension -module-name AOMAnnotationPreview \
    "$root/Extensions/AnnotationPreview/PreviewViewController.swift" "${annotation[@]}"
check "annotation thumbnail extension" -parse-as-library -application-extension -module-name AOMAnnotationThumbnail \
    "$root/Extensions/AnnotationThumbnail/ThumbnailProvider.swift" "${annotation[@]}"
check "annotation share extension" -parse-as-library -application-extension -module-name AOMAnnotationShare \
    "$root/Extensions/AnnotationShare/ShareViewController.swift" \
    "$root/AllOfMacOS/Services/AOMSharedImageStaging.swift"
echo "type-check: all helper and extension source sets compile"
