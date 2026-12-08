#!/usr/bin/env bash
# Run TLC on every TLA+ model in the repo; exit non-zero if any invariant or property breaks.
#   Scripts/formal.sh            every .cfg
#   Scripts/formal.sh <filter>   only cfg paths that contain <filter> (for a quick local run)
#
# Models: every .cfg under .claude/skills/formal-*/ and docs/flows/. Each cfg is paired with the
# one .tla in its own folder, or in the parent folder (OnboardingFinish.cfg sits in charts/).
# All cfgs are expected to pass: none is an intentional counterexample.
# Needs Java 11+. The TLC jar is pinned by sha256 and downloaded on first use to
# ~/.cache/tla2tools (override the path with TLA2TOOLS).
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"

JAR_URL="https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar"
JAR_SHA="936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88"
JAR="${TLA2TOOLS:-$HOME/.cache/tla2tools/1.7.4/tla2tools.jar}"

sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

command -v java >/dev/null || { echo "formal: java not found (need 11+)" >&2; exit 2; }
if [ ! -f "$JAR" ] || [ "$(sha "$JAR")" != "$JAR_SHA" ]; then
  echo "formal: downloading TLC 1.7.4 to $JAR"
  mkdir -p "$(dirname "$JAR")"
  curl -fsSL --retry 3 -o "$JAR.part" "$JAR_URL" || { echo "formal: download failed" >&2; exit 2; }
  mv "$JAR.part" "$JAR"
fi
[ "$(sha "$JAR")" = "$JAR_SHA" ] || { echo "formal: jar sha256 mismatch for $JAR" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FILTER="${1:-}"
fail=0
count=0

while IFS= read -r cfg; do
  case "$cfg" in *"$FILTER"*) ;; *) continue ;; esac
  dir="$(dirname "$cfg")"
  tla="$(ls "$dir"/*.tla 2>/dev/null | head -1)"
  [ -n "$tla" ] || tla="$(ls "$(dirname "$dir")"/*.tla 2>/dev/null | head -1)"
  if [ -z "$tla" ]; then echo "formal: no .tla found for $cfg" >&2; fail=1; continue; fi
  count=$((count + 1))
  out="$WORK/out-$count.txt"
  mkdir -p "$WORK/m$count"
  cp "$tla" "$WORK/m$count/"
  start=$(date +%s)
  (cd "$WORK/m$count" && java -XX:+UseParallelGC -Xmx3g -cp "$JAR" tlc2.TLC -workers auto \
      -metadir "$WORK/states-$count" -config "$ROOT/$cfg" "$(basename "$tla")") >"$out" 2>&1
  rc=$?
  secs=$(( $(date +%s) - start ))
  if [ "$rc" -eq 0 ] && grep -q "No error has been found" "$out"; then
    echo "ok    $cfg ($secs s)"
  else
    echo "FAIL  $cfg (exit $rc, $secs s)"
    grep -E "^Error:|is violated|violated\.|Parsing or semantic" "$out" | head -5
    fail=1
  fi
done < <(find .claude/skills docs/flows -name '*.cfg' -path '*formal-*' -o -name '*.cfg' -path 'docs/flows/*' | sort)

if [ "$count" -eq 0 ]; then echo "formal: no cfg found" >&2; exit 2; fi
[ "$fail" -eq 0 ] && echo "formal: ok ($count models)" || echo "formal: FAILED" >&2
exit "$fail"
