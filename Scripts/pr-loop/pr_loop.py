#!/usr/bin/env python3
"""pr_loop.py - move every open PR to its next step, without a model.

One pass reads the open PRs, puts each in exactly one state with one next step and one owner, writes
that to status.md and status.json, and (only with --act) starts at most one simulator check. It sends
no message, merges nothing, approves nothing and changes no code. An agent is started only for the
check itself, and the signed evidence package decides the result, not the agent's words.

  once [--act]   one pass; launchd or cron calls this every few minutes
  retry          forget this PR's earlier checks: what blocked them is fixed
  report         the measures: fix to result, double checks, blocked checks
  check          internal: run one check (started by `once --act`)

Memory is ledger.jsonl: one line per event, only ever added to. A check is written down before it
starts, so a crash or a second loop cannot start it twice. Standard library, git and gh only.
"""
import argparse
import datetime
import fcntl
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import time

sys.dont_write_bytecode = True  # the loop leaves no file in the checkout it runs from
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import agent_run  # noqa: E402
import evidence  # noqa: E402

UTC = datetime.timezone.utc
EVIDENCE_CHECK = "Check PR verification evidence"
SESSION = re.compile(r"https://claude\.ai/code/session_[A-Za-z0-9]+")

# state: (whose turn, next step). The texts are for the owner; agents read the state name.
STATES = {
    "OUTSIDE": ("owner", "Dışarıdan gelen PR. Döngü bu kodu çalıştırmaz, önce sen bak."),
    "HELD": ("nobody", "Bekletiliyor (hold etiketi ya da ayar)."),
    "CONFLICT": ("author", "main ile çakışıyor, yazan ajan çözecek."),
    "CI_RED": ("author", "CI kırmızı, yazan ajan düzeltecek."),
    "CHECK_FAILED": ("author", "Uygulamada kaldı, yazan ajan düzeltecek."),
    "NEEDS_CHECK": ("loop", "Simülatör kontrolü sırada."),
    "CHECKING": ("loop", "Simülatör kontrolü sürüyor."),
    "ATTACH": ("loop", "Kontrol geçti, kanıt PR'a eklenecek."),
    "CI_RUNNING": ("nobody", "CI bekleniyor."),
    "BLOCKED": ("owner", "Kontrol yapılamıyor, eksik olan tamamlanmalı."),
    "TWO_TRIES": ("owner", "İki kontrol de kaldı, karar sende."),
    "TOO_MANY": ("owner", "Bugün çok kez kontrol edildi, döngü durdu, karar sende."),
    "UNREADABLE": ("loop", "Okunamadı, sonraki turda yeniden denenecek."),
    "READY": ("owner", "Hazır, birleştirme kararı sende."),
}


class LoopError(Exception):
    pass


def now():
    return datetime.datetime.now(UTC)


def stamp(when):
    return when.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse(text):
    return datetime.datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=UTC)


# --- ledger ------------------------------------------------------------------------------------

class Ledger:
    def __init__(self, path):
        self.path, self.events = path, []
        if os.path.exists(path):
            with open(path, encoding="utf-8") as f:
                for number, line in enumerate(f, 1):
                    try:
                        self.events.append(json.loads(line))
                    except ValueError:
                        # A line cut off by a crash. A lost start never ran; a lost end runs out its lease.
                        print("pr-loop: skipped unreadable line %d of %s" % (number, path), file=sys.stderr)

    def add(self, kind, when, **fields):
        event = dict(fields, event=kind, at=stamp(when))
        torn = False
        if os.path.exists(self.path) and os.path.getsize(self.path):
            with open(self.path, "rb") as f:
                f.seek(-1, os.SEEK_END)
                torn = f.read(1) != b"\n"
        with open(self.path, "a", encoding="utf-8") as f:
            f.write(("\n" if torn else "") + json.dumps(event, sort_keys=True) + "\n")
            f.flush()
            os.fsync(f.fileno())
        self.events.append(event)
        return event

    def seen(self, pr):
        return next((e for e in self.events if e["event"] == "seen" and same(e, pr)), None)

    def checks(self, repo, number):
        """This PR's checks since the last `retry`, in order: start joined with its end."""
        found = {}
        for e in self.events:
            if e.get("repo") == repo and e.get("pr") == number:
                if e["event"] == "retry":
                    found = {}
                elif e["event"] == "attached" and e["id"] in found:
                    found[e["id"]]["attached"] = True
                elif e["event"] == "attach_failed" and e["id"] in found:
                    found[e["id"]]["attach_failed"] = found[e["id"]].get("attach_failed", 0) + 1
                elif e["event"] == "start":
                    found[e["id"]] = dict(e, result=None)
                elif e["event"] == "end" and e["id"] in found:
                    found[e["id"]].update(result=e["result"], ended=e["at"], why=e.get("why", ""), folder=e.get("folder"))
        return list(found.values())


