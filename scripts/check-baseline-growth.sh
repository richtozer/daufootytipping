#!/usr/bin/env bash
# Fails when assay_baseline.json holds an entry that it did not hold at the
# given commit: the baseline only shrinks unless the maintainer grows it.
# The assay gate reports growth but does not fail on it, and its change gate
# ignores the baseline in changed files, so neither can check this.
#
# Usage: scripts/check-baseline-growth.sh <commit>
# CI passes the commit before the push. A push in which the maintainer grew
# the baseline on purpose fails here once; the next push compares with it.
set -euo pipefail

before="${1:?usage: scripts/check-baseline-growth.sh <commit>}"
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

if ! git cat-file -e "$before^{commit}" 2>/dev/null; then
  if ! git fetch --no-tags --depth=1 origin "$before"; then
    echo "Cannot fetch $before, the commit to compare with (was the branch force-pushed?)." >&2
    exit 1
  fi
fi

fingerprints() { jq -r '.entries[].fingerprint' | sort -u; }

if ! git cat-file -e "$before:assay_baseline.json" 2>/dev/null; then
  echo "$before has no assay_baseline.json: nothing to compare with."
  exit 0
fi

added="$(comm -13 \
  <(git show "$before:assay_baseline.json" | fingerprints) \
  <(fingerprints < assay_baseline.json))"

if [[ -n "$added" ]]; then
  count="$(wc -l <<< "$added" | tr -d ' ')"
  echo "assay_baseline.json gained $count entries since $before:" >&2
  jq -r --argjson added "$(jq -R . <<< "$added" | jq -s .)" \
    '.entries[] | select(.fingerprint as $f | $added | index($f)) | "  \(.rule)  \(.file)"' \
    assay_baseline.json >&2
  echo "Fix the violations instead. Only the maintainer grows the baseline." >&2
  exit 1
fi

echo "assay_baseline.json did not grow since $before."
