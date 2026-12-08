#!/usr/bin/env bash
# Run SwiftLint with the committed baseline. Same command locally and in CI.
#   Scripts/lint.sh                    lint; exit non-zero on any violation not in the baseline
#   Scripts/lint.sh --write-baseline   regenerate .swiftlint-baseline.json from the current code
#
# Baseline paths: SwiftLint 0.65.1 writes each file path RELATIVE to the working directory, and this
# script always runs from the repo root, so the baseline is the same in every checkout (macOS, the
# CI runner, a worktree). Verified 2026-12-09: a copy of the repo in another directory passes.
# If a future SwiftLint writes absolute paths (grep -c /Users .swiftlint-baseline.json), add a
# prefix rewrite here before committing a baseline.
# Needs swiftlint 0.65.x on PATH (brew install swiftlint locally; a pinned download in CI).
set -euo pipefail
cd "$(dirname "$0")/.."
BASELINE=".swiftlint-baseline.json"

command -v swiftlint >/dev/null || { echo "swiftlint not found on PATH" >&2; exit 2; }
case "$(swiftlint --version)" in
  0.65.*) ;;
  *) echo "warning: expected swiftlint 0.65.x, found $(swiftlint --version)" >&2 ;;
esac

if [ "${1:-}" = "--write-baseline" ]; then
  swiftlint lint --config .swiftlint.yml --quiet --no-cache --write-baseline "$BASELINE" >/dev/null || true
  if grep -q '"file" *: *"/' "$BASELINE"; then
    echo "error: baseline holds absolute paths; see the header of $0" >&2
    exit 1
  fi
  echo "Wrote $BASELINE ($(grep -o "\"ruleIdentifier\"" "$BASELINE" | wc -l | tr -d " ") entries)"
  exit 0
fi

# A SwiftLint without SourceKit silently skips custom_rules and reports "ok" (seen on the plain Linux runner,
# 09.12.2026). Treat that warning as a failure so lint can never pass by doing nothing.
LOG="$(mktemp)"
rc=0
swiftlint lint --config .swiftlint.yml --quiet --no-cache --strict --baseline "$BASELINE" 2>"$LOG" || rc=$?
cat "$LOG" >&2
if grep -q "Skipping enabled rule" "$LOG"; then echo "lint: custom_rules were skipped (no SourceKit); not a pass" >&2; exit 2; fi
[ "$rc" -eq 0 ] || exit "$rc"
echo "lint: ok"