def same(event, pr):
    return (event.get("repo"), event.get("pr"), event.get("digest")) == (pr["repo"], pr["number"], pr["digest"])


# --- the decision: a pure function of the PR and the ledger --------------------------------------

def decide(pr, checks, when, cfg, running=None):
    """Return (state, detail). The first rule that fits wins, so a PR is in exactly one state.

    `running` is the id of the check whose process is alive now, whatever the clock says.
    """
    if pr.get("unreadable"):
        return "UNREADABLE", pr["unreadable"]
    if not pr["trusted"]:
        return "OUTSIDE", ""
    if pr["held"]:
        return "HELD", pr["evidence_why"] if pr["evidence"] == "refused" and not pr["digest"] else ""
    if pr["mergeable"] is False:
        return "CONFLICT", ""
    mine = [c for c in checks if c["digest"] == pr["digest"]]
    active = [c for c in mine if c["result"] is None and (c["id"] == running or when - parse(c["at"]) < datetime.timedelta(minutes=cfg["lease_minutes"]))]
    if active:
        return "CHECKING", "başladı %s" % active[-1]["at"]
    if pr["ci"] == "red":
        return "CI_RED", ", ".join(pr["ci_failed"][:3])
    if pr["evidence"] == "refused":
        done = [c for c in mine if c["result"] is not None]
        lost = [c for c in mine if c["result"] is None]
        if done and done[-1]["result"] == "PASS":
            if done[-1].get("attached"):
                return "BLOCKED", "kanıt PR'da ama kapı kabul etmiyor: %s" % pr["evidence_why"]
            if done[-1].get("attach_failed", 0) >= 2:
                return "BLOCKED", "kanıt PR'a eklenemiyor"
            return "ATTACH", ""
        if done and done[-1]["result"] == "FAIL":
            failed = {c["digest"] for c in checks if c["result"] == "FAIL"}
            return ("TWO_TRIES" if len(failed) >= cfg["max_tries"] else "CHECK_FAILED"), done[-1]["why"]
        if done and done[-1]["result"] == "BLOCKED":
            return "BLOCKED", done[-1]["why"]
        if len(lost) >= cfg["max_tries"]:
            return "BLOCKED", "%d kontrol sonuç vermeden kesildi" % len(lost)
        if sum(when - parse(c["at"]) < datetime.timedelta(days=1) for c in checks) >= cfg["max_checks_per_day"]:
            return "TOO_MANY", ""
        return "NEEDS_CHECK", pr["evidence_why"]
    # The gate's own check on GitHub has the last word: here it would pass, there it did not.
    if pr["evidence_check"] == "red":
        return "CI_RED", EVIDENCE_CHECK
    if "running" in (pr["ci"], pr["evidence_check"]):
        return "CI_RUNNING", ""
    return "READY", {"pass": "kanıt geçti", "not-needed": "ekran değişmiyor, kanıt istenmedi",
                     "not-applicable": "uygulama kodu değişmiyor"}[pr["evidence"]]


def choose(rows, ledger, when):
    """The one check to start now: a fix that waits for its second look first, then the longest wait."""
    # A check that was just started may not hold its lock yet.
    if any(e["event"] == "start" and when - parse(e["at"]) < datetime.timedelta(minutes=2) and not ended(ledger, e["id"]) for e in ledger.events):
        return None
    waiting = [r for r in rows if r["state"] == "NEEDS_CHECK"]
    return min(waiting, default=None, key=lambda r: (not any(c["result"] == "FAIL" for c in ledger.checks(r["repo"], r["number"])),
                                                     r["since"], r["number"]))


