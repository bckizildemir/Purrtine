#!/bin/bash
# Tests Scripts/formal-skills.sh with fake formal skills (no Java or TLC needed).
# Run: bash Scripts/test_formal-skills.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
failures=0

# skill NAME EXIT [TEXT]: a fake .claude/skills/formal-NAME/run.sh that prints TEXT and exits EXIT.
skill() {
    mkdir -p "${work}/skills/formal-$1"
    printf '#!/bin/sh\necho "%s"\nexit %s\n' "${3:-checked}" "$2" > "${work}/skills/formal-$1/run.sh"
}

# check NAME WANT_EXIT WANT_TEXT [GITHUB_ACTIONS]: run on the fake skills, compare exit and output.
check() {
    local name="$1" want_exit="$2" want_text="$3" gha="${4:-}" out status
    out="$(FORMAL_SKILLS_DIR="${work}/skills" GITHUB_ACTIONS="${gha}" bash "${script_dir}/formal-skills.sh" 2>&1)"
    status=$?
    if [[ "${status}" -ne "${want_exit}" || "${out}" != *"${want_text}"* ]]; then
        printf 'FAIL %s: exit %s (want %s), output missing "%s":\n%s\n' \
            "${name}" "${status}" "${want_exit}" "${want_text}" "${out}"
        failures=$((failures + 1))
    else
        printf 'ok   %s\n' "${name}"
    fi
}

check "no skill is an error" 2 "no run.sh found"

skill a 0
skill b 0
check "every run.sh passes" 0 "ok    formal-b"

skill b 3 "ANCHOR GONE: Purrtine/X.swift"
check "one failing run.sh fails the gate" 1 "FAIL  formal-b (exit 3"
check "a failure prints the run.sh output" 1 "ANCHOR GONE: Purrtine/X.swift"

skill b 0 "COVERED CODE CHANGED since sync commit abc"
check "a stale sync is a warning, not a failure" 0 "WARN  formal-b: covered code changed"
check "a stale sync is an annotation in CI" 0 "::warning::formal-b: covered code changed" true

skill c 1 "COVERED CODE CHANGED since sync commit abc"
check "a stale sync does not hide a failure" 1 "FAIL  formal-c (exit 1"

mkdir -p "${work}/skills/formal-d"
printf '#!/bin/nosuchshell\nexit 0\n' > "${work}/skills/formal-d/run.sh"
check "a missing interpreter fails" 1 "FAIL  formal-d: nosuchshell not found"

if [[ "${failures}" -ne 0 ]]; then
    printf '%s case(s) failed\n' "${failures}"
    exit 1
fi
printf 'all formal-skills cases passed\n'
