#!/usr/bin/env python3
"""flow.py - one idea in, one plan approval, one draft PR out.

  new --repo purrtine "idea"      open a job (one at a time)
  step                            run the job's next stage; launchd, cron or a person calls it
  approve ID --plan HASH [--answer q1=b ...]    the owner's yes to exactly this plan
  reject ID "what to change"      the owner sends the plan back
  resume ID "answer"              go on with the same approved plan after a stop
  stop ID                         end the job now, also while an agent runs
  status                          where the job stands

Stages: PLAN > PLAN_CHECK > WAIT_OWNER > BUILD > OPEN_PR > IN_PR. An agent plans, another one tries to
break the plan, plain code checks its shape, the owner answers everything on one page (plan.md), an
agent builds ticket by ticket. After the draft PR the PR loop takes over; the merge stays with the owner.
Every stage has two tries, counted before an agent starts, then the job is STOPPED and says why. Nothing is sent to anyone.

A job is a folder of plain files (idea.md, spec.md, plan.json, plan.md, job.json, log/), so any agent
or person can read it and pick it up. Standard library, git and gh only.
"""
import argparse
import datetime
import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import agent_run  # noqa: E402

OPEN = ("PLAN", "PLAN_CHECK", "WAIT_OWNER", "BUILD", "OPEN_PR")
TRIES = 2
PROOFS = ("screen", "eye", "test")  # read from the app by the script; seen by an agent; unit or function test


class FlowError(Exception):
    pass


class StopNow(Exception):
    pass


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def read(path, default=None):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        if default is None:
            raise FlowError("missing file: %s" % path)
        return default


