#!/usr/bin/env bash
# Sourced by both the release packager and unsigned pre-merge compile.
# Do not reuse Swift Build's single-module compiler state in a native scratch.
aom_select_release_mode() {
    if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
        export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    fi
    engine=()
    compile_mode="toolchain-wmo"
    unset AOM_COMPILE_BY_FILE
    if [ "${ALLOFMACOS_COMPILE:-files}" = files ] && [[ "$(swift build --help 2>/dev/null)" == *" native "* ]]; then
        engine=(--build-system native)
        export AOM_COMPILE_BY_FILE=1
        compile_mode="native-files"
    fi
    echo "Release compiler: $compile_mode"
}

aom_release_build() {
    swift build ${engine[@]+"${engine[@]}"} -c release --scratch-path "$SCRATCH" "$@"
}
