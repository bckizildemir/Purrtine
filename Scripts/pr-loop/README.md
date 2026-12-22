# PR loop

Moves every open PR of Purrtine and TriQ to its next step (PRs that bots open are left out). Plain code, no model: a model runs only inside a simulator check, and the signed
evidence package decides the result, not the model's words. The loop sends no message, merges nothing, approves nothing and changes no code.

Any agent can read where things stand: `~/.local/state/pr-loop/status.md` (for people) and `status.json` (for programs).

| State | Whose turn | Next step |
|---|---|---|
| `OUTSIDE` | owner | the PR comes from outside the repository. A check runs the PR's own scripts and build with this Mac's rights, so the loop never starts one for it |
| `HELD` | nobody | `hold` label, or listed under `skip` in the config |
| `CONFLICT`, `CI_RED`, `CHECK_FAILED` | author | fix and push; new app code gets a new check by itself |
| `NEEDS_CHECK`, `CHECKING`, `ATTACH` | loop | one check at a time; a fix that waits for its second look goes first |
| `CI_RUNNING` | nobody | wait |
| `BLOCKED` | owner | something is missing; after it is there: `pr_loop.py retry --repo purrtine --pr 12` |
| `TWO_TRIES` | owner | two versions failed in the app; new code is checked again |
| `TOO_MANY` | owner | six checks of this PR in one day (`max_checks_per_day`) |
| `UNREADABLE` | loop | GitHub or git did not answer for this PR; next pass |
| `READY` | owner | merge decision |

- A check starts when the PR's own app code changes. Merging main does not start one, unless main changed lines right next to the PR's own. No PR waits for
  another PR to merge.
- One check at a time. The running check holds a lock for its whole life, so a push, a closed PR, a `retry` or a sleeping Mac cannot start a second one.
  When a check ends or is killed, its agent and everything that the agent started end too (`Scripts/agent_run.py`).
- `ledger.jsonl` holds every event. A check is written there before it starts; one that a crash cut off is lost, not passed.
- PASS needs a package for each configured language, signed with a key that the base branch trusts, and an agent that ended in time. Anything else is `BLOCKED` or `FAIL`.
- A check costs one agent run (about 12 to 25 minutes of simulator time for two languages in December 2026).
- `pr_loop.py report` prints the measures: hours from new code to result, blocked checks, double checks.

## Install on the Mac (once, with the owner's yes)

Use a checkout that is only for the loop and stays on `main`: the branch in that folder decides which loop code runs. Needs: the evidence gate merged, this Mac's key in `Scripts/evidence-signers` (`python3 Scripts/evidence.py keygen`), `gh` signed in, the
`claude` command, and the Mac awake.

```bash
mkdir -p ~/.local/state/pr-loop ~/.config/pr-loop
cp Scripts/pr-loop/config.example.json ~/.config/pr-loop/config.json                     # put in the path of `which claude`: launchd has its own PATH
python3 -I Scripts/pr-loop/pr_loop.py --config ~/.config/pr-loop/config.json once        # reads only; look at status.md
python3 -I Scripts/pr-loop/pr_loop.py --config ~/.config/pr-loop/config.json once --act  # starts at most one check
```

Leave the `triq` entry out of the config until its staging build (#336) is on main: before that every TriQ check ends `BLOCKED`.

When one check has run well from start to end, let launchd call the last line every 5 minutes: put the absolute paths into
`com.berkecankizildemir.pr-loop.plist` (next to this file), copy it to `~/Library/LaunchAgents/` and run `launchctl load` on it.

Stop: `touch ~/.local/state/pr-loop/PAUSE` (it keeps reading, starts nothing), or `launchctl unload` the plist.

Tests: `python3 -I Scripts/pr-loop/test_pr_loop.py`. One of them replays the screen PRs of 19 to 21 December 2026.