def write(path, text):
    with open(path + ".new", "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(path + ".new", path)


class Job:
    def __init__(self, folder):
        self.folder, self.data = folder, json.loads(read(os.path.join(folder, "job.json")))

    def path(self, name):
        return os.path.join(self.folder, name)

    def save(self, **changes):
        self.data.update(changes)
        write(self.path("job.json"), json.dumps(self.data, indent=1, ensure_ascii=False) + "\n")

    def to(self, state, why="", **changes):
        self.data["history"].append({"at": now(), "from": self.data["state"], "to": state, "why": why})
        self.save(state=state, why=why, **changes)

    def begin(self):
        """Count the try before the agent starts, so a crash or a restart cannot spend agents without end. False: no try left."""
        stage, tries = self.data["state"], dict(self.data["tries"])
        if tries.get(stage, 0) >= TRIES:
            self.to("STOPPED", "%s: %s" % (stage, self.data["why"] or "cut off twice"))
            return False
        tries[stage] = tries.get(stage, 0) + 1
        self.save(tries=tries)
        return True

    def failed(self, why, back_to=None):
        """This try did not work. Without another one, stop and leave the decision to the owner."""
        stage = self.data["state"]
        if self.data["tries"].get(stage, 0) >= TRIES:
            self.to("STOPPED", "%s: %s" % (stage, why))
        else:
            self.to(back_to or stage, why)


# --- the plan: shape and page -----------------------------------------------------------------------

def plan_problems(plan):
    """What plain code can see is wrong. A plan with one of these never reaches the owner."""
    bad = []
    if not isinstance(plan, dict):
        return ["the plan is not an object"]
    for key in ("title", "goal"):
        if not isinstance(plan.get(key), str) or len(plan[key].strip()) < 8:
            bad.append("%s is missing" % key)
    lists = {k: plan.get(k) for k in ("changes", "acceptance", "seams", "tickets", "questions", "out_of_scope", "risks")}
    for key, value in lists.items():
        if not isinstance(value, list):
            bad.append("%s is not a list" % key)
    if bad:
        return bad
    try:
        names = [x["id"] for k in ("tickets", "acceptance", "questions") for x in plan[k]] + [o["key"] for q in plan["questions"] for o in q["options"]]
        if not all(isinstance(n, str) and re.match(r"^[A-Za-z0-9_-]{1,20}$", n) for n in names):
            return ["ids and option keys are short texts like a1"]
        tickets = {t["id"]: t for t in plan["tickets"]}
        if not tickets or len(tickets) != len(plan["tickets"]):
            bad.append("tickets are missing or share an id")
        if not plan["acceptance"]:
            bad.append("nothing says when this is done")
        ids = [a["id"] for a in plan["acceptance"]]
        if len(set(ids)) != len(ids):
            bad.append("acceptance points share an id")
        for c in plan["changes"]:
            if not all(isinstance(c[k], str) and c[k].strip() for k in ("where", "before", "after")) or not isinstance(c["user_sees"], bool):
                bad.append("a change does not say where, before, after and whether the user sees it")
        if any(not isinstance(x, str) or not x.strip() for k in ("seams", "out_of_scope", "risks") for x in plan[k]):
            bad.append("seams, out_of_scope and risks are lists of texts")
        for a in plan["acceptance"]:
            if len(a["text"].strip()) < 8:
                bad.append("%s does not say what must be true" % a["id"])
            if a["proof"] not in PROOFS or len(a["how"].strip()) < 8:
                bad.append("%s does not say how it is proved" % a["id"])
            if a["ticket"] not in tickets:
                bad.append("%s belongs to no ticket" % a["id"])
        for t in plan["tickets"]:
            if not t["title"].strip() or not t["delivers"].strip():
                bad.append("ticket %s says too little" % t["id"])
            if not any(a["ticket"] == t["id"] for a in plan["acceptance"]):
                bad.append("ticket %s has no acceptance point" % t["id"])
            for need in t["blocked_by"]:
                if need not in tickets:
                    bad.append("ticket %s waits for %s, which does not exist" % (t["id"], need))
        if not bad and len(order(plan["tickets"])) != len(tickets):
            bad.append("the tickets wait for each other in a circle")
        if any(c["user_sees"] for c in plan["changes"]) and not any(a["proof"] in ("screen", "eye") for a in plan["acceptance"]):
            bad.append("the user sees a change, but no point is proved in the running app")
        if any(a["proof"] == "test" for a in plan["acceptance"]) and not plan["seams"]:
            bad.append("there are tests but no agreed place for them (seams)")
        if len({q["id"] for q in plan["questions"]}) != len(plan["questions"]):
            bad.append("two questions share an id")
        for q in plan["questions"]:
            if not q["question"].strip() or not all(o["text"].strip() for o in q["options"]):
                bad.append("question %s says too little" % q["id"])
            keys = [o["key"] for o in q["options"]]
            if len(keys) < 2 or len(set(keys)) != len(keys) or q["recommended"] not in keys:
                bad.append("question %s needs two options and a recommendation" % q["id"])
    except (KeyError, TypeError, AttributeError) as error:
        bad.append("a field is missing or has the wrong type: %s" % error)
    return bad


def order(tickets):
    """Tickets in the order they can be built; shorter than the input when they wait in a circle."""
    done, result = set(), []
    while True:
        ready = [t for t in tickets if t["id"] not in done and all(n in done for n in t["blocked_by"])]
        if not ready:
            return result
        done.add(ready[0]["id"])
        result.append(ready[0])


def plan_hash(folder):
    """The approval belongs to these exact files."""
    return hashlib.sha256((read(os.path.join(folder, "spec.md")) + "\0" + read(os.path.join(folder, "plan.json"))).encode("utf-8")).hexdigest()[:12]


def page(job, plan, notes):
    """The one page the owner reads: every question of the planning skills in one place."""
    proof = {"screen": "uygulamadan okunur", "eye": "ekrana bakılır", "test": "otomatik test"}
    out = ["# %s" % plan["title"], "", plan["goal"], "", "## Ne değişecek", ""]
    for c in plan["changes"]:
        out += ["- **%s**%s" % (c["where"], "" if c["user_sees"] else " (kullanıcı görmez)"), "  - Önce: %s" % c["before"], "  - Sonra: %s" % c["after"]]
    if plan["questions"]:
        out += ["", "## Sana sorular", ""]
        for q in plan["questions"]:
            out.append("- **%s** %s" % (q["id"], q["question"]))
            out += ["  - `%s` %s%s" % (o["key"], o["text"], " (önerim)" if o["key"] == q["recommended"] else "") for o in q["options"]]
    out += ["", "## Ne olunca bitmiş sayılır", ""] + ["- %s (%s: %s)" % (a["text"], proof[a["proof"]], a["how"]) for a in plan["acceptance"]]
    out += ["", "## İş parçaları", ""] + ["%d. **%s:** %s" % (i, t["title"], t["delivers"]) for i, t in enumerate(order(plan["tickets"]), 1)]
    for title, key in (("Testler nereye yazılacak", "seams"), ("Riskler", "risks"), ("Bu işte yok", "out_of_scope")):
        out += ["", "## %s" % title, ""] + (["- %s" % x for x in plan[key]] or ["- Yok"])
    out += ["", "## İkinci ajanın notları", ""] + (["- %s" % n for n in notes] or ["- Engel bulmadı"])
    out += ["", "Ayrıntılı tarif, onayın bunu da kapsar: `%s`" % job.path("spec.md")]
    out += ["", "---", "", "Onay: `flow.py approve %s --plan %s`%s. Onaydan sonra kod yazılır ve taslak PR açılır, birleştirme yine sende." % (
        job.data["id"], plan_hash(job.folder), " (başka seçenek için `--answer %s=...`)" % plan["questions"][0]["id"] if plan["questions"] else "")]
    return "\n".join(out) + "\n"


# --- agents --------------------------------------------------------------------------------------------

def run_agent(job, cfg, role, prompt_name, cwd, **values):
    """Start the role's agent with a prompt that opens with the skill. An agent that ends with an error has done nothing we can trust.

    `/to-spec`, `/to-tickets` and `/implement` are closed to model use, but a prompt that starts with
    them is a user's call. Tools that do not know slash skills are told which file to read.
    """
    text = read(os.path.join(HERE, "prompts", prompt_name + ".md"))
    values = dict(values, job=job.folder, id=job.data["id"], repo=cfg["repos"][job.data["repo"]]["slug"])
    text = re.sub(r"\{([a-z_]+)\}", lambda m: str(values.get(m.group(1), m.group(0))), text)
    os.makedirs(job.path("log"), exist_ok=True)
    name = "%03d-%s" % (len([n for n in os.listdir(job.path("log")) if n.endswith(".prompt.md")]) + 1, prompt_name)
    write(job.path("log/%s.prompt.md" % name), text)
    with open(job.path("log/%s.txt" % name), "wb") as log:
        try:
            code = agent_run.run([text if a == "{prompt}" else a for a in cfg["agents"][role]], job.path("agent.json"), cfg["agent_minutes"] * 60,
                                 cwd=cwd, output=log, check=lambda: stop_if_asked(job))
        except OSError as error:
            raise FlowError("the %s agent could not start: %s" % (role, error))
        except agent_run.TimeOver:
            raise FlowError("the %s agent ran out of time" % role)
    if code != 0:
        raise FlowError("the %s agent ended with an error (%s), see log/%s.txt" % (role, code, name))


def stop_if_asked(job):
    if os.path.exists(job.path("STOP")):
        raise StopNow()


def call(command, **kw):
    try:
        return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=180, **kw)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise FlowError("%s: %s" % (command[0], str(error)[:200]))


