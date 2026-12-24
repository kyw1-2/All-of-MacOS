#!/bin/bash
# clash.sh: the tips of the five 9.4 branches and which files clash when two of them
# are merged. Changes nothing: no working tree, no branch. Needs git 2.38 or later.
cd "$(git rev-parse --show-toplevel)" || exit 1
git fetch -q origin
B="duet/9.3.1-tune duet/9.4-stage duet/utilities-10 duet/utilities-20 duet/9.4-features"
for b in $B; do
  echo "$b $(git rev-parse --short=8 "origin/$b") $(git rev-list --count "origin/main..origin/$b") commits,$(git diff --shortstat "origin/main...origin/$b")"
done
echo "--- pairs"
for a in $B; do for b in $B; do
  [[ $a < $b ]] || continue
  c=$(git merge-tree --write-tree "origin/$a" "origin/$b" 2>&1 | grep -E "^CONFLICT" | sed 's/.*conflict in //;s/^CONFLICT //' | tr '\n' ';')
  echo "$a + $b: ${c:-none}"
done; done
