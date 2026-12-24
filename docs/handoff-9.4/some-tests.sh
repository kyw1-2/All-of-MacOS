#!/bin/bash
# some-tests.sh "TestClassA|TestClassB" [name]: builds the working tree on CI and runs only the named
# tests, twice. It pushes a throwaway branch ci/commits-<name> made of the last commit, what isn't
# committed yet, commit-builds.yml and the names; your own branch and index stay as they are.
# A run is green even when tests fail: read its log (gh run view <id> --log | grep -aE "error:|Executed").
# The two files it adds never go to main.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
branch="ci/commits-${2:-x}"; last="$(git rev-parse HEAD)"; here=docs/handoff-9.4
export GIT_INDEX_FILE="$(mktemp -u "${TMPDIR:-/tmp}/some-tests.XXXXXX")"
git read-tree "$last"; git add -A .
yml="$(git hash-object -w "$here/commit-builds.yml")"; names="$(printf '%s\n' "$1" | git hash-object -w --stdin)"
git update-index --add --cacheinfo "100644,$yml,.github/workflows/commit-builds.yml"
git update-index --add --cacheinfo "100644,$names,.github/some-tests"
tree="$(git write-tree)"; rm -f "$GIT_INDEX_FILE"; unset GIT_INDEX_FILE
tip="$(printf 'ci: some tests\n' | git commit-tree "$tree" -p "$last")"
git push -q -f origin "$tip:refs/heads/$branch"
echo "$branch at $tip: gh run list --branch $branch --limit 1"
