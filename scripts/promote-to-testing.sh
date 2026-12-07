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

if [ "$(git rev-parse --abbrev-ref HEAD)" != "development" ]; then
  echo "Error: this script must be run from the 'development' branch."
  exit 1
fi

if ! git show-ref --verify --quiet refs/heads/testing; then
  echo "Error: local 'testing' branch does not exist."
  exit 1
fi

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

echo "Step 2a: Fetching latest refs from origin..."
git fetch origin development testing

if ! git show-ref --verify --quiet refs/remotes/origin/development; then
  echo "Error: remote branch 'origin/development' does not exist."
  exit 1
fi
if ! git show-ref --verify --quiet refs/remotes/origin/testing; then
  echo "Error: remote branch 'origin/testing' does not exist."
  exit 1
fi

if git merge-base --is-ancestor development origin/development; then
  if [ "$(git rev-parse development)" != "$(git rev-parse origin/development)" ]; then
    echo "Step 2b: Fast-forwarding development from origin/development..."
    git merge --ff-only origin/development
  fi
elif git merge-base --is-ancestor origin/development development; then
  echo "Step 2b: development is ahead of origin/development."
else
  echo "Error: development has diverged from origin/development. Reconcile first."
  exit 1
fi

switched_to_testing=0
cleanup() {
  if [ "$switched_to_testing" -eq 1 ]; then
    git checkout development >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

echo "Step 3: Merging development into testing..."
git checkout testing
switched_to_testing=1

if git merge-base --is-ancestor testing origin/testing; then
  if [ "$(git rev-parse testing)" != "$(git rev-parse origin/testing)" ]; then
    echo "Step 3a: Fast-forwarding testing from origin/testing..."
    git merge --ff-only origin/testing
  fi
elif git merge-base --is-ancestor origin/testing testing; then
  echo "Step 3a: testing is ahead of origin/testing."
else
  echo "Error: testing has diverged from origin/testing. Reconcile first."
  exit 1
fi

git merge --no-edit development

echo "Step 4: Deploying Firebase Hosting preview channel 'test-web'..."
firebase hosting:channel:deploy test-web --expires 30d

echo "Step 5: Switching back to development..."
git checkout development
switched_to_testing=0

echo "Step 6: Bumping build number..."
"$repo_root/scripts/bump_build_number.sh"

new_version="$(awk '/^version:/{print $2; exit}' "$repo_root/pubspec.yaml")"

echo "Step 7: Committing bumped version..."
git add "$repo_root/pubspec.yaml"
git commit -m "chore(version): bump build number to ${new_version}"

echo "Step 8: Pushing testing and development to origin..."
git push origin testing development

echo "Step 9: Done."
echo "Merged development -> testing, deployed preview channel 'test-web', returned to development, committed version ${new_version}, and pushed both branches."
echo "The testing push will now trigger the Android Play workflow and deploy the testing build to the Google Play internal track."

echo
echo "=============================================================="
echo "REMINDER: Cloud Functions were NOT deployed."
echo "=============================================================="
echo "This script only promotes the client and the 'test-web' hosting"
echo "preview channel. The backend still runs whatever was last deployed"
echo "to $(firebase use 2>/dev/null | head -1 | tr -d '\r')."
echo
echo "If this promote contains function changes the testing build needs,"
echo "deploy them deliberately:"
echo
echo "    scripts/deploy-functions.sh                 # both codebases"
echo "    scripts/deploy-functions.sh --only dart     # functions_dart only"
echo "    scripts/deploy-functions.sh --only default  # TypeScript only"
echo
echo "That deploys to PRODUCTION - Firebase Functions have no preview"
echo "channel, so testers and real users share one backend. Function"
echo "changes must stay backward compatible with the client on main."
echo "=============================================================="
