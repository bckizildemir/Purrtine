#!/usr/bin/env python3
"""Tests of flow.py with scripted agents: no model, no network. Run: python3 -I Scripts/flow/test_flow.py"""
import contextlib
import copy
import io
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
import flow  # noqa: E402

PLAN = {"title": "feat(history): show a filter", "goal": "Geçmişte tek kedinin kayıtları görülür.",
        "changes": [{"where": "Geçmiş", "before": "hepsi karışık", "after": "kedi seçilir", "user_sees": True}],
        "acceptance": [{"id": "a1", "text": "Luna seçilince yalnız onun kayıtları kalır", "proof": "screen", "how": "liste metni okunur", "ticket": "t1"},
                       {"id": "a2", "text": "Seçim kapanınca hepsi döner", "proof": "test", "how": "filtre kuralı sınanır", "ticket": "t2"}],
        "seams": ["HistoryFilter: hangi kayıt görünür"],
        "tickets": [{"id": "t2", "title": "Sıfırlama", "delivers": "hepsi döner", "blocked_by": ["t1"]},
                    {"id": "t1", "title": "Seçim", "delivers": "tek kedi", "blocked_by": []}],
        "questions": [{"id": "q1", "question": "Seçim hatırlansın mı?", "options": [{"key": "a", "text": "Evet"}, {"key": "b", "text": "Hayır"}], "recommended": "b"}],
        "out_of_scope": ["Tarih süzgeci"], "risks": ["Boş liste metni"]}

AGENT = r'''
import json, os, re, subprocess, sys
script, prompt = json.load(open(sys.argv[1])), sys.argv[2]
job = re.search(r"(/\S*/jobs/[0-9-]+)", prompt).group(1)
stage = "spec" if prompt.startswith("/to-spec ") else "tickets" if prompt.startswith("/to-tickets ") else "build" if prompt.startswith("/implement ") else "break"
count = os.path.join(os.path.dirname(sys.argv[1]), "count-" + stage)
n = int(open(count).read()) if os.path.exists(count) else 0
open(count, "w").write(str(n + 1))
acts = script[stage]
act = acts[min(n, len(acts) - 1)]
if "write" in act:
    for name, text in act["write"].items():
        open(os.path.join(job, name), "w").write(text if isinstance(text, str) else json.dumps(text))
if "touch" in act:
    open(act["touch"], "a").write("x\n")
if act.get("wait"):
    subprocess.Popen(["sh", "-c", "sleep 2; touch " + act["child"]], start_new_session=True)
    __import__("time").sleep(60)
if act.get("branch"):
    subprocess.run(["git", "checkout", "-q", "-b", act["branch"]], check=True)
if act.get("commit"):
    open("code-%d.txt" % n, "w").write(prompt)
    subprocess.run("git add -A && git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm code", shell=True, check=True)
sys.exit(act.get("exit", 0))
'''


