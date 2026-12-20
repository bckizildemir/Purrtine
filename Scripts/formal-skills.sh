#!/bin/bash
# Run every formal skill's own check (.claude/skills/formal-*/run.sh) and fail if any fails.
#   Scripts/formal-skills.sh              every skill
#   Scripts/formal-skills.sh <filter>     only skills whose folder name contains <filter>
#
# Scripts/formal.sh only model-checks the saved .cfg files, so it stays green when the Swift code
# moves away from the model. Each run.sh also checks the model against the code: anchor lines
# the model relies on, guards read from the code into a generated cfg, and known findings that
# must still reproduce. Its exit status is the gate (0 = the known result).
#
# A run.sh that says the covered code changed since the model's sync commit is reported as a
# warning (a GitHub annotation in CI), not a failure: re-reading the model is a person's or an
# agent's job, and the anchor and guard checks still fail on a change the model relies on.
#
# Needs Java 11+, TLA2TOOLS pointing at tla2tools.jar 1.7.4 (Scripts/formal.sh downloads it), and
# zsh for run.sh files with a zsh shebang. FORMAL_SKILLS_DIR overrides the skills folder (tests).
set -uo pipefail
cd "$(dirname "$0")/.."
SKILLS_DIR="${FORMAL_SKILLS_DIR:-.claude/skills}"
FILTER="${1:-}"
export TLA2TOOLS="${TLA2TOOLS:-$HOME/.cache/tla2tools/1.7.4/tla2tools.jar}"

fail=0
count=0
for run in "$SKILLS_DIR"/formal-*/run.sh; do
  [ -f "$run" ] || continue
  name="$(basename "$(dirname "$run")")"
  case "$name" in *"$FILTER"*) ;; *) continue ;; esac
  count=$((count + 1))
  shell="$(head -1 "$run" | sed -n 's|^#! *\(/[^ ]*/\)*\([a-z]*\).*|\2|p')"
  [ -n "$shell" ] || shell=sh
  if ! command -v "$shell" >/dev/null; then
    echo "FAIL  $name: $shell not found (run.sh needs it)"
    fail=1
    continue
  fi
  out="$(mktemp)"
  start=$(date +%s)
  "$shell" "$run" >"$out" 2>&1
  rc=$?
  secs=$(( $(date +%s) - start ))
  if grep -q "COVERED CODE CHANGED" "$out"; then
    msg="$name: covered code changed since the model's sync commit; re-read the model (see its SKILL.md)"
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning::$msg"; else echo "WARN  $msg"; fi
  fi
  if [ "$rc" -eq 0 ]; then
    echo "ok    $name ($secs s)"
  else
    echo "FAIL  $name (exit $rc, $secs s)"
    grep -vE '^Picked up JAVA_TOOL_OPTIONS' "$out" | tail -20 | sed 's/^/      /'
    fail=1
  fi
  rm -f "$out"
done

if [ "$count" -eq 0 ]; then echo "formal-skills: no run.sh found under $SKILLS_DIR" >&2; exit 2; fi
exit "$fail"
