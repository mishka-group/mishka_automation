# 62. A person says what a run was before it is an example

2026-12-24. #331. Builds on ADR 0060 (an eval case of a workflow is a sandbox run of a hidden copy).

## Why

Examples somebody invents test what they thought of. The runs of the site hold what really came in,
and every card a person refuses says what a bad answer looks like. Both are lost when a run is
trimmed. But a run is not an example by itself: most were fine, many repeat each other, and all of
them may hold somebody's address.

## The decision

1. **A run waits, a person reads it.** A source offers runs (`Evals.Source.candidates/1`), each a small row
   that names the run and copies nothing (`EvalCandidate`). A person says good, not good with what was
   wrong, or "I can't tell". Only the first two become an example.
2. **The newest twenty at a time.** "Read your runs" offers the newest real ones a model answered in,
   and tries in the sandbox only on a site with no real run. A run that read somebody's own note, or
   that was itself a trial, is never offered.
3. **A card's answer counts more than the run.** A refused or returned card offers its run by itself,
   with the reason the person gave. Of the approved ones one in five is picked at random, at most five
   a week, and only those may be counted for a rate.
4. **Cleaned by rules, never by a model.** Keys, e-mail addresses, phone and card numbers, addresses
   of people's profiles and the names the run's own fields call a name are written over the same way
   each time, before the person sees them (`Evals.Clean`, the event `automation:eval:clean`). The
   person reads what is kept and changes it.
5. **A problem becomes one check.** Runs with the same problem make one line, "3 of these say: the
   title is too long", and a person takes a rule for it or none.
6. **About one source in four is held back**, picked by what the run was started with, so examples of
   one page are all held back or none is. One whose reason became a lesson never is: it taught the
   workflow, so it cannot also prove it.
7. **An example goes with its run.** Deleting a run deletes what was made of it.

## Not chosen

- **A model that marks the runs**: it would judge its own work. A model may suggest the wording of a
  check later (`judge.written`), a person takes it.
- **All runs as examples**: hundreds of the same kind hide the few that differ and cost each time.
