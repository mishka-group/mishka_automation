# 60. An eval case of a workflow is a sandbox run of a hidden copy

2026-12-23. #330. Builds on ADR 0051 (one runner) and 0082 (the page names no part).

## Why

A workflow's case has to answer "does it still work?" for all of its steps, on the engine that runs
it for real, and leave nothing behind: no post, no message, no note, no line in a list, no run that
counts towards more trust. Grading only the model's step misses the draft the blog would refuse.

## The decision

1. **The engine, not a second one.** A trial is a `Run` with `sandbox: true` and `trial_of_id`. Only
   what answers a step differs, in one module (`Engine.Trial`): a model is asked for real, a step that
   reads runs, a step that changes something is written down, whatever its author picked for the
   sandbox.
2. **On a hidden copy.** The trials walk a copy of the workflow no list, trigger, count or proof of
   trust reads. Filtering trials out of every read would need a line in each, today's and next
   year's. A trial is read and deleted; what a crash leaves goes with the daily sweep.
3. **What is read outside is kept by the example.** The first try reads the page, the example keeps
   the answer with private details written over, and every later try is given it. So a changed
   verdict comes from the workflow or the model, never from the page, and nobody's server is asked
   again. "Fetch it again" forgets it, and another address is read again by itself.
4. **The action speaks for itself.** What a step would change is put to its own action, which is asked
   and not run. "The blog would refuse it: the title is too long" is then nobody's rule to write.
   What only doing it can tell is said, never counted as passed.
5. **Three tries.** A model answers one way and another. A case passes when every try passes; some is
   "unsteady", a state of its own.
6. **A run has a cap, and says it first.** The most each case may cost is worked out before it is
   asked. A page not read yet counts as a long one (100 KB), not as the most a step may read, which
   would price a first run at many times what it costs. Over the cap, the cases that did not pass
   last time run first, then the newest, and the page says how many ran. What trials spend is a
   kind of its own ("Evals") in Spend, and on no workflow's budget line.
7. **One case run again is not a result of the suite.** It ends as `:apart`, so nothing is compared
   with it and no gate reads it.

## Not chosen

- **A flag on the workflow's own runs**: see 2.
- **Recorded model answers**: a replayed answer proves the rules, not the model. Only what is read
  outside is replayed.
- **Saving inside a transaction and rolling back**: hooks send messages and start jobs before the
  rollback, and another extension's action may commit by itself.

## What it costs

- A copy, runs and step rows written and deleted for each try.
- What an agent's own tools read outside is asked again each try (`TODO.md`).
