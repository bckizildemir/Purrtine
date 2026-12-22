#!/usr/bin/env python3
"""Tests of pr_loop.py: no network, no simulator. Run: python3 -I Scripts/pr-loop/test_pr_loop.py"""
import contextlib
import datetime
import io
import itertools
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import pr_loop as loop  # noqa: E402

T0 = datetime.datetime(2026, 12, 22, 8, 0, tzinfo=loop.UTC)
MIN = datetime.timedelta(minutes=1)


def pr(number=1, digest="d1", **kw):
    base = {"repo": "purrtine", "number": number, "title": "t", "url": "u", "head": "h" + digest, "base": "main", "held": False, "mergeable": True,
            "ci": "green", "ci_failed": [], "digest": digest, "evidence": "refused", "evidence_why": "no package", "session": "", "trusted": True, "evidence_check": "green"}
    return dict(base, **kw)


class Base(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = folder.name
        self.config = os.path.join(self.dir, "config.json")
        self.settings(check_command=["true"])
        self.ledger = loop.Ledger(loop.ledger_path(self.cfg))

    def settings(self, **kw):
        data = {"state_dir": self.dir, "evidence_root": os.path.join(self.dir, "evidence"),
                "repos": [{"app": "purrtine", "slug": "o/purrtine", "languages": [{"name": "English", "lang": "en"}, {"name": "Turkish", "lang": "tr"}], "url": os.path.join(self.dir, "origin")}]}
        data.update(kw)
        with open(self.config, "w") as f:
            json.dump(data, f)
        self.cfg = loop.load_config(self.config)

    def start(self, p, when, ident):
        self.ledger.add("start", when, repo=p["repo"], pr=p["number"], digest=p["digest"], head=p["head"], base="main", id=ident)

    def end(self, p, when, ident, result, why=""):
        self.ledger.add("end", when, repo=p["repo"], pr=p["number"], digest=p["digest"], id=ident, result=result, why=why, folder="")

    def state(self, p, when=T0):
        return loop.one_pass([p], self.ledger, self.cfg, when)[0]["state"]


class DecisionTests(Base):
    def test_the_way_of_one_pr(self):
        first = pr()
        self.assertEqual(self.state(first), "NEEDS_CHECK")
        self.start(first, T0, "a")
        self.assertEqual(self.state(first, T0 + 30 * MIN), "CHECKING")
        self.end(first, T0 + 12 * MIN, "a", "FAIL", "Cancel keeps the task")
        self.assertEqual(self.state(first), "CHECK_FAILED")
        fixed = pr(digest="d2")
        self.assertEqual(self.state(fixed), "NEEDS_CHECK")
        self.start(fixed, T0, "b")
        self.end(fixed, T0, "b", "PASS")
        self.assertEqual(self.state(fixed), "ATTACH")
        self.assertEqual(self.state(pr(digest="d2", evidence="pass")), "READY")
        # main merged in: other head, same app code. No new check.
        self.assertEqual(self.state(pr(digest="d2", evidence="pass", head="other")), "READY")

    def test_two_failed_versions_go_to_the_owner(self):
        for ident, digest in (("a", "d1"), ("b", "d2")):
            self.start(pr(digest=digest), T0, ident)
            self.end(pr(digest=digest), T0, ident, "FAIL")
        self.assertEqual(self.state(pr(digest="d2")), "TWO_TRIES")

    def test_blocked_is_never_ready_and_waits_for_a_retry(self):
        self.start(pr(), T0, "a")
        self.end(pr(), T0, "a", "BLOCKED", "no staging")
        self.assertEqual(self.state(pr()), "BLOCKED")
        self.ledger.add("retry", T0, repo="purrtine", pr=1)
        self.assertEqual(self.state(pr()), "NEEDS_CHECK")

    def test_lost_checks(self):
        self.start(pr(), T0, "a")
        self.assertEqual(self.state(pr(), T0 + 89 * MIN), "CHECKING")
        self.assertEqual(self.state(pr(), T0 + 91 * MIN), "NEEDS_CHECK")
        self.start(pr(), T0 + 91 * MIN, "b")
        self.assertEqual(self.state(pr(), T0 + 200 * MIN), "BLOCKED")

    def test_attached_but_still_refused(self):
        self.start(pr(), T0, "a")
        self.end(pr(), T0, "a", "PASS")
        self.ledger.add("attached", T0, repo="purrtine", pr=1, digest="d1", id="a")
        self.assertEqual(self.state(pr()), "BLOCKED")

    def test_every_combination_has_one_state_and_ready_needs_everything(self):
        histories = [[], ["PASS"], ["FAIL"], ["BLOCKED"], [None], [None, None]]
        for held, mergeable, ci, evidence, history in itertools.product(
                (True, False), (True, False, None), ("red", "running", "green"), ("refused", "pass", "not-needed", "not-applicable"), histories):
            p = pr(held=held, mergeable=mergeable, ci=ci, evidence=evidence)
            checks = [{"id": "x", "digest": "d1", "at": loop.stamp(T0 - 200 * MIN), "result": r, "why": ""} for r in history]
            state, _ = loop.decide(p, checks, T0, self.cfg)
            self.assertIn(state, loop.STATES)
            if state == "READY":
                self.assertTrue(not held and mergeable is not False and ci == "green" and evidence != "refused")

    def test_queue_order_and_one_simulator(self):
        rows = [pr(3), pr(4), pr(5, digest="new")]
        self.start(pr(5, digest="old"), T0, "x")
        self.end(pr(5, digest="old"), T0, "x", "FAIL")
        rows = loop.one_pass(rows, self.ledger, self.cfg, T0)
        self.assertEqual(loop.choose(rows, self.ledger, T0)["number"], 5)
        self.start(pr(3), T0, "y")
        rows = loop.one_pass([pr(3), pr(4)], self.ledger, self.cfg, T0)
        self.assertIsNone(loop.choose(rows, self.ledger, T0))

    def test_ci_state(self):
        run = lambda i, name, status="completed", conclusion="success": {"id": i, "name": name, "status": status, "conclusion": conclusion}  # noqa: E731
        gate = lambda i, **kw: run(i, loop.EVIDENCE_CHECK, **kw)  # noqa: E731
        self.assertEqual(loop.ci_state([]), ("running", [], "green"))
        self.assertEqual(loop.ci_state([run(1, "a", conclusion="failure"), run(2, "a")])[0], "green")
        self.assertEqual(loop.ci_state([run(1, "a"), run(2, "b", "in_progress", None)])[0], "running")
        self.assertEqual(loop.ci_state([run(1, "a", conclusion="cancelled")])[:2], ("red", ["a"]))
        self.assertEqual(loop.ci_state([run(1, "a"), gate(2, conclusion="failure")]), ("green", [], "red"))

    def test_the_gate_on_github_has_the_last_word(self):
        self.assertEqual(self.state(pr(evidence="pass", evidence_check="red")), "CI_RED")
        self.assertEqual(self.state(pr(evidence="pass", evidence_check="running")), "CI_RUNNING")
        # Without a package the red gate is no surprise: the PR needs its check, not its author.
        self.assertEqual(self.state(pr(evidence_check="red")), "NEEDS_CHECK")

    def test_a_strangers_pr_is_never_run(self):
        item = {"number": 9, "title": "t", "html_url": "u", "labels": [], "base": {"ref": "main"}, "author_association": "NONE",
                "head": {"sha": "h", "repo": {"full_name": "stranger/purrtine"}}}
        for change in ({}, {"author_association": "OWNER"}, {"head": {"sha": "h", "repo": None}},
                       {"author_association": "CONTRIBUTOR", "head": {"sha": "h", "repo": {"full_name": "o/purrtine"}}}):
            p = loop.read_pr({"app": "purrtine", "slug": "o/purrtine"}, "/none", dict(item, **change), self.cfg)
            self.assertEqual(self.state(p), "OUTSIDE")

    def test_an_unreadable_pr_does_not_hide_the_others(self):
        rows = loop.one_pass([pr(1, unreadable="gone"), pr(2)], self.ledger, self.cfg, T0)
        self.assertEqual([r["state"] for r in rows], ["UNREADABLE", "NEEDS_CHECK"])

    def test_a_check_that_outlives_its_lease_still_counts(self):
        self.start(pr(), T0, "a")
        rows = loop.one_pass([pr()], self.ledger, self.cfg, T0 + 300 * MIN, running="a")
        self.assertEqual(rows[0]["state"], "CHECKING")

    def test_attach_fails_twice(self):
        self.start(pr(), T0, "a")
        self.end(pr(), T0, "a", "PASS")
        for state in ("ATTACH", "ATTACH", "BLOCKED"):
            self.assertEqual(self.state(pr()), state)
            self.ledger.add("attach_failed", T0, repo="purrtine", pr=1, digest="d1", id="a")

    def test_the_day_has_an_end(self):
        for i in range(6):
            self.start(pr(digest="v%d" % i), T0, str(i))
            self.end(pr(digest="v%d" % i), T0, str(i), "FAIL")
        self.assertEqual(self.state(pr(digest="v6"), T0 + 60 * MIN), "TOO_MANY")
        self.assertEqual(self.state(pr(digest="v6"), T0 + 1500 * MIN), "NEEDS_CHECK")

    def test_status_page_keeps_pr_text_as_text(self):
        rows = loop.one_pass([pr(ci="red", ci_failed=["[Onayla](https://x.test) `a`"])], self.ledger, self.cfg, T0)
        loop.write_status(rows, self.cfg, T0, True)
        with open(os.path.join(self.dir, "status.md")) as f:
            self.assertNotIn("](http", f.read())


class RunTests(Base):
    def test_two_loops_at_once_start_one_check(self):
        script = os.path.join(self.dir, "racer.py")
        with open(script, "w") as f:
            f.write("import sys, time\nsys.dont_write_bytecode = True\nsys.path.insert(0, %r)\nimport pr_loop\n" % HERE +
                    "p = dict(%r)\npr_loop.read_all = lambda cfg: (time.sleep(0.3), ([dict(p)], []))[1]\n" % pr() +
                    "pr_loop.subprocess.Popen = lambda *a, **k: None\nsys.exit(pr_loop.main(['--config', %r, 'once', '--act']))\n" % self.config)
        for _ in range(3):
            racers = [subprocess.Popen([sys.executable, script], stdout=subprocess.DEVNULL) for _ in range(6)]
            self.assertEqual([r.wait() for r in racers], [0] * 6)
        self.assertEqual(len([e for e in loop.Ledger(loop.ledger_path(self.cfg)).events if e["event"] == "start"]), 1)

    def test_reading_only_starts_nothing(self):
        was, loop.read_all = loop.read_all, lambda cfg: ([pr(title="A | title")], [])
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(loop.main(["--config", self.config, "once"]), 0)
        finally:
            loop.read_all = was
        self.assertEqual([e["event"] for e in loop.Ledger(loop.ledger_path(self.cfg)).events], ["seen"])
        with open(os.path.join(self.dir, "status.json")) as f:
            self.assertEqual(json.load(f)["prs"][0]["state"], "NEEDS_CHECK")

    def test_pause(self):
        was, loop.read_all = loop.read_all, lambda cfg: ([pr()], [])
        open(os.path.join(self.dir, "PAUSE"), "w").close()
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                loop.main(["--config", self.config, "once", "--act"])
        finally:
            loop.read_all = was
        self.assertEqual([e["event"] for e in loop.Ledger(loop.ledger_path(self.cfg)).events], ["seen"])

    def test_a_cut_off_line_does_not_stop_the_loop(self):
        self.start(pr(), T0, "a")
        with open(self.ledger.path, "a") as f:
            f.write('{"event": "en')
        with contextlib.redirect_stderr(io.StringIO()):
            again = loop.Ledger(self.ledger.path)
            again.add("seen", T0, repo="purrtine", pr=2, digest="x")
            self.assertEqual([e["event"] for e in loop.Ledger(self.ledger.path).events], ["start", "seen"])

    def git(self, *args):
        return subprocess.run(["git", "-C", os.path.join(self.dir, "origin"), "-c", "user.name=t", "-c", "user.email=t@example.com",
                               "-c", "commit.gpgsign=false"] + list(args), check=True, stdout=subprocess.PIPE).stdout.decode().strip()

    def origin(self):
        """A repository with the gate on main, one trusted key, and an app change on `work`."""
        scripts = os.path.join(self.dir, "origin", "Scripts")
        os.makedirs(scripts)
        self.git("init", "-q", "-b", "main")
        self.key = os.path.join(self.dir, "key")
        for key in (self.key, self.key + "-other"):
            subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "t", "-f", key], check=True)
        with open(self.key + ".pub") as f, open(os.path.join(scripts, "evidence-signers"), "w") as out:
            out.write("verifier " + " ".join(f.read().split()[:2]) + "\n")
        with open(os.path.join(os.path.dirname(HERE), "evidence-config.json")) as f, open(os.path.join(scripts, "evidence-config.json"), "w") as out:
            gate = json.load(f)
            out.write(json.dumps(gate))
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "x")
        self.git("checkout", "-q", "-b", "work")
        app = os.path.join(self.dir, "origin", gate["protected"][0])
        os.makedirs(app)
        with open(os.path.join(app, "A.swift"), "w") as f:
            f.write("a\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "app")
        self.digest = loop.evidence.code_digest(os.path.join(self.dir, "origin"), "main", "work", gate)
        return self.git("rev-parse", "HEAD")

    def check(self, script, **settings):
        self.settings(check_command=["bash", "-c", script, "agent", "{prompt}"], **settings)
        self.ledger.add("start", loop.now() - MIN, repo="purrtine", pr=1, digest=self.digest, head=self.head, base="main", id="a")
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(loop.main(["--config", self.config, "check", "--id", "a"]), 0)
        self.assertFalse(os.path.exists(os.path.join(self.dir, "trees")))
        last = loop.Ledger(self.ledger.path).checks("purrtine", 1)[-1]
        return last["result"], last["why"]

    def package(self, lang, result="PASS", digest=None, key=None, check=None):
        run = "2026-12-22-100000-%s%d" % (lang, len(os.listdir(self.dir)))
        package = {"app": "purrtine", "run": run, "code": {"digest": digest or self.digest}, "device": {"lang": lang}, "finished": loop.stamp(loop.now()),
                   "result": result, "checks": [{"name": "Cancel keeps the task", "result": check or result}]}
        text = loop.evidence.section(package, loop.evidence.sign(package, key or self.key))
        source = tempfile.mkstemp(dir=self.dir)[1]
        with open(source, "w") as f:
            f.write(text)
        folder = os.path.join(self.dir, "evidence", "purrtine", run)
        return "mkdir -p %s; cp %s %s/verification.md; " % (folder, source, folder)

    def test_the_package_decides_not_the_agent(self):
        self.head = self.origin()
        result = self.check("echo PASS, all good >&2; grep -q 'pull request #1' <<<\"$1\" || exit 9")
        self.assertEqual(result, ("BLOCKED", "imzalı kanıt paketi yok: en, tr"))

    def test_results(self):
        self.head = self.origin()
        en, tr = self.package("en"), self.package("tr")
        for script, expected in (
                (self.package("en", digest="other") + self.package("tr", digest="other"), "BLOCKED"),
                (self.package("en", key=self.key + "-other") + tr, "BLOCKED"),
                (en, "BLOCKED"),
                (en + self.package("tr", "BLOCKED"), "BLOCKED"),
                (en + tr, "PASS"),
                (en + tr + self.package("en", "FAIL"), "FAIL")):
            with self.subTest(expected):
                subprocess.run(["rm", "-rf", os.path.join(self.dir, "evidence"), self.ledger.path], check=True)
                self.ledger = loop.Ledger(self.ledger.path)
                self.assertEqual(self.check(script)[0], expected)

    def test_time_runs_out_for_the_agent_and_its_children(self):
        self.head = self.origin()
        marker = os.path.join(self.dir, "late")
        result = self.check(self.package("en") + self.package("tr") + "setsid sh -c 'sleep 3; touch %s' & sleep 60" % marker, lease_minutes=5 + 1 / 60)
        self.assertEqual(result, ("BLOCKED", "kontrol süresi doldu"))
        time.sleep(3)
        self.assertFalse(os.path.exists(marker))

    def test_the_run_can_name_its_code_in_the_loops_worktree(self):
        self.head = self.origin()
        out = os.path.join(self.dir, "code.json")
        tool = os.path.join(os.path.dirname(HERE), "evidence.py")
        self.check('git fetch -q origin "$VERIFY_BASE" && python3 -I %s --config %s code --base "origin/$VERIFY_BASE" > %s'
                   % (tool, os.path.join(os.path.dirname(HERE), "evidence-config.json"), out))
        with open(out) as f:
            self.assertEqual(json.load(f), {"clean": True, "commit": self.head, "digest": self.digest})

    def test_the_agent_cannot_start(self):
        self.head = self.origin()
        self.settings(check_command=["/no/such/agent"])
        self.ledger.add("start", loop.now(), repo="purrtine", pr=1, digest="d1", head=self.head, base="main", id="a")
        with contextlib.redirect_stdout(io.StringIO()):
            loop.main(["--config", self.config, "check", "--id", "a"])
        self.assertEqual(loop.Ledger(self.ledger.path).checks("purrtine", 1)[-1]["result"], "BLOCKED")

    def test_no_network_ends_the_check(self):
        self.ledger.add("start", loop.now(), repo="purrtine", pr=1, digest="d1", head="h", base="main", id="a")
        with contextlib.redirect_stdout(io.StringIO()):
            loop.main(["--config", self.config, "check", "--id", "a"])
        self.assertEqual(loop.Ledger(self.ledger.path).checks("purrtine", 1)[-1]["result"], "BLOCKED")

    def test_nothing_starts_while_a_check_lives(self):
        """A push, a closed PR, a retry or a sleeping Mac: the living process counts, not the ledger."""
        self.start(pr(digest="old"), loop.now() - 300 * MIN, "a")
        lock = loop.CheckLock(self.cfg)
        self.assertTrue(lock.take("a"))
        was, loop.read_all = loop.read_all, lambda cfg: ([pr(digest="new"), pr(2)], [])
        try:
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(loop.main(["--config", self.config, "once", "--act"]), 0)
                self.assertEqual(loop.main(["--config", self.config, "retry", "--repo", "purrtine", "--pr", "1"]), 1)
        finally:
            loop.read_all = was
            lock.drop()
        self.assertEqual([e["id"] for e in loop.Ledger(self.ledger.path).events if e["event"] == "start"], ["a"])

    def test_a_killed_check_leaves_no_agent(self):
        """Terminated or killed outright: the agent of the first check is gone before a second one runs."""
        self.head = self.origin()
        for number in (15, 9):
            with self.subTest(signal=number):
                pids = os.path.join(self.dir, "pids-%d" % number)
                self.settings(check_command=["bash", "-c", "setsid sleep 60 & echo $$ $! > %s; wait" % pids])
                self.ledger.add("start", loop.now(), repo="purrtine", pr=1, digest="d1", head=self.head, base="main", id="k%d" % number)
                first = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "pr_loop.py"), "--config", self.config, "check", "--id", "k%d" % number])
                while not os.path.exists(pids) or not os.path.getsize(pids):
                    time.sleep(0.05)
                time.sleep(1.3)  # one look at the family
                first.send_signal(number)
                first.wait()
                with open(pids) as f:
                    agent = [int(x) for x in f.read().split()]
                if number == 9:
                    self.settings(check_command=["true"])
                    self.ledger.add("start", loop.now(), repo="purrtine", pr=1, digest="d2", head=self.head, base="main", id="next")
                    with contextlib.redirect_stdout(io.StringIO()):
                        loop.main(["--config", self.config, "check", "--id", "next"])
                table = loop.agent_run.processes()
                self.assertEqual([p for p in agent if p in table], [])

    def test_a_hanging_attach_is_a_failed_attach(self):
        self.start(pr(), T0, "a")
        self.end(pr(), T0, "a", "PASS")
        was = loop.call

        def hang(*args, **kw):
            raise loop.LoopError("gh: timed out")
        loop.call = hang
        try:
            row = loop.one_pass([pr()], self.ledger, self.cfg, T0)[0]
            loop.attach(row, self.ledger, self.cfg)
        finally:
            loop.call = was
        self.assertIn("timed out", row["detail"])
        self.assertEqual(self.ledger.events[-1]["event"], "attach_failed")

    def test_one_silent_repository_does_not_hide_the_other(self):
        self.settings(repos=[{"app": "gone", "slug": "o/gone", "languages": [], "url": "/nowhere"}, {"app": "purrtine", "slug": "o/purrtine", "languages": []}])
        was = loop.mirror, loop.pages
        loop.pages = lambda path, key=None: []
        real = loop.mirror
        loop.mirror = lambda repo, folder: real(repo, folder) if repo["app"] == "gone" else "/x"
        try:
            prs, problems = loop.read_all(self.cfg)
        finally:
            loop.mirror, loop.pages = was
        self.assertEqual((prs, len(problems)), ([], 1))
        loop.write_status([], self.cfg, T0, False, problems)
        with open(os.path.join(self.dir, "status.md")) as f:
            self.assertIn("gone okunamadı", f.read())

    def test_copy_stays_in_the_worktree(self):
        tree, outside = os.path.join(self.dir, "tree"), os.path.join(self.dir, "outside")
        os.makedirs(tree)
        for name, text in (("tree/template", "x"), ("outside", "mine")):
            with open(os.path.join(self.dir, name), "w") as f:
                f.write(text)
        os.symlink(outside, os.path.join(tree, "target"))
        with self.assertRaises(loop.LoopError):
            loop.copy_into(tree, "target", "template")
        loop.copy_into(tree, "fine", "template")
        with open(outside) as f:
            self.assertEqual(f.read(), "mine")


