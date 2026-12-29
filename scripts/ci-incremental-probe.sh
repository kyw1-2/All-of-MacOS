#!/usr/bin/env bash
# A real same-size/same-commit-second Swift executable, reusing a debug scratch.
# Only the command-line tool inside this synthetic repo runs, never a user binary.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || exit 2
script="$(cd "$(dirname "$0")" && pwd)/ci-restore-mtimes.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git init -q
git config user.name Fixture
git config user.email fixture@example.invalid
export GIT_COMMITTER_DATE="1700000000 +0000" GIT_AUTHOR_DATE="1700000000 +0000"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Probe", targets: [.executableTarget(name: "Probe")])
SWIFT
mkdir -p Sources/Probe
echo 'print("ONE")' > Sources/Probe/main.swift
git add Package.swift Sources/Probe/main.swift
git -c commit.gpgSign=false commit -qm one
bash "$script" .build
swift build -j 2 >/dev/null
bin="$(swift build --show-bin-path)/Probe"
test "$("$bin")" = ONE
echo 'print("TWO")' > Sources/Probe/main.swift
git add Sources/Probe/main.swift; git -c commit.gpgSign=false commit -qm two
# Probe the old policy, then require the new policy to compile what HEAD contains.
bash "$script"
swift build -j 2 >/dev/null
echo "Old commit-time-only policy returned $("$bin") for new source TWO."
bash "$script" .build
swift build -j 2 >/dev/null
test "$("$bin")" = TWO
echo "Cache receipt + changed-path refresh returned TWO."