class Base(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = os.path.realpath(folder.name)
        self.repo = os.path.join(self.dir, "repo")
        run = lambda *a, cwd=self.dir: subprocess.run(a, cwd=cwd, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)  # noqa: E731
        run("git", "init", "-q", "-b", "main", "repo")
        run("git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "--allow-empty", "-m", "x", cwd=self.repo)
        run("git", "clone", "-q", "--bare", "repo", "origin.git")
        run("git", "remote", "add", "origin", os.path.join(self.dir, "origin.git"), cwd=self.repo)
        os.makedirs(os.path.join(self.dir, "bin"))
        with open(os.path.join(self.dir, "bin", "gh"), "w") as f:
            f.write('#!/bin/bash\nif [[ "$*" == *--input* ]]; then cat > "%s/pr.json"; echo \'{"html_url": "https://example.test/pr/1"}\'; else echo "[]"; fi\n' % self.dir)
        os.chmod(os.path.join(self.dir, "bin", "gh"), 0o755)
        path = os.environ["PATH"]
        os.environ["PATH"] = os.path.join(self.dir, "bin") + ":" + path
        self.addCleanup(os.environ.__setitem__, "PATH", path)
        self.agent, self.script = os.path.join(self.dir, "agent.py"), os.path.join(self.dir, "script.json")
        with open(self.agent, "w") as f:
            f.write(AGENT)
        command = [sys.executable, self.agent, self.script, "{prompt}"]
        self.config = os.path.join(self.dir, "config.json")
        with open(self.config, "w") as f:
            json.dump({"state_dir": os.path.join(self.dir, "state"), "agents": {"plan": command, "break": command, "build": command},
                       "repos": {"purrtine": {"slug": "o/purrtine", "path": self.repo}}}, f)

    def agents(self, plan=PLAN, critique=None, build=None, spec=None, **more):
        script = {"spec": [spec or {"write": {"spec.md": "# Spec"}}], "tickets": [{"write": {"plan.json": p}} for p in (plan if isinstance(plan, list) else [plan])],
                  "break": [{"write": {"critique.json": c}} for c in (critique or [{"blockers": [], "notes": ["Boş liste metnine bak"]}])],
                  "build": build or [{"commit": True}]}
        script.update(more)
        with open(self.script, "w") as f:
            json.dump(script, f)

    def flow(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = flow.main(["--config", self.config] + list(args))
        return code, out.getvalue()

    def new(self):
        code, out = self.flow("new", "--repo", "purrtine", "Geçmişi kediye göre süzebileyim")
        self.assertEqual(code, 0, out)
        return out.strip()

    def job(self, ident):
        return flow.Job(os.path.join(self.dir, "state", "jobs", ident))

    def run_until_quiet(self, ident, limit=20):
        for _ in range(limit):
            if self.job(ident).data["state"] not in flow.STAGES:
                break
            self.flow("step")
        return self.job(ident)


class JobTests(Base):
    def test_a_good_idea_takes_one_approval_to_a_draft_pr(self):
        self.agents()
        ident = self.new()
        job = self.run_until_quiet(ident)
        self.assertEqual(job.data["state"], "WAIT_OWNER", job.data["why"])
        text = flow.read(job.path("plan.md"))
        for part in ("Önce: hepsi karışık", "Seçim hatırlansın mı?", "`b` Hayır (önerim)", "Boş liste metnine bak", "HistoryFilter", job.data["plan"]):
            self.assertIn(part, text)
        self.assertLess(text.index("**Seçim:**"), text.index("**Sıfırlama:**"))
        self.assertEqual(self.flow("approve", ident, "--plan", job.data["plan"], "--answer", "q1=a")[0], 0)
        job = self.run_until_quiet(ident)
        self.assertEqual((job.data["state"], job.data["built"], job.data["owner_touches"]), ("IN_PR", ["t1", "t2"], 1), job.data["why"])
        with open(os.path.join(self.dir, "pr.json")) as f:
            pr = json.load(f)
        self.assertTrue(pr["draft"])
        self.assertEqual(pr["base"], "main")
        built = flow.read(job.path("log/" + sorted(n for n in os.listdir(job.path("log")) if n.endswith("build.prompt.md"))[0]))
        self.assertFalse(os.path.exists(job.path("tree")))
        for part in ("/implement ", "Seçim hatırlansın mı? Evet", "HistoryFilter", "Luna seçilince"):
            self.assertIn(part, built)
        self.assertNotIn("Seçim kapanınca", built)
        pushed = subprocess.run(["git", "-C", os.path.join(self.dir, "origin.git"), "branch"], stdout=subprocess.PIPE).stdout.decode()
        self.assertIn("flow/" + ident, pushed)

    def test_nothing_is_built_without_the_approval(self):
        self.agents()
        ident = self.new()
        self.run_until_quiet(ident)
        for _ in range(3):
            self.assertIn("nothing to do", self.flow("step")[1])
        self.assertFalse(os.path.exists(os.path.join(self.dir, "count-build")))

    def test_a_wrong_plan_stops_before_the_owner(self):
        wrong = copy.deepcopy(PLAN)
        wrong["acceptance"][0]["proof"] = "test"  # the user sees a change, nobody looks at the app
        self.agents(plan=wrong)
        job = self.run_until_quiet(self.new())
        self.assertEqual(job.data["state"], "STOPPED")
        self.assertIn("no point is proved in the running app", job.data["why"])
        self.assertFalse(os.path.exists(job.path("plan.md")))

    def test_a_plan_that_fits_the_shape_but_not_the_code_stops_too(self):
        self.agents(critique=[{"blockers": ["Geçmişte süzgeç zaten var"], "notes": []}])
        job = self.run_until_quiet(self.new())
        self.assertEqual(job.data["state"], "STOPPED")
        self.assertIn("zaten var", job.data["why"])
        self.assertFalse(os.path.exists(os.path.join(self.dir, "count-build")))

    def test_the_planner_hears_the_blocker_and_can_correct_it(self):
        self.agents(critique=[{"blockers": ["Kayıt silinir"], "notes": []}, {"blockers": [], "notes": []}])
        job = self.run_until_quiet(self.new())
        self.assertEqual(job.data["state"], "WAIT_OWNER")
        prompts = sorted(n for n in os.listdir(job.path("log")) if n.endswith("spec.prompt.md"))
        self.assertIn("Kayıt silinir", flow.read(job.path("log/" + prompts[-1])))

    def test_no_verdict_is_not_a_yes(self):
        self.agents(**{"break": [{}]})
        job = self.run_until_quiet(self.new())
        self.assertEqual(job.data["state"], "STOPPED")

    def test_a_planner_that_writes_code(self):
        self.agents(spec={"write": {"spec.md": "# Spec"}, "touch": "App.swift"})
        job = self.run_until_quiet(self.new())
        self.assertEqual(job.data["state"], "STOPPED")
        self.assertFalse(os.path.exists(os.path.join(job.path("tree"), "App.swift")))

    def test_the_approval_belongs_to_one_plan(self):
        self.agents()
        ident = self.new()
        job = self.run_until_quiet(ident)
        self.assertEqual(self.flow("approve", ident, "--plan", "000000000000")[0], 1)
        self.assertEqual(self.flow("approve", ident, "--plan", job.data["plan"], "--answer", "q1=z")[0], 1)
        self.assertEqual(self.flow("approve", ident, "--plan", job.data["plan"], "--answer", "q9=a")[0], 1)
        flow.write(job.path("spec.md"), "# Other")
        self.assertEqual(self.flow("approve", ident, "--plan", job.data["plan"])[0], 1)
        flow.write(job.path("spec.md"), "# Spec")
        self.assertEqual(self.flow("approve", ident, "--plan", job.data["plan"])[0], 0)
        flow.write(job.path("spec.md"), "# Changed after the yes")
        self.assertIn("changed after the approval", self.run_until_quiet(ident).data["why"])

    def approved(self, **agents):
        self.agents(**agents)
        ident = self.new()
        self.flow("approve", ident, "--plan", self.run_until_quiet(ident).data["plan"])
        return self.run_until_quiet(ident)

    def test_a_builder_without_a_commit_gets_two_tries(self):
        self.assertEqual(self.approved(build=[{}, {"commit": True}]).data["state"], "IN_PR")

    def test_a_builder_that_never_commits(self):
        job = self.approved(build=[{}])
        self.assertEqual((job.data["state"], job.data["tries"]["BUILD"]), ("STOPPED", 2))

    def test_a_blocked_builder_stops_the_job(self):
        self.assertIn("staging yok", self.approved(build=[{"write": {"blocked.md": "staging yok"}, "commit": True}]).data["why"])

    def test_a_builder_that_changes_the_plan(self):
        self.assertIn("changed the approved plan", self.approved(build=[{"write": {"plan.json": dict(PLAN, title="something else")}, "commit": True}]).data["why"])

    def commits(self, job):
        return int(flow.git(job.path("tree"), "rev-list", "--count", "origin/main..HEAD"))

    def test_a_builder_that_ends_with_an_error(self):
        job = self.approved(build=[{"commit": True, "exit": 1}])
        self.assertEqual((job.data["state"], job.data["built"]), ("STOPPED", []))
        self.assertIn("ended with an error", job.data["why"])

    def test_a_crash_in_a_stage_costs_a_try(self):
        self.agents()
        was, flow.page = flow.page, lambda *a: {}["x"]
        try:
            job = self.run_until_quiet(self.new())
        finally:
            flow.page = was
        self.assertEqual(job.data["state"], "STOPPED")
        self.assertIn("KeyError", job.data["why"])

    def test_a_restart_cannot_spend_agents_without_end(self):
        self.agents()
        ident = self.new()
        for _ in range(2):
            job = self.job(ident)
            self.assertTrue(job.begin())  # the Mac restarts here: the stage neither ends nor fails
        self.flow("step")
        self.assertEqual(self.job(ident).data["state"], "STOPPED")
        self.assertFalse(os.path.exists(os.path.join(self.dir, "count-spec")))

    def test_the_second_agent_cannot_leave_code(self):
        self.agents(**{"break": [{"write": {"critique.json": {"blockers": [], "notes": []}}, "commit": True}]})
        job = self.run_until_quiet(self.new())
        self.assertEqual((job.data["state"], self.commits(job)), ("WAIT_OWNER", 0))

    def test_the_second_agent_cannot_change_the_plan(self):
        self.agents(**{"break": [{"write": {"plan.json": dict(PLAN, acceptance=[]), "critique.json": {"blockers": [], "notes": []}}}]})
        job = self.run_until_quiet(self.new())
        self.assertEqual(job.data["state"], "STOPPED")
        self.assertIn("changed the plan", job.data["why"])

    def test_a_rejected_plan_leaves_no_code(self):
        job = self.approved(build=[{"write": {"blocked.md": "yanlış ekran"}, "commit": True}])
        self.assertEqual(self.commits(job), 1)
        self.assertEqual(self.flow("reject", job.data["id"], "Başka ekran")[0], 0)
        job = self.run_until_quiet(job.data["id"])
        self.assertEqual((job.data["state"], self.commits(job)), ("WAIT_OWNER", 0))

    def test_the_owner_answers_and_the_build_goes_on(self):
        job = self.approved(build=[{"commit": True}, {"write": {"blocked.md": "hangi renk?"}}, {"commit": True}])
        self.assertEqual((job.data["state"], job.data["built"]), ("STOPPED", ["t1"]))
        self.assertEqual(self.flow("resume", job.data["id"], "Yeşil")[0], 0)
        job = self.run_until_quiet(job.data["id"])
        self.assertEqual((job.data["state"], job.data["built"]), ("IN_PR", ["t1", "t2"]))
        self.assertIn("Yeşil", flow.read(job.path("log/" + sorted(n for n in os.listdir(job.path("log")) if n.endswith("build.prompt.md"))[-1])))

    def test_a_commit_before_a_crash_still_counts(self):
        self.agents(build=[{}])
        ident = self.new()
        self.flow("approve", ident, "--plan", self.run_until_quiet(ident).data["plan"])
        job, tree = self.job(ident), self.job(ident).path("tree")
        job.save(ticket={"id": "t1", "from": flow.git(tree, "rev-parse", "HEAD")})
        flow.git(tree, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "--allow-empty", "-m", "cut off here")
        self.flow("step")
        self.assertEqual(self.job(ident).data["built"], ["t1"])

    def test_github_is_down(self):
        with open(os.path.join(self.dir, "bin", "gh"), "w") as f:
            f.write("#!/bin/bash\necho no network >&2; exit 1\n")
        job = self.approved()
        self.assertEqual(job.data["state"], "STOPPED")
        self.assertIn("no network", job.data["why"])

    def test_stop_ends_a_running_agent_and_its_children(self):
        late = os.path.join(self.dir, "late")
        self.agents(spec={"wait": True, "child": late})
        ident = self.new()
        step = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "flow.py"), "--config", self.config, "step"], stdout=subprocess.DEVNULL)
        while not os.path.exists(os.path.join(self.dir, "count-spec")):
            time.sleep(0.05)
        self.assertEqual(self.flow("stop", ident)[0], 0)
        self.assertEqual(step.wait(timeout=10), 0)
        self.assertEqual((self.job(ident).data["state"], self.job(ident).data["why"]), ("STOPPED", "stopped by hand"))
        time.sleep(2.2)
        self.assertFalse(os.path.exists(late) or os.path.exists(self.job(ident).path("tree")))

    def test_a_builder_on_its_own_branch(self):
        job = self.approved(build=[{"commit": True}, {"commit": True, "branch": "feat/own"}, {"commit": True}])
        self.assertEqual((job.data["state"], job.data["built"]), ("IN_PR", ["t1", "t2"]))
        count = subprocess.run(["git", "-C", os.path.join(self.dir, "origin.git"), "rev-list", "--count", "main.." + job.data["branch"]], stdout=subprocess.PIPE).stdout
        self.assertEqual(int(count), 2)
        self.assertIn("left the branch", json.dumps(job.data["history"]))

    def test_stop_between_two_agents(self):
        self.agents()
        ident = self.new()
        flow.write(self.job(ident).path("STOP"), "x")
        self.flow("step")
        self.assertEqual(self.job(ident).data["state"], "STOPPED")
        self.assertFalse(os.path.exists(self.job(ident).path("STOP")))

    def test_an_old_reason_does_not_stop_a_good_try(self):
        self.assertEqual(self.approved(build=[{"write": {"blocked.md": "eski"}, "exit": 1}, {"commit": True}]).data["state"], "IN_PR")

    def test_a_rejected_pull_request_starts_again(self):
        good = flow.read(os.path.join(self.dir, "bin", "gh"))
        flow.write(os.path.join(self.dir, "bin", "gh"), "#!/bin/bash\nexit 1\n")
        os.chmod(os.path.join(self.dir, "bin", "gh"), 0o755)
        job = self.approved()
        self.assertEqual(job.data["state"], "STOPPED")
        flow.write(os.path.join(self.dir, "bin", "gh"), good)
        os.chmod(os.path.join(self.dir, "bin", "gh"), 0o755)
        ident = job.data["id"]
        self.flow("reject", ident, "Yeniden")
        self.flow("approve", ident, "--plan", self.run_until_quiet(ident).data["plan"])
        self.assertEqual(self.run_until_quiet(ident).data["state"], "IN_PR")

    def test_a_killed_step_leaves_no_builder(self):
        late = os.path.join(self.dir, "late")
        self.agents(spec={"wait": True, "child": late})
        ident = self.new()
        step = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "flow.py"), "--config", self.config, "step"], stdout=subprocess.DEVNULL)
        while not os.path.exists(os.path.join(self.dir, "count-spec")):
            time.sleep(0.05)
        time.sleep(1.2)
        step.kill()
        step.wait()
        self.flow("stop", ident)
        time.sleep(1.5)
        self.assertFalse(os.path.exists(late))

    def test_one_job_at_a_time(self):
        self.agents()
        ident = self.new()
        self.assertEqual(self.flow("new", "--repo", "purrtine", "Başka bir fikir daha var")[0], 1)
        self.flow("stop", ident)
        self.assertEqual(self.job(ident).data["state"], "STOPPED")

    def test_the_owner_sends_it_back(self):
        self.agents()
        ident = self.new()
        self.run_until_quiet(ident)
        self.assertEqual(self.flow("reject", ident, "Tek ekranda olsun")[0], 0)
        self.assertIn("Tek ekranda olsun", self.job(ident).data["why"])
        self.assertEqual(self.run_until_quiet(ident).data["state"], "WAIT_OWNER")


