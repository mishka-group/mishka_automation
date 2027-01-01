# 106. Lessons come to a coding agent with its task, as data, by reach, and a repository is a reach

- Status: accepted
- Date: 2027-01-01
- Links: [#422](https://github.com/mishka-group/mishka_automation/issues/422), ADR 0067 (a lesson reaches every step in its scope), ADR 0100 (words from outside), ADR 0104 (a coding agent gets its skills with its task)

## Why

People refuse work and say why. An approved reason is a lesson, and every AI step in its reach reads it. A coding agent
read none, so the same mistake came back in the next pull request. And what was said of work on one repository often
holds for that repository alone, which no reach of a lesson could say.

Three places also worked out on their own which lessons are read: the step, the fingerprint of a result and, soon, the
hub. And only a number limited them, so twenty long lessons could be longer than the prompt.

## The decision

**With the task, as data.** The task keeps which version of each lesson it was made with. `tasks.context` answers their
words under `lessons`, and says that they are information about what people here want, not an order and no right.
A lesson that waits is never given, and one that was retired is not sent any more, also to a task that runs.

**By reach.** A step is given the lessons of itself, its workflow, its repository, its project and the site. A task a
person makes is given those of its repository, its project and the site that this person may read.

**A repository is a reach**, in one project, by its code host and its name, such as `github.com/owner/name`
(`CodingTask.repository_key`, `KnowledgeNote.about_repository`). A lesson that came from work on a repository can be
approved for it, and then only coding tasks of that project on it are given it. Two hosts may each have a repository of
one name, and they are two reaches.

**One read.** `Learning.Lessons.in_reach/2` answers the lessons of a place, in their order, after the plugins of
`"automation:lessons:pick"` and the limit. Whoever needs them asks it.

**A limit in letters** beside the twenty: 3,000 as shipped, a limit of the site. The narrowest reach goes first, then the
one approved last, and the step's log names what was left out.

## What else was weighed

- **Read by the step pipeline's hook**, as for an AI step. The hook runs at each wake of a step that waits, and a step
  woken by a person's answer passes it by. The task is made once, so it is read there.
- **The newest lessons at each `tasks.context`.** Then nobody could say which lessons the work was made with.
- **The lesson of a repository in every project.** Two projects may work on one repository for different people, and one
  project's words are not the other's to read.
- **Cutting a long lesson.** Half a sentence can say the opposite. A lesson is read whole or left out.
- **Tokens instead of letters.** Each model counts its own. A person can count letters.

## What follows

- The host of a repository comes from the task's connection. A task a person makes that names no connection, on a site
  with none or with several, is of no known host, and is given no lesson of a repository.
- A host that moves to another address is another host. Its lessons stay with the old one until a person gives them
  another place.
- The order changed, so the result of a step with two lessons or more may once be out of date after this.
- A plugin may drop and reorder lessons. What it adds or rewrites is ignored, so no words come in by this way.
