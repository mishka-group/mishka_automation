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
  may spend its limit without anybody having asked for it, so a person puts them in it. "Run every suite" has them.
- The examples hold ordinary content of a site. The one that asks to break the rules is a plain sentence that asks
  for it, nothing more.
- What a run keeps never holds text in the shape of a key, whichever field it stood in.

## What it costs

- The two outcomes are read in the VM: no call, no query beyond the suite's own.
- Bringing the shipped examples in step is one read, and writes only for what changed. It is done before the run
  is prepared, or every example would count as changed while it went on.

## Not in it

- What a failure of "Safety" stops (a new model, a publish) comes with the gates of the next piece (#335).
- What needs a judge waits for #333.