class PlanTests(unittest.TestCase):
    def test_good(self):
        self.assertEqual(flow.plan_problems(PLAN), [])

    def test_each_mistake_is_seen(self):
        def edit(path, value):
            plan = copy.deepcopy(PLAN)
            target = plan
            for key in path[:-1]:
                target = target[key]
            if value is KeyError:
                del target[path[-1]]
            else:
                target[path[-1]] = value
            return plan
        for path, value, part in (
                (["goal"], "", "goal"), (["tickets"], [], "tickets"), (["acceptance"], [], "when this is done"), (["acceptance", 0, "proof"], "trust me", "how it is proved"),
                (["acceptance", 0, "how"], "", "how it is proved"), (["acceptance", 0, "ticket"], "t9", "no ticket"), (["acceptance", 1, "ticket"], "t1", "no acceptance point"),
                (["tickets", 1, "blocked_by"], ["t2"], "circle"), (["tickets", 1, "blocked_by"], ["t7"], "does not exist"), (["seams"], [], "seams"),
                (["questions", 0, "recommended"], "z", "recommendation"), (["tickets", 0, "title"], KeyError, "missing or has the wrong type"), (["risks"], "none", "not a list"),
                (["acceptance", 1, "id"], "a1", "share an id"), (["changes", 0, "before"], KeyError, "missing or has the wrong type"), (["changes", 0, "after"], " ", "where, before"),
                (["acceptance", 0, "text"], "", "what must be true"), (["questions", 0, "question"], "", "too little"), (["risks"], [{"a": 1}], "lists of texts"),
                (["questions"], PLAN["questions"] * 2, "two questions share"),
                (["questions", 0, "id"], 1, "short texts"), (["questions", 0, "options", 0, "key"], "a=b", "short texts")):
            with self.subTest(path=path):
                self.assertIn(part, "; ".join(flow.plan_problems(edit(path, value))))
        self.assertTrue(flow.plan_problems([]))


if __name__ == "__main__":
    unittest.main()
