/to-tickets {job}/spec.md. If your tool does not know `/to-tickets`, read `.claude/skills/to-tickets/SKILL.md` and follow it.

This run has no user to talk to and publishes nothing. Skip the quiz: the owner sees your breakdown on the plan page. Publish no issue. Change no file of the
repository. Write one file, {job}/plan.json, exactly in this shape. Texts that the owner reads are Turkish, short and in plain words, without type or file names.

{"title": "PR title, English", "goal": "one or two sentences: what the user gets",
 "changes": [{"where": "screen or place", "before": "today", "after": "after this", "user_sees": true}],
 "acceptance": [{"id": "a1", "text": "what must be true when it is done", "proof": "screen | eye | test", "how": "what the check reads or does", "ticket": "t1"}],
 "seams": ["the public interface where tests go, with what it catches"],
 "tickets": [{"id": "t1", "title": "short name", "delivers": "the end-to-end behaviour", "blocked_by": []}],
 "questions": [{"id": "q1", "question": "one product choice", "options": [{"key": "a", "text": "..."}, {"key": "b", "text": "..."}], "recommended": "a"}],
 "out_of_scope": ["..."], "risks": ["what could break next to it"]}

`screen` means that a script can read it from the running app's accessibility tree, `eye` that someone has to look at it, `test` a unit or function test. Every ticket
has at least one acceptance point. A change that the user sees has at least one `screen` or `eye` point.

Earlier try, to correct: {why}
