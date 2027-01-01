# 104. A coding agent gets its skills with its task, not as files on its machine

- Status: accepted
- Date: 2027-01-01
- Links: [#419](https://github.com/mishka-group/mishka_automation/issues/419), ADR 0077 (the site sends a task to a runner)

## Why

An AI step follows skills of the Library. A coding agent works elsewhere: in a box of a runner, or on a person's
computer where the site starts nothing. Claude Code, Codex and OpenCode each read skills from folders of their
own, so a site could hand them over in two ways: as such files, or with the task.

## The decision

They come with the task. The task keeps which version of each skill it was made with. `tasks.context` answers
their instructions beside the work and says that only what stands there is a rule of the site; `tasks.skill` reads
a further file that a `SKILL.md` names. One query reads them, and a task without skills asks for none.

- Every agent gets the same words in the same place, with a runner and without one.
- The task's words stay apart from the site's: a text that calls itself a skill, inside a task, is part of the task.
- The start prompt, which is signed and shown on the machine, holds no word a person wrote.
- The site knows which version was read, and counts its use as an AI step's.

A skill gives words. It opens no tool, and no rule, level or key reads it.

## What else was weighed

- **Files in the agent's own skill folder.** An agent would load a skill only when it finds it fitting, which
  saves tokens. It needs a new runner, and three formats to follow as they change. On a person's own computer the
  site can put no file. And a folder in the repository could hold a skill of the same name.
- **The text in the start prompt.** One call less. The prompt is kept and shown in places that hold no person's
  words today, and a long skill would not fit.
- **Always the newest version.** Then a second round could follow other rules than the first, and nobody could
  say which rules the work was made with.

## What follows

- Rules past 20,000 letters in all are named, and the agent reads them with `tasks.skill` before it starts: some
  agents cut a long answer of a tool.
- An agent that does not call `tasks.context` has no skills. It has no task either.
