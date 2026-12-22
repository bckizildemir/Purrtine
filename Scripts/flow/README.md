# One idea, one plan approval, one draft PR

```text
idea > PLAN > PLAN_CHECK > WAIT_OWNER > BUILD > OPEN_PR > IN_PR > (PR loop: simulator check) > owner merges
         ^        |             |          |
         +--------+-------------+          +-- two failed tries, or something only the owner can decide: STOPPED, with the reason
```

- **The skills stay as they are.** `to-spec`, `to-tickets` and `implement` are closed to model use. The runner starts an agent with a prompt that opens with
  `/to-spec …`, which counts as a user's call. Codex, agy, Gemini or Dost read the same `SKILL.md`; the prompts in `prompts/` say which file.
- **Three questions became one page.** The seams (`to-spec`, `tdd`) and the ticket breakdown (`to-tickets`) are answered together with the product questions in
  `plan.md`. The approval names the plan's hash: a changed plan needs a new yes.
- **A plan is checked twice before the owner sees it.** Plain code refuses a plan whose points nobody can prove, or that shows the user a change and never looks at the
  app. A second agent, which did not write it, compares the plan with the code.
- One job at a time, two tries per stage, counted before the agent starts. Nothing is sent to anyone, nothing is merged.
- An agent that ends with an error, runs out of time or leaves no verdict has not succeeded. What the planner or the second agent change in the code is taken back.
- Only the owner approves. The command cannot tell who typed it, so an agent runs `approve` only on the owner's own words for that plan.

Everything about a job is in plain files in `~/.local/state/flow/jobs/<id>/`: `idea.md`, `spec.md`, `plan.json`, `plan.md`, `job.json`, `log/`.

```bash
flow() { python3 -I Scripts/flow/flow.py "$@"; }
flow new --repo purrtine "Geçmişte tek bir kedinin kayıtlarını göreyim"
flow step                                    # one stage; call it again until it is the owner's turn
flow status                                  # shows the path of plan.md when it is the owner's turn
flow approve <id> --plan <hash> --answer q1=b
flow reject <id> "ne değişsin"               # back to planning, without the old code
flow resume <id> "cevap"                     # after a stop in the build: same plan, the built tickets stay
flow stop <id>                               # ends a running agent too
```

A job works in its own worktree inside the job folder. It is removed after the draft PR or `stop`; the branch `flow/<id>` stays. A `STOPPED` job keeps it for `resume`.

Which agent does what is in the config (`config.example.json`, copy it to `~/.config/flow/config.json` and put in the paths): `plan`, `break` and `build` are
command lines, so moving a stage to another tool is one line. The Codex lines were written from its documentation and have not been run: try each role once by hand, and look
at what it may write, before the first real job. To run it by itself, call `step` from launchd the way `Scripts/pr-loop` does. Tests: `python3 -I Scripts/flow/test_flow.py`.