def git(cwd, *args):
    done = call(["git", "-C", cwd] + list(args))
    if done.returncode != 0:
        raise FlowError("git %s: %s" % (args[0], done.stderr.decode("utf-8", "replace").strip()[:200]))
    return done.stdout.decode("utf-8").strip()


def tree_of(job, cfg):
    """The job's own worktree and branch, made from origin/main the first time."""
    tree = job.path("tree")
    if not os.path.isdir(tree):
        repo = os.path.expanduser(cfg["repos"][job.data["repo"]]["path"])
        git(repo, "fetch", "-q", "origin", "main")
        git(repo, "worktree", "add", "-q", "-b", job.data["branch"], tree, "origin/main")
        for name, source in cfg["repos"][job.data["repo"]].get("copy", {}).items():
            write(os.path.join(tree, name), read(os.path.join(tree, source)))
    if not job.data["start"]:
        job.save(start=git(tree, "merge-base", "origin/main", "HEAD"))
    return tree


def drop_tree(job, cfg):
    """The worktree goes, the branch stays."""
    if os.path.isdir(job.path("tree")):
        git(os.path.expanduser(cfg["repos"][job.data["repo"]]["path"]), "worktree", "remove", "--force", job.path("tree"))


def undo(job, tree):
    """Planning and breaking only read. Return True when the agent changed something; it is taken back."""
    commit = job.data["start"]
    changed = git(tree, "rev-parse", "HEAD") != commit or bool(git(tree, "status", "--porcelain"))
    git(tree, "checkout", "-q", "-f", "-B", job.data["branch"], commit)
    git(tree, "clean", "-fdq")
    return changed


# --- stages ---------------------------------------------------------------------------------------------

