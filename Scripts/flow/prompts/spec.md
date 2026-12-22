/to-spec Turn the idea in {job}/idea.md into a spec for {repo}. If your tool does not know `/to-spec`, read `.claude/skills/to-spec/SKILL.md` and follow it.

This run has no user to talk to and publishes nothing:

- The issue tracker for this run is the file {job}/spec.md. Write the spec there and nowhere else. No GitHub issue, no label.
- The skill has you check the seams with the user. Do not ask: write the seams you propose into the spec. The owner decides on them on the plan page.
- Read code, `GLOSSARY.md` and the ADRs. Change no file of the repository.
- When the idea leaves a real product choice open, do not choose in silence. List it at the end of the spec under `## Open questions` with two or three options
  and your recommendation. Settle technical details yourself.
- If the idea is already built, or cannot work as described, write that at the top of the spec with the proof.

Earlier try, to correct: {why}