def ended(ledger, ident):
    return any(e["event"] == "end" and e["id"] == ident for e in ledger.events)


class CheckLock:
    """Held by the running check for its whole life: one simulator, one agent, also after a push, a retry or a sleeping Mac."""

    def __init__(self, cfg):
        self.path, self.file = os.path.join(cfg["state_dir"], "check.lock"), None

    def take(self, ident=""):
        self.file = open(self.path, "a+", encoding="utf-8")
        try:
            fcntl.flock(self.file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            self.file.close()
            self.file = None
            return False
        self.file.truncate(0)
        self.file.write(ident)
        self.file.flush()
        return True

    def drop(self):
        if self.file:
            self.file.close()
            self.file = None

    def running(self):
        """The id of the live check, or None."""
        if self.take():
            self.drop()
            return None
        with open(self.path, encoding="utf-8") as f:
            return f.read() or "?"


# --- reading GitHub ------------------------------------------------------------------------------

def call(command, **kw):
    """Run a short command. A network call that hangs must not hold the loop for good."""
    try:
        return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=180, **kw)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise LoopError("%s: %s" % (command[0], str(error)[:200]))


def git(*args):
    done = call(["git"] + list(args))
    if done.returncode != 0:
        raise LoopError("git %s: %s" % (" ".join(args[:4]), done.stderr.decode("utf-8", "replace").strip()[:200]))


def gh(path):
    done = call(["gh", "api", path])
    if done.returncode != 0:
        raise LoopError("gh api %s: %s" % (path.split("?")[0], done.stderr.decode("utf-8", "replace").strip()[:200]))
    return json.loads(done.stdout.decode("utf-8"))


def pages(path, key=None):
    items, page = [], 1
    while True:
        got = gh("%s%sper_page=100&page=%d" % (path, "&" if "?" in path else "?", page))
        got = got[key] if key else got
        items += got
        if len(got) < 100:
            return items
        page += 1


def ci_state(runs):
    """(state, failed names, state of the evidence check), from the newest run of each check."""
    newest = {}
    for run in runs:
        if run["id"] >= newest.get(run["name"], run)["id"]:
            newest[run["name"]] = run
    gate = newest.pop(EVIDENCE_CHECK, None)
    gate = "green" if gate is None else "running" if gate["status"] != "completed" else "green" if gate["conclusion"] == "success" else "red"
    failed = sorted(n for n, r in newest.items() if r["status"] == "completed" and r["conclusion"] not in ("success", "skipped", "neutral"))
    if failed:
        return "red", failed, gate
    # No check at all is not green: CI has not started yet.
    return ("running" if not newest or any(r["status"] != "completed" for r in newest.values()) else "green"), [], gate


def mirror(repo, state_dir):
    """The loop's own bare copy: it never touches a checkout that someone works in."""
    path = os.path.join(state_dir, "mirrors", repo["app"] + ".git")
    if not os.path.isdir(path):
        shutil.rmtree(path + ".new", ignore_errors=True)
        os.makedirs(path + ".new")
        git("-C", path + ".new", "init", "-q", "--bare")
        # origin/main has to exist here: the verify run names its code against it.
        git("-C", path + ".new", "remote", "add", "origin", repo.get("url", "https://github.com/%s.git" % repo["slug"]))
        git("-C", path + ".new", "fetch", "-q", "origin")
        os.replace(path + ".new", path)
    git("-C", path, "fetch", "-q", "--prune", "origin", "+refs/heads/*:refs/remotes/origin/*", "+refs/pull/*/head:refs/pr/*")
    return path


def rules(git_dir, base):
    """The gate settings and keys of the base branch: the same ones the CI gate uses."""
    def show(name):
        return evidence.git(git_dir, "show", "%s:Scripts/%s" % (base, name)).decode("utf-8")
    try:
        cfg = json.loads(show("evidence-config.json"))
        return cfg, show("evidence-signers")
    except (evidence.BadInput, ValueError):
        return None, ""


INSIDERS = ("OWNER", "MEMBER", "COLLABORATOR")


