#!/usr/bin/env bash
set -euo pipefail

# Asks the Realtime Database service to VALIDATE the generated rules, without deploying them.
#
# `firebase deploy --only database --dry-run` submits the rules to the service for validation
# (dryRun: true) and stops before any release. That catches what the local emulator may not:
# production's limits on rule length and depth. It does contact the project, so it is run by the
# owner, or by an agent only on the owner's explicit go.
#
# What makes it safe:
#   * `--dry-run` is hard-coded, not an option. There is no way to make this script release rules.
#   * It never touches database.rules.json. The rules are validated from a throwaway
#     firebase.json in a temporary folder that points straight at the generated file, so there is
#     nothing to install first and nothing to put back afterwards.
#   * The project is explicit: --project is required.
#   * It refuses to run unless the generated rules are current.
#
# Usage: validate-database-rules.sh --project <id>
# Exit codes: 0 valid, 1 rejected or a check failed, 2 usage.

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"
cd "$repo_root"

firebase_bin="${FIREBASE_BIN:-firebase}"
if ! command -v "$firebase_bin" >/dev/null 2>&1 && [ -d "$HOME/.npm-global/bin" ]; then
  export PATH="$HOME/.npm-global/bin:$PATH"
fi

usage() { sed -n '/^# Usage:/,/^# Exit codes/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; }

project=""
while [ $# -gt 0 ]; do
  case "$1" in
    --project)
      [ $# -ge 2 ] || { echo "Error: --project requires a value." >&2; usage; exit 2; }
      project="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Error: unknown argument '$1'." >&2; usage; exit 2 ;;
  esac
done
[ -n "$project" ] || { echo "Error: --project <id> is required (the project to validate against, stated explicitly)." >&2; usage; exit 2; }

if ! command -v "$firebase_bin" >/dev/null 2>&1; then
  echo "Error: firebase CLI is not installed or not on PATH (FIREBASE_BIN=${FIREBASE_BIN:-unset})." >&2
  exit 1
fi

echo "Checking the generated rules are current..."
node "$repo_root/scripts/build_database_rules.mjs" --check

rules="$repo_root/config/generated/database.rules.r2.json"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
printf '{ "database": { "rules": "%s" } }\n' "$rules" > "$work/firebase.json"

echo
echo "Validating the rules against $project (dry run: nothing is released)"
echo "  rules file: $rules"
if (cd "$work" && "$firebase_bin" deploy --only database --project "$project" --dry-run); then
  echo "The rules were accepted by the service. Nothing was deployed."
else
  echo "The rules were rejected. Nothing was deployed." >&2
  exit 1
fi
