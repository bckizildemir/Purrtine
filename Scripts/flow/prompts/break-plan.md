You did not write this plan. Find out why it would fail. Read {job}/idea.md, {job}/spec.md and {job}/plan.json, then the code they talk about in this folder.

Look for: a plan that does not deliver the idea; a claim about the code that is not true (open the code and check each one); work that is already done; an acceptance
point that would pass although the feature is broken; data loss, a broken save, a privacy or permission problem; a rule in `AGENTS.md`, an ADR or a formal model that
the plan breaks; a product choice that the plan made in silence.

Write only {job}/critique.json: {"blockers": ["..."], "notes": ["..."]}. A blocker is something that you proved from the code or the files, with where you saw it: with it,
building would waste the work or harm the user. Doubts and taste are notes, in Turkish and short, at most five. Empty lists are fine. Change nothing else.