def read_pr(repo, git_dir, item, cfg):
    number, head, base = item["number"], item["head"]["sha"], item["base"]["ref"]
    pr = {"repo": repo["app"], "number": number, "title": item["title"], "url": item["html_url"], "head": head, "base": base, "digest": "",
          # The repositories are public. A check runs the PR's scripts and build with this Mac's rights and keys, so only for the owner's side.
          "trusted": ((item["head"].get("repo") or {}).get("full_name") or "").lower() == repo["slug"].lower() and item["author_association"] in INSIDERS,
          "held": number in repo.get("skip", []) or cfg["hold_label"] in [x["name"] for x in item["labels"]],
          "mergeable": None, "ci": "running", "ci_failed": [], "evidence_check": "running", "evidence": "refused", "evidence_why": "", "session": ""}
    if not pr["trusted"]:
        return pr
    try:
        full = gh("repos/%s/pulls/%d" % (repo["slug"], number))
        body, ref = full.get("body") or "", "origin/" + base
        pr["ci"], pr["ci_failed"], pr["evidence_check"] = ci_state(pages("repos/%s/commits/%s/check-runs" % (repo["slug"], head), "check_runs"))
        pr.update(mergeable=full.get("mergeable"), session=(SESSION.findall(body) or [""])[0])
        gate, signers = rules(git_dir, "origin/" + repo["gate_ref"] if "gate_ref" in repo else ref)
        if gate is None:
            pr.update(evidence_why="%s dalında kanıt kapısı yok" % base, held=True)
            return pr
        files = evidence.changed_files(git_dir, ref, head)
        pr["digest"] = evidence.code_digest(git_dir, ref, head, gate)
        screens = evidence.screen_files(files, gate, git_dir, (evidence.merge_base(git_dir, ref, head), head))
        try:
            pr["evidence"] = evidence.judge(body, files, pr["digest"], gate, signers, now(), screens)[0]
        except evidence.Refused as refusal:
            pr["evidence_why"] = str(refusal)
    except (LoopError, evidence.BadInput, KeyError, ValueError) as error:
        pr["unreadable"] = str(error)[:200]
    return pr


def read_all(cfg):
    """All PRs, and the repositories that could not be read."""
    prs, problems = [], []
    for repo in cfg["repos"]:
        try:
            git_dir = mirror(repo, cfg["state_dir"])
            for item in pages("repos/%s/pulls?state=open" % repo["slug"]):
                if item["user"]["type"] != "Bot":
                    prs.append(read_pr(repo, git_dir, item, cfg))
        except (LoopError, ValueError) as error:
            problems.append("%s okunamadı: %s" % (repo["app"], error))
    return prs, problems


# --- one pass --------------------------------------------------------------------------------------

def one_pass(prs, ledger, cfg, when, running=None):
    rows = []
    for pr in prs:
        if pr["digest"] and not ledger.seen(pr):
            ledger.add("seen", when, repo=pr["repo"], pr=pr["number"], digest=pr["digest"], head=pr["head"])
        state, detail = decide(pr, ledger.checks(pr["repo"], pr["number"]), when, cfg, running)
        seen = ledger.seen(pr)
        rows.append(dict(pr, state=state, detail=detail, whose=STATES[state][0], next=STATES[state][1], since=seen["at"] if seen else stamp(when)))
    return rows


def plain(text):
    return re.sub(r"[\r\n`|<>\[\]()]+", " ", text).strip()


