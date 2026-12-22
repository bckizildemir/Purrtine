#!/usr/bin/env python3
"""Run one UI shard, with one narrowly scoped retry for #200's pre-test bootstrap crash."""

from collections import deque
import json
import os
from pathlib import Path
import re
import subprocess
import sys

BOOTSTRAP_FAILURE = (
    "Early unexpected exit, operation never finished bootstrapping - no restart will be attempted. "
    "(Underlying Error: Test crashed with signal kill before establishing connection.)"
)
RUNNER_FAILURE = "PurrtineUITests-Runner encountered an error"
METHOD = r"[A-Za-z_][A-Za-z_0-9]*/test[A-Za-z_0-9]*"
ONLY = re.compile(r"-only-testing:PurrtineUITests/(" + METHOD + r")")
RESULT_ID = re.compile(r"(?:PurrtineUITests/)?(" + METHOD + r")(?:\(\))?")
LOG_VETO = re.compile(
    r"^\s*test case\b|\bexecuted [1-9][0-9,]* tests?\b|\berror:|"
    r"\b(?:xctassert|assertion failed|failed to launch|timed out|"
    r"could not launch|build failed|pid 0|cancelled|canceled|interrupted)\b",
    re.IGNORECASE,
)


def result_json(kind, bundle):
    output = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", kind, "--path", str(bundle)],
        capture_output=True, check=True, text=True,
    ).stdout
    value = json.loads(output)
    if not isinstance(value, dict):
        raise ValueError("xcresulttool did not return an object")
    return value


def nodes(tree, suites=()):
    if not isinstance(tree, list):
        raise ValueError("xcresulttool did not return a list of test nodes")
    for node in tree:
        if not isinstance(node, dict) or not isinstance(node.get("nodeType"), str):
            raise ValueError("xcresulttool returned an unrecognized test node")
        if node["nodeType"] == "Test Suite":
            if not isinstance(node.get("name"), str):
                raise ValueError("xcresulttool returned an unnamed test suite")
            parents = suites + (node["name"],)
        else:
            parents = suites
        yield node, parents
        yield from nodes(node.get("children", []), parents)


def exact_counts(summary, result, passed, failed):
    counts = {"passedTests": passed, "failedTests": failed, "skippedTests": 0, "expectedFailures": 0}
    return (summary.get("result") == result
            and all(type(summary.get(key)) is int and summary[key] == count for key, count in counts.items()))


def bootstrap_only(bundle, log):
    """A real #200 result contains one synthetic System Failures case, not zero failedTests."""
    summary = result_json("summary", bundle)
    all_nodes = list(nodes(result_json("tests", bundle)["testNodes"]))
    cases = [(node, suites) for node, suites in all_nodes if node["nodeType"] == "Test Case"]
    messages = [node for node, _ in all_nodes if node["nodeType"] == "Failure Message"]
    failures = summary["testFailures"]
    if not (exact_counts(summary, "Failed", 0, 1)
            and isinstance(failures, list) and len(failures) == 1
            and failures[0].get("failureText") == BOOTSTRAP_FAILURE
            and len(cases) == 1 and len(messages) == 1):
        return False
    case, suites = cases[0]
    message = messages[0]
    if not (suites == ("System Failures",)
            and case.get("name") == RUNNER_FAILURE and case.get("result") == "Failed"
            and (message, suites) in list(nodes(case.get("children", []), suites))
            and message.get("name") == BOOTSTRAP_FAILURE and not message.get("sourceLocation")
            and not any(node["nodeType"] in ("Test Case Run", "Repetition") for node, _ in all_nodes)):
        return False
    with log.open(encoding="utf-8", errors="replace") as handle:
        return not any(LOG_VETO.search(line.replace(BOOTSTRAP_FAILURE, "")) for line in handle)


def all_selected_passed(bundle, selected):
    summary = result_json("summary", bundle)
    if not exact_counts(summary, "Passed", len(selected), 0) or summary["testFailures"] != []:
        return False
    ids = []
    for case, _ in nodes(result_json("tests", bundle)["testNodes"]):
        if case["nodeType"] != "Test Case":
            continue
        identifier = RESULT_ID.fullmatch(case.get("nodeIdentifier") or "")
        if case.get("result") != "Passed" or not identifier:
            return False
        ids.append(identifier[1])
    return len(ids) == len(selected) and set(ids) == selected


def verified(check, *args):
    try:
        return check(*args)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.CalledProcessError) as error:
        print(f"Cannot verify UI shard result: {error}", file=sys.stderr)
        return False


def run_attempt(destination, only, suffix=""):
    bundle = Path(f"TestResults/PurrtineUITests{suffix}.xcresult")
    log = Path(f"ui-test{suffix}.log")
    if bundle.exists() or bundle.is_symlink():
        raise FileExistsError(f"refusing to overwrite {bundle}")
    command = [
        "xcodebuild", "test", "-project", "Purrtine.xcodeproj",
        "-scheme", "Purrtine", "-testPlan", "Purrtine", "-destination", f"id={destination}",
        *only, "-retry-tests-on-failure", "-test-iterations", "2", "-enableCodeCoverage", "NO",
        "-resultBundlePath", str(bundle), "-clonedSourcePackagesDirPath",
        str(Path.home() / "Library/Caches/ci-spm"), "-skipPackagePluginValidation",
        "-skipMacroValidation", "CODE_SIGNING_ALLOWED=NO",
    ]
    with log.open("xb") as handle:
        status = subprocess.run(command, stdout=handle, stderr=subprocess.STDOUT).returncode
    return (status if status >= 0 else 128 - status), bundle, log


def report(status, bundle, log):
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a", encoding="utf-8") as handle:
            handle.write(f"result_bundle={bundle}\n")
    if status:
        print(f"UI shard exited with {status}. First errors and failures:", flush=True)
    subprocess.run(["Scripts/ui_test_retry_summary.sh", str(log)], check=True)
    errors = 0
    completion = deque(maxlen=5)
    with log.open(encoding="utf-8", errors="replace") as handle:
        for line in handle:
            if status and errors < 80 and re.search(r"error:|failed|Failing tests", line):
                print(line.rstrip())
                errors += 1
            if "Executed" in line or "TEST SUCCEEDED" in line:
                completion.append(line.rstrip())
    for line in completion:
        print(line)


def main(args):
    if len(args) < 2:
        raise ValueError("expected a simulator UDID and at least one selected test")
    udid, *only = args
    methods = [ONLY.fullmatch(flag) for flag in only]
    if not all(methods) or len(set(only)) != len(only):
        raise ValueError("expected unique PurrtineUITests/Class/test flags")
    selected = {method[1] for method in methods}
    Path("TestResults").mkdir(exist_ok=True)
    status, bundle, log = run_attempt(udid, only)
    if status == 65 and verified(bootstrap_only, bundle, log):
        print("::warning title=UI runner bootstrap retry::No selected test started. Replaying the same shard once.",
              flush=True)
        status, bundle, log = run_attempt(udid, only, "-retry")
        if status == 0 and not verified(all_selected_passed, bundle, selected):
            print("::error title=Unverified UI shard retry::The replay did not prove that every selected test passed.")
            status = 1
    report(status, bundle, log)
    return status


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
