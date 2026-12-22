#!/usr/bin/env python3
"""Exercise the real CI run step with fake xcodebuild and xcresulttool on any host."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]
SIGNATURE = ("Early unexpected exit, operation never finished bootstrapping - no restart will be attempted. "
             "(Underlying Error: Test crashed with signal kill before establishing connection.)")
UDID = "FCC5F673-7BEC-4A7D-8F2A-4DC35E2668EC"
FAKE = f"#!{sys.executable}\n" + r'''
import json
import os
from pathlib import Path
import sys

tool = Path(sys.argv[0]).name
args = sys.argv[1:]
mode, signature, udid = (os.environ[key] for key in ("MODE", "SIGNATURE", "UDID"))
if tool == "xcrun":
    if args[:1] == ["--sdk"]:
        print("26.5")
    elif args[:4] == ["simctl", "list", "devices", "available"]:
        if "-j" in args:
            print(json.dumps({"devices": {"iOS-26-5": [{"name": "iPhone 17", "udid": udid}]}}))
        else:
            print(udid)
    elif args[:3] == ["xcresulttool", "get", "test-results"]:
        bundle = Path(args[args.index("--path") + 1])
        if mode == "unreadable":
            sys.exit(1)
        print((bundle / (args[3] + ".json")).read_text())
    else:
        sys.exit(2)
    sys.exit(0)

calls = Path("calls.jsonl")
attempt = len(calls.read_text().splitlines()) + 1 if calls.exists() else 1
with calls.open("a") as handle:
    handle.write(json.dumps(args) + "\n")
bundle = Path(args[args.index("-resultBundlePath") + 1])
methods = [arg.split("/", 1)[1] for arg in args if arg.startswith("-only-testing:PurrtineUITests/")]
assert methods and "id=" + udid in args
bundle.mkdir()
bootstrap = (attempt == 1 and mode != "normal") or mode == "repeat"
messages = []
cases = []
if bootstrap:
    message = signature if mode != "unknown" else "Unrecognized crash"
    messages.append(message)
    runner = {
        "nodeType": "Test Case", "name": "PurrtineUITests-Runner encountered an error", "result": "Failed",
        "children": [{"nodeType": "Failure Message", "name": message}],
    }
    nodes = [{"nodeType": "Test Suite", "name": "System Failures", "children": [runner]}]
    if mode == "mixed":
        cases.append({"nodeType": "Test Case", "name": "other", "nodeIdentifier": methods[0] + "()", "result": "Failed"})
        messages.append("Assertion failed")
    print("Testing failed:")
    if mode == "assert":
        print("Test Case '-[PurrtineUITests.Example testOne]' failed (0.2 seconds).")
    if mode == "launch":
        print("Failed to get background assertion for target app with pid 0: No failure details provided")
    if mode == "build":
        print("/tmp/Example.swift:1:2: error: build failed")
    if mode == "cancel-log":
        print("Testing cancelled")
    if mode == "nonzero-log":
        print("Executed 1 test, with 0 failures")
    status = 130 if mode == "cancel" else 65
else:
    nodes = []
    reported = methods
    if mode == "partial":
        reported = reported[:-1]
    if mode == "zero":
        reported = []
    if mode == "wrong":
        reported = reported[:-1] + ["OtherTests/testWrong"]
    cases = [{"nodeType": "Test Case", "name": name.split("/")[-1] + "()",
              "nodeIdentifier": name + "()", "result": "Passed"} for name in reported]
    if mode == "hidden":
        cases[0]["result"] = "Failed"
        messages.append("Hidden failure")
    print("** TEST SUCCEEDED **")
    status = 0
nodes.extend(cases)
passed = sum(node["result"] == "Passed" for node in cases)
failed = len(messages)
summary = {"result": "Passed" if status == 0 else "Failed", "totalTestCount": passed + failed,
           "passedTests": passed, "failedTests": failed, "skippedTests": 0, "expectedFailures": 0,
           "testFailures": [{"failureText": message} for message in messages]}
if mode == "ambiguous":
    del summary["passedTests"]
(bundle / "summary.json").write_text(json.dumps(summary))
(bundle / "tests.json").write_text(json.dumps({"testNodes": nodes}))
sys.exit(status)
'''


class WorkflowTest(unittest.TestCase):
    def run_workflow(self, mode):
        checkout = Path(tempfile.mkdtemp(prefix="purr200-test-"))
        for name in ("Scripts", "PurrtineUITests"):
            (checkout / name).symlink_to(ROOT / name, target_is_directory=True)
        for tool in ("xcrun", "xcodebuild"):
            fake = checkout / tool
            fake.write_text(FAKE)
            fake.chmod(0o755)
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        run = workflow.split("      - name: Run UI tests\n", 1)[1].split("      - name: Test report", 1)[0]
        script = textwrap.dedent(run.split("        run: |\n", 1)[1])
        env = {"PATH": str(checkout) + ":" + os.environ["PATH"], "HOME": str(checkout),
               "UDID": UDID, "MODE": mode, "SIGNATURE": SIGNATURE, "SHARD": "3",
               "GITHUB_OUTPUT": str(checkout / "outputs.txt")}
        result = subprocess.run(["bash", "-e", "-c", script], cwd=checkout, env=env, capture_output=True, text=True)
        calls = [json.loads(line) for line in (checkout / "calls.jsonl").read_text().splitlines()]
        return result, calls, checkout

    def test_confirmed_bootstrap_failure_replays_same_shard_once(self):
        result, calls, checkout = self.run_workflow("bootstrap")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(calls), 2)
        for call in calls:
            self.assertIn("id=" + UDID, call)
            self.assertIn("-retry-tests-on-failure", call)
        normalized = [call[:call.index("-resultBundlePath") + 1] + call[call.index("-resultBundlePath") + 2:]
                      for call in calls]
        self.assertEqual(*normalized)
        for log in ("ui-test.log", "ui-test-retry.log"):
            self.assertTrue((checkout / log).is_file())
        for call in calls:
            self.assertTrue((checkout / call[call.index("-resultBundlePath") + 1]).is_dir())
        self.assertIn("result_bundle=TestResults/PurrtineUITests-retry.xcresult", (checkout / "outputs.txt").read_text())
        self.assertIn("::warning", result.stdout)

    def test_normal_success_never_replays(self):
        result, calls, _ = self.run_workflow("normal")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(calls), 1)

    def test_uncertain_or_nonboot_failures_never_replay(self):
        for mode in ("assert", "launch", "build", "mixed", "unknown", "cancel", "cancel-log", "nonzero-log",
                     "unreadable", "ambiguous"):
            with self.subTest(mode=mode):
                result, calls, _ = self.run_workflow(mode)
                self.assertEqual(result.returncode, 130 if mode == "cancel" else 65, result.stdout + result.stderr)
                self.assertEqual(len(calls), 1)

    def test_repeat_failure_or_unproven_recovery_stays_red(self):
        for mode in ("repeat", "partial", "zero", "wrong", "hidden"):
            with self.subTest(mode=mode):
                result, calls, _ = self.run_workflow(mode)
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(len(calls), 2, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