def write_status(rows, cfg, when, acting, problems=()):
    folder = cfg["state_dir"]
    keep = ("repo", "number", "title", "url", "state", "whose", "next", "detail", "since", "head", "digest", "session")
    order = list(STATES)
    lines = ["# PR sırası", "", "Güncelleme: %s (UTC). %s" % (
        stamp(when), "Döngü kontrolleri kendisi başlatıyor." if acting else "Yalnız okuma: döngü hiçbir şey başlatmıyor."), ""]
    lines += ["**%s**" % plain(p) for p in problems] + [""] * bool(problems)
    for whose, title in (("owner", "Sende"), ("loop", "Döngüde"), ("author", "Yazan ajanda"), ("nobody", "Bekliyor")):
        part = sorted((r for r in rows if r["whose"] == whose), key=lambda r: (order.index(r["state"]), r["repo"], r["number"]))
        lines += ["## %s: %d" % (title, len(part)), ""]
        lines += ["- **%s #%d** `%s` %s%s" % (r["repo"], r["number"], r["state"], r["next"],
                                               " (%s)" % plain(r["detail"]) if r["detail"] else "") + (" [yazan oturum](%s)" % r["session"] if r["session"] and whose == "author" else "")
                  for r in part] + [""]
    for name, text in (("status.md", "\n".join(lines)),
                       ("status.json", json.dumps({"at": stamp(when), "acting": acting, "problems": list(problems), "prs": [{k: r[k] for k in keep} for r in rows]},
                                                  indent=1, ensure_ascii=False) + "\n")):
        temporary = os.path.join(folder, name + ".new")
        with open(temporary, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(temporary, os.path.join(folder, name))


def start_check(row, ledger, cfg, config_path, when):
    ident = "%s-%d-%s" % (row["repo"], row["number"], when.strftime("%Y%m%d%H%M%S"))
    # Written down first. If the start fails, the lease runs out and the check counts as lost, never as passed.
    ledger.add("start", when, repo=row["repo"], pr=row["number"], digest=row["digest"], head=row["head"], base=row["base"], id=ident)
    os.makedirs(os.path.join(cfg["state_dir"], "logs"), exist_ok=True)
    with open(os.path.join(cfg["state_dir"], "logs", ident + ".log"), "ab") as log:
        subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "--config", config_path, "check", "--id", ident],
                         stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
    return ident


