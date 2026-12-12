#!/usr/bin/env bash
# Runs assay's whole-project gate: assay's rules, the SDK lints and the
# compiler. It replaces `flutter analyze`, which can exit before assay's
# analyzer plugin finishes checking the root package. See
# https://assay-docs.vercel.app.
#
# The gate also runs assay's cross-file checks (duplicated and unused code)
# and project-file checks (the Android and iOS config), and this script runs
# its asset checks, but assay reports their findings without failing on
# them. So the script reads both JSON reports and fails on any finding.
#
# The assay command is installed at the assay_lints version in pubspec.lock,
# so the command and the analyzer plugin always match. Extra arguments go to
# `assay gate`, for example `--reporter console --reporter github` in CI; the
# --reporter and --color arguments among them go to the asset checks too.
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

report_dir=".dart_tool/assay/reports"
mkdir -p "$report_dir"
gate_json="$report_dir/gate-script.json"
assets_json="$report_dir/assets-script.json"
# A report left by an earlier run must not be read as this run's.
rm -f "$gate_json" "$assets_json"

gate_args=("$@")
shared_args=()
while (($#)); do
  case "$1" in
    --reporter=* | --color=*) shared_args+=("$1") ;;
    --reporter | --color)
      # A flag with no value is passed on alone, for assay to reject.
      shared_args+=("$1")
      if (($# > 1)); then
        shared_args+=("$2")
        shift
      fi
      ;;
  esac
  shift
done
# A --reporter replaces the console default, so keep the console when the
# caller chose no reporter.
if [[ " ${shared_args[*]-} " != *" --reporter"* ]]; then
  shared_args+=(--reporter console)
  gate_args+=(--reporter console)
fi

gate_status=0
"$pub_bin/assay" gate "${gate_args[@]}" --reporter "json:$gate_json" || gate_status=$?
if [[ ! -s "$gate_json" ]]; then
  # The gate stopped before judging anything (a usage or configuration error).
  exit "$gate_status"
fi
"$pub_bin/assay" assets "${shared_args[@]}" --reporter "json:$assets_json"

findings_status=0
python3 - "$gate_json" "$assets_json" <<'PY' || findings_status=$?
import json
import sys

gate = json.load(open(sys.argv[1]))["summary"]
assets = json.load(open(sys.argv[2]))["summary"]
findings = {
    "cross-file": gate.get("crossFile", 0),
    "project-file": gate.get("projectFile", 0),
    "asset": assets["blocking"] + assets["advisory"],
}
failed = {kind: count for kind, count in findings.items() if count}
for kind, count in failed.items():
    print(f"assay-gate: {count} {kind} finding(s), listed above.", file=sys.stderr)
sys.exit(1 if failed else 0)
PY

# The gate's own exit code wins, so a usage or crash code is not hidden.
if ((gate_status != 0)); then
  exit "$gate_status"
fi
exit "$findings_status"
