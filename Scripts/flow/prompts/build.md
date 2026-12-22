/implement Build one ticket of the plan that the owner approved for {repo}. If your tool does not know `/implement`, read `.claude/skills/implement/SKILL.md` and
follow it. The spec is {job}/spec.md, the plan {job}/plan.json; both are final and must not be changed.

Ticket: {ticket}
It delivers: {delivers}

It is done when:
{points}

The owner's answers:
{answers}

Agreed seams, confirmed by the owner. Do not ask again, and write tests only there:
{seams}

- Follow `AGENTS.md`. Write the failing test first where a point says `test`. Run the tests you added or changed.
- Commit on the current branch and leave nothing uncommitted. Do not push, open a pull request, merge, deploy, or write to an issue. The simulator check comes later and is
  done by someone else.
- Build only this ticket. If the plan turns out to be wrong or something only the owner can decide stops you, do not work around it: write the reason in one or two
  sentences to {job}/blocked.md and end.

Earlier try, to correct: {why}
