# 48. A run answers only what its author hands out

2026-12-23. #146.

## Why

A webhook, an extension or an agent starts a workflow and wants its result. Before, a webhook of a
memory workflow was answered with the last step's output, whatever that step was, and with the
sentence the run failed with; a durable one could not answer at all. So what an outside caller read
was an accident of the last step, and a new step at the end changed it.

## The decision

1. **One step hands the answer out.** "Answer the caller" (`flow.answer`,
   `MishkaAutomation.StepType.Answer`) holds names and values its author picked. The first one a run
   finishes is the run's answer. No Answer step, no answer: the caller hears only that the run ended.
   The Audit says so (`no_answer`).
2. **One word for how the run stands**, `MishkaAutomation.Run.Answer`: `answered`, `running`,
   `waiting`, `ended`, `failed` or `stopped`. Never why it failed, what it read or what a step gave:
   those are on the run's page, for whoever may read the run. What reads like a secret is hidden
   before it is filled in, by the one rule of every page (`Engine.Lines.received/1`).
3. **The same for a durable and a memory run**, and for every door: a webhook, `API.run_answer/4`,
   the hub's `runs.answer`. The answer is given as the step is done; the run goes on after it.
4. **The caller says how long it waits** (`prefer: wait=20`, `wait:`, `wait_seconds`), under the
   server's own ceiling. Past it, it gets where to ask later: a webhook's caller a signed address
   of that run on that site, an extension or an agent the run's id, read with their own rights.
5. **A waiting caller holds a process and nothing else.** It listens to the run's messages first and
   then reads the run, so nothing falls between the two; it reads again only when a message says
   that the word may have changed, and once at the end of its wait. No timer asks, no transaction is
   open, no database connection is held.
6. **The answer has no column.** It is the output of the run's first finished Answer step, read from
   its step run, so it is kept and deleted as the run is.

## Consequences

- A run that waits for a person is told at once: nobody answers a card within a request.
- The same event id again is told the first run's answer, so a caller whose line broke may ask
  again. Not when the webhook checks nothing: there an id could be guessed.
- A caller over the site's limit of waiting callers on a node is not refused: it is told where the
  run stands, with the address.
- Measured with a pool of three connections and 100 callers waiting on one run: all three
  connections idle, other queries at their usual speed, and all 100 told within a second.
- Not here: a CMS event that waits for the workflow's word ("before publish"). It needs a tap that
  answers inside the event (#146).