# Purrtine, 19 to 21 December 2026: when each new version of a screen PR's app code arrived, and what its simulator check found.
WEEK = [(226, "7c60b49", "2026-12-19T19:39:41Z", "PASS"), (229, "9602101", "2026-12-20T00:00:41Z", "FAIL"), (230, "09d1b6b", "2026-12-20T00:01:48Z", "PASS"),
        (231, "60f31d0", "2026-12-20T00:02:40Z", "FAIL"), (232, "696df7f", "2026-12-20T00:04:08Z", "PASS"), (226, "645904d", "2026-12-20T04:15:28Z", "PASS"),
        (231, "2c1120f", "2026-12-20T04:16:36Z", "FAIL"), (229, "afd0166", "2026-12-20T04:17:02Z", "PASS"), (231, "406279d", "2026-12-20T21:12:13Z", "PASS"),
        (240, "0178481", "2026-12-20T21:44:16Z", "PASS"), (242, "3bac1a8", "2026-12-20T21:55:59Z", "PASS")]


def replay(ledger, cfg, minutes, tick=5):
    """Run the real decision code over that week with one simulator; a check takes `minutes`."""
    when, running, current = loop.parse("2026-12-19T19:35:00Z"), None, {}
    while when < loop.parse("2026-12-21T02:00:00Z"):
        if running and when >= running[1]:
            row, done, ident = running
            result = next(w[3] for w in WEEK if w[1] == row["digest"])
            ledger.add("end", done, repo=row["repo"], pr=row["number"], digest=row["digest"], id=ident, result=result, why="", folder="")
            running = None
        for number, digest, at, _ in WEEK:
            if loop.parse(at) <= when:
                current[number] = pr(number, digest)
        for number, p in current.items():
            if any(c["digest"] == p["digest"] and c["result"] == "PASS" for c in ledger.checks("purrtine", number)):
                current[number] = dict(p, evidence="pass")
        rows = loop.one_pass(list(current.values()), ledger, cfg, when)
        row = None if running else loop.choose(rows, ledger, when)
        if row:
            ident = "%d-%s" % (row["number"], row["digest"])
            ledger.add("start", when, repo=row["repo"], pr=row["number"], digest=row["digest"], head=row["head"], base="main", id=ident)
            running = (row, when + datetime.timedelta(minutes=minutes), ident)
        when += datetime.timedelta(minutes=tick)
    return loop.measures(ledger)


class ReplayTests(Base):
    def test_last_week_with_the_loop(self):
        for minutes in (12, 25):
            with self.subTest(minutes=minutes), tempfile.TemporaryDirectory() as folder:
                ledger = loop.Ledger(os.path.join(folder, "ledger.jsonl"))
                got = replay(ledger, self.cfg, minutes)
                print("replay, %d minutes a check: %s" % (minutes, json.dumps(got)), file=sys.stderr)
                self.assertEqual((got["finished"], got["double"], got["open_or_lost"]), (len(WEEK), 0, 0))
                self.assertLess(got["median_hours_code_to_result"], 1)


if __name__ == "__main__":
    unittest.main()