def stage_plan(job, cfg):
    for name in ("spec.md", "plan.json", "critique.json", "plan.md"):
        if os.path.exists(job.path(name)):
            os.replace(job.path(name), job.path(name + ".old"))
    tree, why = tree_of(job, cfg), job.data["why"] or "none"
    try:
        run_agent(job, cfg, "plan", "spec", tree, why=why)
        read(job.path("spec.md"))
        run_agent(job, cfg, "plan", "tickets", tree, why=why)
    finally:
        changed = undo(job, tree)
    if changed:
        raise FlowError("the planner changed code; planning only reads")
    problems = plan_problems(json.loads(read(job.path("plan.json"))))
    if problems:
        raise FlowError("; ".join(problems[:4]))
    job.to("PLAN_CHECK")


def stage_plan_check(job, cfg):
    tree, plan = tree_of(job, cfg), plan_hash(job.folder)
    if os.path.exists(job.path("critique.json")):
        os.remove(job.path("critique.json"))
    try:
        run_agent(job, cfg, "break", "break-plan", tree)
    finally:
        undo(job, tree)
    if plan_hash(job.folder) != plan:
        return job.failed("the second agent changed the plan instead of judging it", back_to="PLAN")
    critique = json.loads(read(job.path("critique.json")))  # no usable verdict is not a yes
    blockers, notes = [str(b) for b in critique["blockers"]], [str(n) for n in critique["notes"]]
    if blockers:
        return job.failed("; ".join(blockers[:3]), back_to="PLAN")
    write(job.path("plan.md"), page(job, json.loads(read(job.path("plan.json"))), notes))
    job.to("WAIT_OWNER", plan=plan)


def stage_build(job, cfg):
    if plan_hash(job.folder) != job.data["approved"]:
        return job.to("STOPPED", "the plan changed after the approval")
    plan, tree = json.loads(read(job.path("plan.json"))), tree_of(job, cfg)
    ticket = next((t for t in order(plan["tickets"]) if t["id"] not in job.data["built"]), None)
    if ticket is None:
        return job.to("OPEN_PR")
    # Remembered on disk: after a crash, a commit from the cut-off try still counts as this ticket's.
    if job.data.get("ticket", {}).get("id") != ticket["id"]:
        job.save(ticket={"id": ticket["id"], "from": git(tree, "rev-parse", "HEAD")})
    if os.path.exists(job.path("blocked.md")):
        os.remove(job.path("blocked.md"))  # from a try that failed for another reason
    points = "\n".join("- %s (%s: %s)" % (a["text"], a["proof"], a["how"]) for a in plan["acceptance"] if a["ticket"] == ticket["id"])
    answers = "\n".join("- %s %s" % (q["question"], next(o["text"] for o in q["options"] if o["key"] == job.data["answers"][q["id"]])) for q in plan["questions"])
    run_agent(job, cfg, "build", "build", tree, ticket=ticket["title"], delivers=ticket["delivers"], points=points, answers=answers or "- none",
              seams="\n".join("- " + s for s in plan["seams"]) or "- none", why=job.data["why"] or "none")
    if plan_hash(job.folder) != job.data["approved"]:
        return job.to("STOPPED", "the builder changed the approved plan")
    blocked = read(job.path("blocked.md"), "").strip()
    if blocked:
        os.replace(job.path("blocked.md"), job.path("blocked.old.md"))
        return job.to("STOPPED", "BUILD %s: %s" % (ticket["id"], blocked[:300]))
    if git(tree, "rev-parse", "--abbrev-ref", "HEAD") != job.data["branch"]:
        # Its work is on another branch and would be missing from the pull request. Go back; the next try can bring it over.
        other = git(tree, "rev-parse", "--short", "HEAD")
        git(tree, "checkout", "-q", "-f", job.data["branch"])
        return job.failed("ticket %s left the branch %s; its work is at commit %s" % (ticket["id"], job.data["branch"], other))
    if git(tree, "rev-parse", "HEAD") == job.data["ticket"]["from"]:
        return job.failed("ticket %s made no commit" % ticket["id"])
    if git(tree, "status", "--porcelain"):
        return job.failed("ticket %s left uncommitted changes" % ticket["id"])
    tries = dict(job.data["tries"], BUILD=0)
    job.save(ticket={}, built=job.data["built"] + [ticket["id"]], tries=tries, why="")


