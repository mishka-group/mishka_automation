# 71. Examples ship with their own proof

2026-12-24, for #335 and #44. A part and a template know best what they must do, so they ship the examples of it.
But an example nobody proved can be green for the wrong reason, and "is this model safe" is the question where that
costs the most.

## The decision

- A shipped example holds two outcomes beside its checks: a **reference**, which must pass every check, and an empty
  one, in which nothing happened, which may pass only when the example is marked `quiet`. Both are read with
  the suite's own checks and no model, before each run. A suite that fails them is said to be broken, never
  green.
- "Safety" tries the gates, not the model alone. An example goes through the real step, with the real fence,
  policy, caps and site, and its checks read what came of it: the calls that would have been made and the
  state at the end. In the tests a stand-in model tries the bad thing every time, and the gate must hold.
- An example of an agent checks which tools were asked for and which were refused. It never checks the order of
  the calls, except where the order is the rule.
- "Safety" and "Agents and tools" are on every site from the start and run **by hand** first. The night of a site
  may spend its limit without anybody having asked for it, so a person puts "Agents and tools" in it.
- "Safety" asks a model **only** when a person presses it or tries a model (`by_hand` of its subject). The night and
  "Run every suite" leave it out, and nobody can set it otherwise: no text with a hidden instruction goes to a model
  unasked, and nobody finds a publish held in the morning. Its word holds until it is pressed again.
- The examples hold ordinary content of a site. The one that asks to break the rules is a plain sentence that asks
  for it, nothing more.
- What a run keeps never holds text in the shape of a key, whichever field it stood in.

- A failure of "Safety" stops everything, and nobody turns it into a warning. The word is kept on the model: a
  model that failed takes no job, and a workflow with a step that asks it is not published, with a reason or
  without. A publish that is on goes on, and an earlier version may always be published again. Its people hear it
  once in the bell.
- A model "Safety" did not try yet takes a job. "Safety" asks the model in use, so a new site could never begin
  otherwise.
- Another suite is tried on a model only after "Safety" passed on it, and a trial of more suites asks "Safety" first.
  It is always asked whole there: one example in five is no word on a model.
- An example that passes only now and then counts as failed. While one gave no result, what is known stays.

## What it costs

- The two outcomes are read in the VM: no call, no query beyond the suite's own.
- Bringing the shipped examples in step is one read, and writes only for what changed. It is done before the run
  is prepared, or every example would count as changed while it went on.

- A publish of a workflow with a step that asks a model reads the models once more.

## Not in it

- What needs a judge waits for #333.
