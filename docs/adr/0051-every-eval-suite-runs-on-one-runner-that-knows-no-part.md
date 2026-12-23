# 51. Every eval suite runs on one runner that knows no part

2026-12-23. #328. Builds on ADR 0037 point 7 (Knowledge's suite, #242).

## Why

Knowledge's suite had a runner of its own, and its tables had Knowledge's columns (recall, the
memory asked, the space). Workflows, skills, models and extensions need suites too. A second runner,
or a column for each part, would give each its own idea of "passed", "worse" and "could not run".

## The decision

1. **One runner, five slots.** `MishkaAutomation.Evals.Runner` owns the tries, the time limits, what
   is kept, the comparison, the cost and the restart. What is tested (subject), examples that are
   shipped (source), how an outcome is read (check), what is said (report) and what waits (gate)
   are plugins on installer events. Knowledge's five are registered the way an extension's are,
   and a small extension in the tests adds each kind with one module.
2. **The rows hold every later stage.** An example is an `input` and the checks it must pass; a
   result keeps each verdict with the version of its check, the tries with their outcomes, the
   cost, and what it was compared with. No column belongs to a part.
3. **Could not run is not a failure.** A verdict is pass, fail, no result or skipped. No result is
   counted and shown apart.
4. **How it did and what changed are two facts.** `state` (pass, fail, unsteady, no result) stands
   beside `change` (broke, fixed, new, …): an example can be unsteady and worse at once.
5. **Only what was measured in the same way is compared**: the same input, the same checks with the
   same versions and options, the same number of tries. The sentence says how many were left out and
   why. A stricter check never reads as worse work.
6. **Only a finished run counts.** A run that a person stopped, whose version changed or that ended
   early is never compared with and never opens a gate: it is "not checked", with how far it came.
7. **A number has its count and its range in words** (`Evals.Numbers`, `Evals.Sentences`): the Wilson
   interval for a share, and the exact two-sided McNemar test before a change is called unlikely to
   be luck. No page says test, interval or p-value.

## What it costs

- An outcome can hold text from people. Secrets in it are hidden, at most 32 kB are kept, it goes
  with the site's "Keep eval results for", and it is read only with the permission of the suite's
  part. It is a copy, as a run record is: it stays until that time when its source is deleted.
- Knowledge's old numbers are not carried over: the package has no release, and the seed makes the
  suite again.

## Not chosen

- **A library's runner** (the Jido and Tribunal kits): they run inside a test suite, with no site, no
  permission, no budget and no restart.
- **A score from 0 to 100 as the verdict**: two scores cannot be compared across checks, and a person
  asks whether it is right. A check keeps its number as `measure`.
