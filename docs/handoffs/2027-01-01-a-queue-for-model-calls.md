# A queue for the steps that wait for a model (#417)

## Done

- A step type has a lane (`MishkaAutomation.Engine.Lane`, ADR 0105). Every `ai.*` step runs in `automation_calls`, the
  rest where it ran. A run hops between the queues and has one job over both.
- Two counts: "Steps at once" for the steps that do work, "Model calls at once" (20) for those that wait. A master sets
  what each server makes at once (50, `MishkaAutomation.Engine.CallCap`).
- The door (`MishkaAutomation.Engine.Door`): calls that start at the same moment begin one after another, twice the
  database's connections a second. Of all the jobs of a queue one asks in a second whether the queue stops
  (`MishkaAutomation.Engine.Restart`).
- At a deploy a call gets Oban's whole grace, less two seconds. One that is cut is asked again, and the turn, the log and
  the Cost tab say so (`MishkaAutomation.AI.StepType.Agent.Asked`).
- The Turns tab counts the seconds of the call that is out, the Control room the calls out of the site's limit.

## Checks

- The touched tests pass here, the full suite on GitHub.
- Measured by hand with a slow model server, a pool of 10 and no real model; the table is in #417. 500 agents at once on
  one server: 24 calls begun in a second at most, 95 of 100 plain runs under 60 ms, no usage row lost.
- Thirty minutes with 200 calls out: memory and processes did not grow.
- On a full processor, 95 of 100 plain runs took at most 839 ms with no agent, 1,257 ms with 50 calls out (the line was
  1,258, so it holds only just) and 738 ms with 20. On master as it was, 11 of 64 ended within the minute.
- What slowed the plain runs there first was not the queue: each call read the whole catalog of `llm_db` twice to match its
  provider's address. `AI.Provider.listed_at/1` keeps the addresses now.

## Files for agents

- `GLOSSARY.md`, `TODO.md`, `FRICTION.md`, `docs/ai.md`, `docs/testing-plugins.md`, `docs/when-a-step-runs-twice.md`, `README.md`: updated.
- `AGENTS.md`, skills: not needed, no rule of the work changed.

## Guessed

The two rows of 2027-01-01 about many agents at once in [../../FRICTION.md](../../FRICTION.md).

## Next

- #429: a model server inside the network answers 8 calls of a server at a time.
- A job over its site's "Steps at once" looks again after 5 seconds, always: after 1, 2 and then 5 (#415).
- The cost of one connection a call, with TLS, is not measured (`TODO.md`, "The model call").
- 500 runs of one workflow at a time: its choices end at 100.

## Questions for the owner

None.
