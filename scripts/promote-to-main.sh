#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"
cd "$repo_root"

# Support user-level npm global installs when the caller's shell startup files
# have not been loaded into the current environment.
if [ -d "$HOME/.npm-global/bin" ]; then
  export PATH="$HOME/.npm-global/bin:$PATH"
fi
if [ -d "$HOME/dev/tooling/flutter/bin" ]; then
  export PATH="$HOME/dev/tooling/flutter/bin:$PATH"
fi

if [ "$(git rev-parse --abbrev-ref HEAD)" != "testing" ]; then
  echo "Error: this script must be run from the 'testing' branch."
  exit 1
fi

for branch in main development; do
  if ! git show-ref --verify --quiet "refs/heads/$branch"; then
    echo "Error: local '$branch' branch does not exist."
    exit 1
  fi
done

if ! git remote | grep -qx "origin"; then
  echo "Error: git remote 'origin' does not exist."
  exit 1
fi

if ! command -v firebase >/dev/null 2>&1; then
  echo "Error: firebase CLI is not installed or not on PATH."
  echo "PATH=$PATH"
  echo "If installed with npm, ensure the global npm bin directory is on PATH."
  exit 1
fi

if ! git diff --quiet || ! git diff --cached --quiet || [ -n "$(git ls-files --others --exclude-standard)" ]; then
  echo "Error: working tree is not clean. Commit/stash all changes (including untracked files) first."
  git status --short
  exit 1
fi

echo "Step 1: Fetching latest refs from origin..."
git fetch origin testing main development

for branch in testing main development; do
  if ! git show-ref --verify --quiet "refs/remotes/origin/$branch"; then
    echo "Error: remote branch 'origin/$branch' does not exist."
    exit 1
  fi
done

if git merge-base --is-ancestor testing origin/testing; then
  if [ "$(git rev-parse testing)" != "$(git rev-parse origin/testing)" ]; then
    echo "Step 1a: Fast-forwarding testing from origin/testing..."
    git merge --ff-only origin/testing
  fi
elif git merge-base --is-ancestor origin/testing testing; then
  echo "Step 1a: testing is ahead of origin/testing."
else
  echo "Error: testing has diverged from origin/testing. Reconcile first."
  exit 1
fi

# The script finishes on development. If it stops before reaching development,
# return to testing, where it started.
reached_development=0
cleanup() {
  if [ "$reached_development" -eq 0 ] && [ "$(git rev-parse --abbrev-ref HEAD)" != "testing" ]; then
    git checkout testing >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

echo "Step 2: Switching to main..."
git checkout main

if git merge-base --is-ancestor main origin/main; then
  if [ "$(git rev-parse main)" != "$(git rev-parse origin/main)" ]; then
    echo "Step 2a: Fast-forwarding main from origin/main..."
    git merge --ff-only origin/main
  fi
elif git merge-base --is-ancestor origin/main main; then
  echo "Step 2a: main is ahead of origin/main."
else
  echo "Error: main has diverged from origin/main. Reconcile first."
  exit 1
fi

echo "Step 3: Merging testing into main..."
git merge --no-edit testing

echo "Step 4: Deploying main to Firebase Hosting..."
firebase deploy --only hosting

echo "Step 5: Pushing main to origin..."
git push origin main

echo "Step 6: Switching to development..."
git checkout development
reached_development=1

if git merge-base --is-ancestor development origin/development; then
  if [ "$(git rev-parse development)" != "$(git rev-parse origin/development)" ]; then
    echo "Step 6a: Fast-forwarding development from origin/development..."
    git merge --ff-only origin/development
  fi
elif git merge-base --is-ancestor origin/development development; then
  echo "Step 6a: development is ahead of origin/development."
else
  echo "Error: development has diverged from origin/development. Reconcile first."
  echo "main was merged, deployed and pushed; only the patch bump on development was skipped."
  echo "You are on development."
  exit 1
fi

released_name="$(git show main:pubspec.yaml | awk '/^version:/{print $2; exit}')"
released_name="${released_name%%+*}"
development_version="$(awk '/^version:/{print $2; exit}' "$repo_root/pubspec.yaml")"
development_name="${development_version%%+*}"
development_build="${development_version##*+}"

if [ "$development_name" != "$released_name" ]; then
  echo "Step 7: development is already at ${development_name} (released ${released_name}); leaving the patch number alone."
else
  if ! [[ "$development_name" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    echo "Error: version name '${development_name}' is not MAJOR.MINOR.PATCH."
    exit 1
  fi
  next_name="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] + 1))"

  echo "Step 7: Bumping patch version on development to ${next_name}..."
  "$repo_root/scripts/bump_build_number.sh" "$next_name" "$development_build"
  git add "$repo_root/pubspec.yaml"
  git commit -m "chore(version): bump patch version to ${next_name}+${development_build}"

  echo "Step 7a: Pushing development to origin..."
  git push origin development
fi

echo "Step 8: Done."
echo "Merged testing -> main, deployed Firebase Hosting from main, pushed main to origin, and started the next patch version on development."
echo "You are now on development."
