#!/bin/bash
set -euo pipefail
APP="/Applications/All of MacOS.app"
if [ "$#" -gt 0 ]; then APP="$1"; fi
SRC="$APP/Contents/Resources/Ulanzi/com.ulanzi.aom.ulanziPlugin"
DST="$HOME/Library/Application Support/Ulanzi/UlanziDeck/Plugins/com.ulanzi.aom.ulanziPlugin"
test -f "$SRC/manifest.json" && test -f "$SRC/plugin/app.html" || { echo "Bundled Ulanzi plugin missing" >&2; exit 1; }
if [ -e "$DST" ]; then
    # Every file, not the manifest alone: a new version of a script counts too.
    if diff -rq -x .DS_Store "$SRC" "$DST" >/dev/null; then echo "Already installed: $DST"; exit 0; fi
    id() { /usr/bin/plutil -extract UUID raw -o - "$1/manifest.json" 2>/dev/null; }
    if [ -z "$(id "$SRC")" ] || [ "$(id "$SRC")" != "$(id "$DST")" ]; then
        echo "Existing Ulanzi plugin differs; refusing overwrite: $DST" >&2
        exit 2
    fi
    # The one that was there is kept, with whatever was changed in it.
    OLD="$HOME/Library/Application Support/AllOfMacOS/Ulanzi/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$(dirname "$OLD")"
    ditto "$SRC" "$DST.new"
    mv "$DST" "$OLD"
    mv "$DST.new" "$DST"
    echo "Ulanzi Deck plugin updated in: $DST"
    echo "The earlier one is kept in: $OLD"
    echo "Restart Ulanzi Studio."
    exit 0
fi
mkdir -p "$(dirname "$DST")"
ditto "$SRC" "$DST"
echo "Ulanzi Deck plugin installed in: $DST"
echo "Restart Ulanzi Studio and assign AOM Key actions."
