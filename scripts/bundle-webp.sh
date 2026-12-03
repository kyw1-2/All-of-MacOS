#!/bin/bash
# Bundle the existing BSD-licensed codec; recipients do not need Homebrew.
# 7.37 (R1): release builds pass AOM_WEBP_ROOT, a libwebp that
# scripts/build-webp.sh built for the app's minimum macOS; a local build
# without it still uses Homebrew's copy.
set -euo pipefail
contents="$1"
sign_identity="${2:-AOM Dev}"
codec_root="${AOM_WEBP_ROOT:-/opt/homebrew/opt/webp}"
if [ ! -d "$codec_root" ]; then codec_root="/usr/local/opt/webp"; fi
mkdir -p "$contents/Frameworks" "$contents/Resources/Licenses"
cp "$codec_root/lib/libwebp.7.dylib" "$contents/Frameworks/libwebp.7.dylib"
cp "$codec_root/lib/libsharpyuv.0.dylib" "$contents/Frameworks/libsharpyuv.0.dylib"
cp "$codec_root/COPYING" "$contents/Resources/Licenses/libwebp.txt"
cp "$codec_root/AUTHORS" "$contents/Resources/Licenses/libwebp-authors.txt"
webp="$contents/Frameworks/libwebp.7.dylib"
sharpyuv="$contents/Frameworks/libsharpyuv.0.dylib"
install_name_tool -id '@loader_path/libsharpyuv.0.dylib' "$sharpyuv"
# Whatever name the build linked libsharpyuv by (@rpath/… from CMake, an
# absolute path from other builds) becomes the bundled copy beside it.
linked="$(otool -L "$webp" | awk '/^\t/ && $1 ~ /libsharpyuv\.0\.dylib$/ { print $1; exit }')"
if [ -n "$linked" ]; then
  install_name_tool -id '@loader_path/libwebp.7.dylib' -change "$linked" '@loader_path/libsharpyuv.0.dylib' "$webp"
else
  install_name_tool -id '@loader_path/libwebp.7.dylib' "$webp"
fi
# Nothing outside the bundle and the system may be loaded (dependency
# lines start with a tab; the file headers, with spaces in the path, don't).
foreign="$(otool -L "$webp" "$sharpyuv" | awk '/^\t/ && $1 !~ /^(@loader_path\/|\/usr\/lib\/|\/System\/)/ { print $1 }')"
if [ -n "$foreign" ]; then
  echo "error: the bundled codec loads libraries from outside the app: $foreign" >&2
  exit 1
fi
codesign --force --sign "$sign_identity" "$sharpyuv"
codesign --force --sign "$sign_identity" "$webp"
