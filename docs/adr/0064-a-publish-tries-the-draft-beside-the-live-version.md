# 64. A publish tries the draft beside the live version

2026-12-24. #332. Builds on ADR 0060 (an eval case of a workflow is a sandbox run of a hidden copy) and
ADR 0062 (a person says what a run was before it is an example).

## Why

A changed prompt reads better to the person who wrote it, and nobody sees the three pages it now gets
wrong. The examples know, but only when both versions answered the same ones, and only when the answer
"it got worse" is told apart from luck.

## The decision

1. **Only what a model is sent counts as a change.** Each step that asks one has a fingerprint: its
   settings, the model and effort that answer it, the versions of its skills, the lessons in its reach.
   Another delay, title or start asks nothing and costs a publish no query.
2. **Both versions answer the same examples.** The live version's newest answers are used as long as its
   fingerprints are still the same; where one is missing the live version is asked first, in a run of its
   own. An example that passed through no changed step keeps its answer. Both runs share one cap.
3. **Four answers, the strongest first.** *Stop*: an example that must pass fails on every try, or a drop
   that is not luck (the exact paired test, ten examples or more). *Not checked*: no result, a reached
   cap, fewer than six pairs. *Warn*: it looks worse, or an example is unsteady. *Open*. "Not checked" is
   grey everywhere, never green.
4. **Nothing starts by itself.** The publish window says which step changed and what trying it costs; a
   person presses. A publish that was not checked asks once more ("Publish without the check"), unless
   the suite's "A failure stops" is "Nothing, it warns": such a suite holds no publish, it only says so.
   Where there are too few examples to compare, the sentence says how many to add and no new try is offered.
5. **A stop is a person's to lift.** A master or the site's owner publishes it anyway with a reason. The
   version keeps what the examples said and that reason, and its row in Versions names both.
6. **The draft's run is nobody's result until the draft is live.** It stands apart from the suite's last
   run and from each case's; the publish makes it theirs.
7. **An earlier version published again waits for nothing**: it is the way back.

## Not chosen

- **Asking on every save of the draft**: it pays for prompts nobody means to keep.
- **A bar only** ("90 in 100 pass"): a draft that breaks two good answers and mends two bad ones passes it.
- **Stopping what only looks worse**: with twelve examples most such drops are luck, and a stop that is
  often wrong is soon always lifted.
