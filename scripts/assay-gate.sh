#!/usr/bin/env bash
# Runs assay's whole-project gate: assay's rules, the SDK lints and the
# compiler. It replaces `flutter analyze`, which can exit before assay's
# analyzer plugin finishes checking the root package. See
# https://assay-docs.vercel.app.
#
# The assay command is installed at the assay_lints version in pubspec.lock,
# so the command and the analyzer plugin always match. Extra arguments go to
# `assay gate`, for example `--reporter console --reporter github` in CI.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

assay_version="$(awk '/^  assay_lints:/{found=1} found && /version:/{gsub(/"/, "", $2); print $2; exit}' pubspec.lock)"
if [[ -z "$assay_version" ]]; then
  echo "assay_lints is missing from pubspec.lock: run flutter pub get." >&2
  exit 1
fi

pub_bin="${PUB_CACHE:-$HOME/.pub-cache}/bin"
if ! dart pub global list | grep -qx "assay_cli $assay_version"; then
  dart pub global activate assay_cli "$assay_version"
fi

"$pub_bin/assay" gate "$@"
