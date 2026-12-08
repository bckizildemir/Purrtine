#!/usr/bin/env bash
# Cross-file checks that SwiftLint cannot do. Exit non-zero on any violation.
#   1. String catalogs: every key in Localizable.xcstrings and InfoPlist.xcstrings has a non-empty
#      en and tr value (plain, or in every plural/device variation). Source: .claude/rules/localization.md
#      ("New keys: ... translated values for both en and tr").
# Needs python3 (standard library only).
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 -I - Purrtine/Resources/Localizable.xcstrings Purrtine/Resources/InfoPlist.xcstrings <<'PY'
import json, sys

LANGS = ("en", "tr")

def values(node):
    """Yield every leaf string value under a localization node (stringUnit or variations)."""
    if "stringUnit" in node:
        yield node["stringUnit"].get("value", "")
    for group in node.get("variations", {}).values():
        for variant in group.values():
            yield from values(variant)

errors = []
for path in sys.argv[1:]:
    with open(path, encoding="utf-8") as f:
        strings = json.load(f)["strings"]
    for key, entry in strings.items():
        if not key:
            continue
        locs = entry.get("localizations", {})
        for lang in LANGS:
            if lang not in locs:
                errors.append(f"{path}: key '{key}' has no '{lang}' localization")
                continue
            vals = list(values(locs[lang]))
            if not vals or any(not v.strip() for v in vals):
                errors.append(f"{path}: key '{key}' has an empty '{lang}' value")
    print(f"guard: {path}: {len(strings)} keys checked")

if errors:
    print("\n".join(errors), file=sys.stderr)
    print(f"guard: FAILED ({len(errors)} problem(s))", file=sys.stderr)
    sys.exit(1)
print("guard: ok")
PY
