# 65. Starts may wait for a refused connection

2026-12-24. #357, beside ADR 0020 (a refused connection skips runs) and ADR 0055 (what a workflow needs
holds its starts).

## Why

A shop sends each paid order to the warehouse. On Friday evening the service's key runs out: after three
refused calls the workflow skips its starts (ADR 0020), and on Monday somebody presses "Run again" on 140
skipped rows. For a news check that is right, since an old start is worth nothing. For orders it is not.

## The decision

1. **The workflow says which** (`while_refused`, "While a connection is refused" on its Settings tab):
   skip the starts, or keep them waiting. Skipping stays the default, so a workflow nobody touches behaves
   as before.
2. **Waiting begins and ends exactly where skipping does**: at the workflow's number of refusals in a row,
   until a passed test, a new secret, a change of who may use it, a call the other side takes, or the trial
   every 15 minutes. An outage (429, 5xx, no answer) neither begins nor ends it.
3. **It is the queue that exists.** A start waits with `held_for: :needs` for one more reason of the core,
   `MishkaAutomation.WaitReason.Connection`, within the starts that may wait and the hours a start waits.
   Past them it ends with its sentence. It goes on in order, within the starts a minute.
4. **No step declares the reason.** ADR 0055 reads what a step needs from its version, and would hold the
   starts and the steps of every workflow of that connection, the ones that skip too. Here the choice and
   the count are the workflow's, so `MishkaAutomation.Connection.Skips.needs/1` names the need from the
   row a start has read already. A run under way meets the refusal at its step, as before.
5. **All its triggers' starts wait**, as all of them are skipped under ADR 0020, also one that takes a way
   without the connection.
6. **A run started by hand and a memory run do as before**: the first runs, the second is skipped with the
   reason, as it has no row to wait in. A caller that waits for its answer is told at once.
7. **Starts that waited their turn already wait for it too.** The first release after the refusal gives them
   the reason, so they are counted and told with the rest, and a run by hand passes them: they hold no slot
   and no place before it. In a workflow that skips, such starts keep their place and say which connection
   they wait for.
8. **A start that waits is no failure.** Once one waits, the workflow shows its newest run's state, not
   "Failing".

## What a person meets

- The banner says that new starts will wait, then how many wait, for which connection and since when. The
  owner gets one message for the spell.
- A new secret that is refused too: the starts go on, the first ones fail at the step until the number is
  reached again, and the rest stay in the queue.

## The cost

A start of a workflow that skips, or uses no connection, makes the queries it made before. One that waits
makes one more, for the connection.

## Not chosen

- A choice for the whole site: one site has orders and news checks.
- To run the skipped rows again by themselves: a skipped run was told as ended.
