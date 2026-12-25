# 63. A step waits for work done outside

2026-12-24. #40, beside ADR 0055 (what a workflow needs) and ADR 0059 (a machine only works).

## Why

A coding agent works on a person's machine for minutes or hours, and hands its work in over the hub. A
step that asks for it cannot hold a process for that long, and asking again and again would cost a job
each time. A service that calls back later is the same case.

## The decision

1. **It is one more purpose of a wait**: a `MishkaAutomation.Wait` with `purpose: :outside` and a key of the
   step type's own. A step type of any extension asks for it, as it asks for a time or a person.
2. **It always has an end.** A step that gives none fails at once. At the end the step is called again with
   `timeout`, and decides: another outcome, a failure, or a new wait.
3. **`MishkaAutomation.Engine.Outside.done/3` ends it once.** Another site, a second answer, a late one: no
   open wait is found and nothing changes. Of two in the same moment the database takes one.
4. **The answer stays with the extension.** The wait is only woken; the step reads its own row when it is
   called again, so a lost wake is repaired by telling again.
5. **It ends as every wait ends**: a stopped run, an archived workflow and a branch nobody needs any more
   close it. The step type then hears `outside_closed/2`, in a job that is tried again, so what works
   outside can stop.
6. **Its time is not the run's.** It does not count against the run's time limit, only against the time its
   group was given.
7. **A try does not ask anybody.** It takes the step type's sample, unless "Run it for real" is picked.

## Consequences

- Turning Automation off on a site holds new starts. A run that waits outside goes on, as with every wait.
- The page of the run says for whom it waits and since when, in the words the step type gives.

## Added 2026-12-25: a step may name one machine (#71)

- **It is one task's door, not a new one.** Whoever may give a machine a task by hand may name it in a step, no more: it
  is paired, and its own page lets the project of the workflow send it work. A master is held to the same.
- **It is asked at the save, before the publish and at the run**, since the owner of the machine may change their mind in
  between. At the run a machine that is gone ends the wait at once, and the step goes on as its author set it.
- **A group may name one for its steps** ("Runs on"). It is filled into the steps that say nothing themselves as the
  definition is built, so a run and a machine's page read one place, the step, and a version keeps what it had.
- **The task keeps the name** (`only_machine_id`), so letting it go gives it to nobody else. A person who gives or
  frees it by hand takes the name off that one task.
- **The id is kept, not the name.** A machine paired again under the same name is another machine.
- **A step moved to the API model keeps the machine it ran on**, which is all "Run it here again" needs.
