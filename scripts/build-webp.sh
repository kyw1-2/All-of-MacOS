#!/bin/bash
# 7.37 (R1): libwebp for the app bundle, built from a pinned source for the
# app's own minimum macOS. 7.36 copied Homebrew's bottle, which is built for
# the runner's macOS: the DMG put a codec needing macOS 27.0 in an app that
# says it runs on 14.0.
#
#   build-webp.sh OUT_DIR [DEPLOYMENT_TARGET] [ARCHS]
#
# Leaves OUT_DIR/lib/libwebp.7.dylib, OUT_DIR/lib/libsharpyuv.0.dylib,
# OUT_DIR/COPYING and OUT_DIR/AUTHORS — the layout bundle-webp.sh reads
# through AOM_WEBP_ROOT. Fails unless the download matches its SHA-256 and
# both libraries target exactly DEPLOYMENT_TARGET.
set -euo pipefail
out="$1"
target="${2:-$(bash "$(dirname "$0")/aom-min-macos.sh")}"
archs="${3:-arm64}"
version="1.6.0"
# The upstream release tarball (the same file and digest Homebrew's formula pins).
sha256="e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564"
url="https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-${version}.tar.gz"

work="$(mktemp -d "${TMPDIR:-/tmp}/aom-webp-XXXXXX")"
trap 'rm -rf "$work"' EXIT
# Cache only upstream source (never executable objects in a signing job).
# Always verify the copy we actually unpack, including cache hits.
source_cache="${AOM_WEBP_SOURCE_CACHE:-}"
cached="${source_cache:+$source_cache/$sha256.tar.gz}"
if [ -n "$cached" ] && [ -f "$cached" ] && cp "$cached" "$work/libwebp.tar.gz" &&
   echo "$sha256  $work/libwebp.tar.gz" | shasum -a 256 -c - >/dev/null; then
  echo "Using verified WebP source from cache"
else
  curl --fail --location --silent --show-error --retry 3 --proto '=https' -o "$work/libwebp.tar.gz" "$url"
fi
echo "$sha256  $work/libwebp.tar.gz" | shasum -a 256 -c -
if [ -n "$cached" ]; then
  mkdir -p "$source_cache"
  cp "$work/libwebp.tar.gz" "$cached"
fi
tar -xzf "$work/libwebp.tar.gz" -C "$work"
src="$work/libwebp-${version}"

command -v cmake >/dev/null || { echo "cmake required in the selected build image" >&2; exit 1; }
cmake --version
cmake -S "$src" -B "$work/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$target" -DCMAKE_OSX_ARCHITECTURES="$archs" \
  -DCMAKE_INSTALL_PREFIX="$work/prefix" \
  -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=OFF -DWEBP_BUILD_DWEBP=OFF -DWEBP_BUILD_GIF2WEBP=OFF \
  -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_WEBPMUX=OFF \
  -DWEBP_BUILD_EXTRAS=OFF >/dev/null
cmake --build "$work/build" --config Release -j "$(sysctl -n hw.ncpu)" >/dev/null
cmake --install "$work/build" >/dev/null

mkdir -p "$out/lib"
# cp follows the versioned symlinks to the libraries themselves.
cp "$work/prefix/lib/libwebp.7.dylib" "$out/lib/libwebp.7.dylib"
cp "$work/prefix/lib/libsharpyuv.0.dylib" "$out/lib/libsharpyuv.0.dylib"
cp "$src/COPYING" "$src/AUTHORS" "$out/"
for lib in "$out/lib/libwebp.7.dylib" "$out/lib/libsharpyuv.0.dylib"; do
  minimum="$(vtool -show-build "$lib" | awk '/minos/{print $2; exit}')"
  echo "$(basename "$lib"): libwebp $version, macOS $minimum, $(lipo -archs "$lib")"
  if [ "$minimum" != "$target" ]; then
    echo "::error::$(basename "$lib") needs macOS $minimum, not $target"
    exit 1
  fi
done