def cmd_once(args, cfg):
    os.makedirs(cfg["state_dir"], exist_ok=True)
    with open(os.path.join(cfg["state_dir"], "loop.lock"), "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            print("pr-loop: another pass is running")
            return 0
        if os.path.exists(os.path.join(cfg["state_dir"], "PAUSE")):
            args.act = False
        prs, problems = read_all(cfg)
        # First the lock, then the ledger: a check that ends in between has then written its result.
        running = CheckLock(cfg).running()
        ledger, when = Ledger(ledger_path(cfg)), now()
        rows = one_pass(prs, ledger, cfg, when, running)
        if args.act:
            for row in rows:
                if row["state"] == "ATTACH":
                    attach(row, ledger, cfg)
            row = None if running or CheckLock(cfg).running() else choose(rows, ledger, when)
            if row:
                start_check(row, ledger, cfg, args.config, now())
                row.update(state="CHECKING", whose="loop", next=STATES["CHECKING"][1], detail="şimdi başladı")
        write_status(rows, cfg, when, args.act, problems)
    print("pr-loop: %d PRs. %s" % (len(rows), os.path.join(cfg["state_dir"], "status.md")))
    return 1 if problems else 0


# --- the check: an agent drives the app, the signed package decides ----------------------------------

def repo_of(cfg, app):
    return next((r for r in cfg["repos"] if r["app"] == app), None)


def find_packages(cfg, app, digest, since, signers):
    """The signed results of this check for this code. The agent's own words are not read, and neither is an unsigned file."""
    root, found = os.path.join(os.path.expanduser(cfg["evidence_root"]), app), []
    for name in os.listdir(root) if os.path.isdir(root) else []:
        try:
            for _, blocks in evidence.read_body(evidence.read_text(os.path.join(root, name, "verification.md"))):
                for block in blocks:
                    package, signature = evidence.split_block(block)
                    if package["code"]["digest"] == digest and parse(package["finished"]) >= since and evidence.signature_ok(package, signature, signers):
                        found.append((package["finished"], os.path.join(root, name), package))
        except (evidence.BadInput, evidence.Refused, ValueError, KeyError, TypeError):
            continue
    return [(folder, package) for _, folder, package in sorted(found, key=lambda x: x[0])]


def verdict(packages, languages, timed_out=False):
    """PASS needs a PASS in every language and an agent that came to an end. One FAIL is a FAIL. The rest is BLOCKED."""
    results = [p["result"] for _, p in packages]
    if "FAIL" in results:
        bad = [c["name"] for _, p in packages for c in p["checks"] if c["result"] == "FAIL"]
        return "FAIL", "; ".join(bad[:3]) or "uygulama çöktü ya da dondu"
    if timed_out:
        return "BLOCKED", "kontrol süresi doldu"
    missing = [x for x in languages if x not in [p["device"]["lang"] for _, p in packages]]
    if missing:
        return "BLOCKED", "imzalı kanıt paketi yok: %s" % ", ".join(missing)
    if set(results) != {"PASS"}:
        return "BLOCKED", "; ".join([c["name"] for _, p in packages for c in p["checks"] if c["result"] == "BLOCKED"][:3])
    return "PASS", ""


def attach(row, ledger, cfg):
    check = [c for c in ledger.checks(row["repo"], row["number"]) if c["digest"] == row["digest"] and c["result"] == "PASS"][-1]
    folders = [f for f in (check.get("folder") or "").split(os.pathsep) if f]
    command = [sys.executable, "-I", os.path.join(os.path.dirname(HERE), "evidence.py"), "attach", "--pr", str(row["number"])]
    for folder in folders:
        command += ["--folder", folder]
    try:
        done = call(command, env=dict(os.environ, GH_REPO=repo_of(cfg, row["repo"])["slug"]))
        problem = done.stderr.decode("utf-8", "replace").strip()[-200:] or "gh hata verdi" if done.returncode else ""
    except LoopError as error:
        problem = str(error)
    if not problem:
        ledger.add("attached", now(), repo=row["repo"], pr=row["number"], digest=row["digest"], id=check["id"])
    else:
        ledger.add("attach_failed", now(), repo=row["repo"], pr=row["number"], digest=row["digest"], id=check["id"])
        row["detail"] = "eklenemedi: " + problem


def clear_trees(cfg, git_dir):
    """Worktrees that a crash or a restart left behind. Only called while holding the check lock."""
    root = os.path.join(cfg["state_dir"], "trees")
    shutil.rmtree(root, ignore_errors=True)
    git("-C", git_dir, "worktree", "prune")


def copy_into(tree, name, source):
    """Copy a template inside the worktree. A PR must not aim this at a file outside it."""
    for path in (os.path.join(tree, name), os.path.join(tree, source)):
        if os.path.islink(path) or not os.path.realpath(path).startswith(os.path.realpath(tree) + os.sep):
            raise LoopError("%s leaves the worktree" % path)
    shutil.copyfile(os.path.join(tree, source), os.path.join(tree, name))


def cmd_check(args, cfg):
    ledger, lock = Ledger(ledger_path(cfg)), CheckLock(cfg)
    start = next((e for e in ledger.events if e["event"] == "start" and e["id"] == args.id), None)
    if start is None or ended(ledger, args.id):
        raise LoopError("no open check %s" % args.id)
    agent_run.stop_on_signals()
    # Someone who only asks whether a check is running holds the lock for a moment.
    if not any(lock.take(args.id) or time.sleep(0.5) for _ in range(20)):
        ledger.add("end", now(), repo=start["repo"], pr=start["pr"], digest=start["digest"], id=args.id, result="BLOCKED",
                   why="başka bir kontrol sürüyordu", folder="")
        raise LoopError("another check is running")
    agent = os.path.join(cfg["state_dir"], "agent.json")
    repo, result, why, folders = repo_of(cfg, start["repo"]), "BLOCKED", "", []
    languages = [x["lang"] for x in repo["languages"]]
    try:
        agent_run.end_leftover(agent)
        git_dir, tree = mirror(repo, cfg["state_dir"]), os.path.join(cfg["state_dir"], "trees", args.id)
        clear_trees(cfg, git_dir)
        git("-C", git_dir, "worktree", "add", "-q", "--detach", tree, start["head"])
        for name, source in repo.get("copy", {}).items():
            copy_into(tree, name, source)
        prompt = evidence.read_text(os.path.join(HERE, "check-prompt.md"))
        for name, value in (("app", repo["app"]), ("slug", repo["slug"]), ("pr", str(start["pr"])), ("head", start["head"]),
                            ("languages", " and ".join("%s (`--lang %s`)" % (x["name"], x["lang"]) for x in repo["languages"]))):
            prompt = prompt.replace("{%s}" % name, value)
        # The run names its code against the PR's base, like the gate does.
        timed_out = False
        try:
            agent_run.run([prompt if a == "{prompt}" else a for a in cfg["check_command"]], agent, (cfg["lease_minutes"] - 5) * 60,
                          cwd=tree, env=dict(os.environ, VERIFY_BASE=start["base"]))
        except agent_run.TimeOver:
            timed_out = True
        _, signers = rules(git_dir, "origin/" + repo.get("gate_ref", start["base"]))
        packages = find_packages(cfg, repo["app"], start["digest"], parse(start["at"]), signers)
        result, why = verdict(packages, languages, timed_out)
        folders = [f for f, _ in packages]
        clear_trees(cfg, git_dir)
    except (OSError, LoopError, evidence.BadInput) as error:
        why = "kontrol yapılamadı: %s" % str(error)[:150]
    finally:
        ledger.add("end", now(), repo=start["repo"], pr=start["pr"], digest=start["digest"], id=args.id, result=result, why=why,
                   folder=os.pathsep.join(folders))
        lock.drop()
    print("pr-loop: %s %s %s" % (args.id, result, why))
    return 0


# --- measures ------------------------------------------------------------------------------------------

def measures(ledger):
    """What the plan promised: fix to result under an hour (median), blocked counted apart, no double check."""
    waits, blocked, lost, starts, results = [], 0, 0, {}, []
    seen = {(e["repo"], e["pr"], e["digest"]): e["at"] for e in reversed(ledger.events) if e["event"] == "seen"}
    everything = Ledger.__new__(Ledger)
    everything.events = [e for e in ledger.events if e["event"] != "retry"]
    for repo, number in sorted({(e["repo"], e["pr"]) for e in ledger.events}):
        for check in everything.checks(repo, number):
            key = (repo, number, check["digest"])
            if check["result"] is None:
                lost += 1
                continue
            starts[key] = starts.get(key, 0) + (check["result"] != "BLOCKED")
            if check["result"] == "BLOCKED":
                blocked += 1
                continue
            results.append(check["result"])
            waits.append((parse(check["ended"]) - parse(seen.get(key, check["at"]))).total_seconds() / 3600)
    return {"finished": len(results), "passed": results.count("PASS"), "failed": results.count("FAIL"), "blocked": blocked, "open_or_lost": lost,
            "double": sum(n - 1 for n in starts.values()), "median_hours_code_to_result": round(statistics.median(waits), 2) if waits else None,
            "longest_hours": round(max(waits), 2) if waits else None}


def cmd_retry(args, cfg):
    if repo_of(cfg, args.repo) is None:
        raise LoopError("unknown repo %s" % args.repo)
    ledger, running = Ledger(ledger_path(cfg)), CheckLock(cfg).running()
    if running and any(e["event"] == "start" and e["id"] == running and (e["repo"], e["pr"]) == (args.repo, args.pr) for e in ledger.events):
        raise LoopError("this PR's check is running")
    ledger.add("retry", now(), repo=args.repo, pr=args.pr)
    return 0


def cmd_report(args, cfg):
    print(json.dumps(measures(Ledger(ledger_path(cfg))), indent=1))
    return 0


def ledger_path(cfg):
    return os.path.join(cfg["state_dir"], "ledger.jsonl")


def load_config(path):
    cfg = {"lease_minutes": 90, "max_tries": 2, "max_checks_per_day": 6, "hold_label": "hold", "evidence_root": "~/verify-evidence"}
    with open(path, encoding="utf-8") as f:
        cfg.update(json.load(f))
    cfg["state_dir"] = os.path.expanduser(cfg["state_dir"])
    return cfg


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--config", default=os.path.expanduser("~/.config/pr-loop/config.json"))
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("once")
    p.add_argument("--act", action="store_true")
    p.set_defaults(run=cmd_once)
    p = sub.add_parser("check")
    p.add_argument("--id", required=True)
    p.set_defaults(run=cmd_check)
    p = sub.add_parser("retry")
    p.add_argument("--repo", required=True)
    p.add_argument("--pr", required=True, type=int)
    p.set_defaults(run=cmd_retry)
    sub.add_parser("report").set_defaults(run=cmd_report)
    args = parser.parse_args(argv)
    args.config = os.path.abspath(args.config)
    try:
        return args.run(args, load_config(args.config))
    except (LoopError, evidence.BadInput) as error:
        print("pr-loop: %s" % error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