def stage_open_pr(job, cfg):
    plan, tree, slug = json.loads(read(job.path("plan.json"))), tree_of(job, cfg), cfg["repos"][job.data["repo"]]["slug"]
    stop_if_asked(job)
    # The branch belongs to this job alone; after a rejected plan it starts again from main.
    git(tree, "push", "-q", "-u", "--force-with-lease", "origin", job.data["branch"])
    body = "\n".join(["## Summary", "", plan["goal"], ""] + ["- **%s:** before: %s After: %s" % (c["where"], c["before"], c["after"]) for c in plan["changes"]] +
                     ["", "## Acceptance points", ""] + ["- %s (%s: %s)" % (a["text"], a["proof"], a["how"]) for a in plan["acceptance"]] +
                     ["", "## Verification", "", "Waits for its simulator check.", "", "Plan %s, approved by the owner on %s." % (job.data["approved"], job.data["approved_at"])])
    found = json.loads(gh("repos/%s/pulls?state=open&head=%s:%s" % (slug, slug.split("/")[0], job.data["branch"])))
    stop_if_asked(job)
    pr = found[0] if found else json.loads(gh("repos/%s/pulls" % slug, {"title": plan["title"], "head": job.data["branch"], "base": "main", "draft": True, "body": body}))
    job.to("IN_PR", pr=pr["html_url"])
    drop_tree(job, cfg)


def gh(path, data=None):
    done = call(["gh", "api", path] + (["--input", "-"] if data else []), input=json.dumps(data).encode() if data else None)
    if done.returncode != 0:
        raise FlowError("gh api: %s" % done.stderr.decode("utf-8", "replace").strip()[:200])
    return done.stdout.decode("utf-8")


STAGES = {"PLAN": stage_plan, "PLAN_CHECK": stage_plan_check, "BUILD": stage_build, "OPEN_PR": stage_open_pr}


# --- commands ---------------------------------------------------------------------------------------------

def jobs(cfg):
    root = os.path.join(cfg["state_dir"], "jobs")
    return [Job(os.path.join(root, n)) for n in sorted(os.listdir(root)) if os.path.isfile(os.path.join(root, n, "job.json"))] if os.path.isdir(root) else []


def job_of(cfg, ident):
    found = [j for j in jobs(cfg) if j.data["id"] == ident]
    if not found:
        raise FlowError("no job %s" % ident)
    return found[0]


def cmd_new(args, cfg):
    if args.repo not in cfg["repos"]:
        raise FlowError("unknown repo %s" % args.repo)
    busy = [j.data["id"] for j in jobs(cfg) if j.data["state"] in OPEN]
    if busy:
        raise FlowError("one job at a time: %s is open" % busy[0])
    if len(args.idea.strip()) < 10:
        raise FlowError("say the idea in a sentence")
    ident = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    folder = os.path.join(cfg["state_dir"], "jobs", ident)
    os.makedirs(folder)
    write(os.path.join(folder, "idea.md"), args.idea.strip() + "\n")
    write(os.path.join(folder, "job.json"), json.dumps({"id": ident, "repo": args.repo, "state": "PLAN", "why": "", "tries": {}, "built": [], "answers": {},
                                                        "branch": "flow/" + ident, "created": now(), "history": [], "owner_touches": 0, "start": "", "ticket": {}}))
    print(ident)


def cmd_step(args, cfg):
    for job in jobs(cfg):
        if job.data["state"] not in STAGES:
            continue
        agent_run.stop_on_signals()
        agent_run.end_leftover(job.path("agent.json"))
        if job.begin():
            try:
                STAGES[job.data["state"]](job, cfg)
                if job.data["state"] in OPEN:
                    stop_if_asked(job)
            except StopNow:
                end_by_hand(job, cfg)
            except Exception as error:  # whatever went wrong costs a try: a stage that crashes must not start agents for ever
                job.failed("%s%s" % ("" if isinstance(error, FlowError) else type(error).__name__ + ": ", error))
        if os.path.exists(job.path("STOP")):  # it came too late: the pull request is open
            os.remove(job.path("STOP"))
        print("flow: %s %s %s" % (job.data["id"], job.data["state"], job.data["why"]))
        return
    print("flow: nothing to do")


def end_by_hand(job, cfg):
    agent_run.end_leftover(job.path("agent.json"))
    job.to("STOPPED", "stopped by hand")
    drop_tree(job, cfg)
    if os.path.exists(job.path("STOP")):
        os.remove(job.path("STOP"))


def cmd_approve(args, cfg):
    job = job_of(cfg, args.id)
    if job.data["state"] != "WAIT_OWNER":
        raise FlowError("%s is %s, there is no plan to approve" % (args.id, job.data["state"]))
    if args.plan != plan_hash(job.folder) or args.plan != job.data["plan"]:
        raise FlowError("this is not the plan on the page; read plan.md again")
    plan, given = json.loads(read(job.path("plan.json"))), dict(a.partition("=")[::2] for a in args.answer)
    answers = {q["id"]: given.pop(q["id"], q["recommended"]) for q in plan["questions"]}
    for q in plan["questions"]:
        if answers[q["id"]] not in [o["key"] for o in q["options"]]:
            raise FlowError("%s has no option %s" % (q["id"], answers[q["id"]]))
    if given:
        raise FlowError("no such question: %s" % ", ".join(sorted(given)))
    job.to("BUILD", approved=args.plan, approved_at=now(), answers=answers, owner_touches=job.data["owner_touches"] + 1)


def cmd_reject(args, cfg):
    job = job_of(cfg, args.id)
    if job.data["state"] not in ("WAIT_OWNER", "STOPPED"):
        raise FlowError("%s is %s" % (args.id, job.data["state"]))
    if any(j.data["state"] in OPEN and j.data["id"] != args.id for j in jobs(cfg)):
        raise FlowError("another job is open")
    # Nothing of the old plan may reach the new plan's pull request.
    if os.path.isdir(job.path("tree")):
        undo(job, job.path("tree"))
    elif job.data.get("start"):
        raise FlowError("this job was stopped for good; open a new one")
    job.to("PLAN", "the owner says: %s" % args.why, tries={}, built=[], ticket={}, owner_touches=job.data["owner_touches"] + 1)


def cmd_resume(args, cfg):
    job = job_of(cfg, args.id)
    if job.data["state"] != "STOPPED" or not job.data.get("approved") or not os.path.isdir(job.path("tree")):
        raise FlowError("%s has no approved plan to go on with" % args.id)
    if any(j.data["state"] in OPEN for j in jobs(cfg)):
        raise FlowError("another job is open")
    if plan_hash(job.folder) != job.data["approved"]:
        raise FlowError("the plan changed after the approval; use reject")
    job.to("BUILD", "the owner says: %s" % args.why, tries={}, owner_touches=job.data["owner_touches"] + 1)


def cmd_stop(args, cfg):
    end_by_hand(job_of(cfg, args.id), cfg)


def cmd_status(args, cfg):
    for job in jobs(cfg):
        d = job.data
        print("%s %s %s%s%s" % (d["id"], d["repo"], d["state"], ": " + d["why"] if d["why"] else "", " " + d["pr"] if d.get("pr") else ""))
        if d["state"] == "WAIT_OWNER":
            print("  " + job.path("plan.md"))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--config", default=os.path.expanduser("~/.config/flow/config.json"))
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("new"); p.add_argument("--repo", required=True); p.add_argument("idea"); p.set_defaults(run=cmd_new)
    p = sub.add_parser("step"); p.set_defaults(run=cmd_step)
    p = sub.add_parser("approve"); p.add_argument("id"); p.add_argument("--plan", required=True); p.add_argument("--answer", action="append", default=[]); p.set_defaults(run=cmd_approve)
    p = sub.add_parser("reject"); p.add_argument("id"); p.add_argument("why"); p.set_defaults(run=cmd_reject)
    p = sub.add_parser("resume"); p.add_argument("id"); p.add_argument("why"); p.set_defaults(run=cmd_resume)
    p = sub.add_parser("stop"); p.add_argument("id"); p.set_defaults(run=cmd_stop)
    p = sub.add_parser("status"); p.set_defaults(run=cmd_status)
    args = parser.parse_args(argv)
    try:
        cfg = dict({"agent_minutes": 60}, **json.loads(read(args.config)))
        cfg["state_dir"] = os.path.expanduser(cfg["state_dir"])
        os.makedirs(cfg["state_dir"], exist_ok=True)
        if args.command == "status":
            args.run(args, cfg)
            return 0
        with open(os.path.join(cfg["state_dir"], "flow.lock"), "w") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                if args.command != "stop":
                    raise FlowError("another step is running")
                # The running step looks for this file, ends its agent and closes the job.
                write(job_of(cfg, args.id).path("STOP"), now() + "\n")
                print("flow: %s stops now" % args.id)
                return 0
            args.run(args, cfg)
        return 0
    except FlowError as error:
        print("flow: %s" % error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
