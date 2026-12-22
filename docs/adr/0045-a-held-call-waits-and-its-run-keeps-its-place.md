# 45. A held call waits, and its run keeps its place

2026-12-22. #287, after #272 and ADR 0043.

## Why

A budget at its cap stopped a call, and the step failed with it. A run held in its third step was
over: raising the budget let new runs go, never that one. The board says "A held run keeps its
place. It goes on when the budget is raised or the period ends."

## The decision

1. **A hold has a name.** `AI.Call` answers a run's step `{:held, %{id, amount, said}}` when a budget,
   or a provider's cap that asks with a card, has no room now. Every other stop stays a failure: a
   run's own limit, a cap that "stops the step", a plugin that failed, and a call that may cost more
   than the whole cap ("Stopped: …"), which no period has room for.
2. **It waits as a timer waits.** The step answers `%{wait: %{budget: hold}}` and the engine opens a
   `MishkaAutomation.Wait` of purpose `:budget`. The step stays at the same visit and the same attempt,
   so a hold is not a retry. What it paid for before the hold is kept and handed to the woken step.
3. **One pass lets them go.** `Wait :release_held` runs every minute, and at once when a budget is
   changed or deleted, a provider's limits change, or Budget is switched off. The oldest run goes
   first, as many as fit in what the cap has left.
4. **The pass spends nothing.** A woken call passes the budget gate again, and only the gate, under
   its lock, says yes. A call that finds no room waits again.
5. **Time held does not count** against the run's time limit: a day's limit would end a run held by a
   month's budget long before the month ends. The wait keeps what was left of the limit, and its end
   moves the limit at least that far away. The time limit of its own group still ends it.
6. **A person who is watching is told at once.** A sandbox run, and so `MishkaAutomation.ask/1`, fails
   with the sentence instead of waiting.

## What we left out

- A job for each wait at the period's end. All of them would wake together, in no order, and most
  would wait again. The minute's pass wakes the oldest that fit.
- Going on without the budget. A person raises it, or switches Budget off for the site.
- A no on the card that asks for a higher cap stops no run: they wait for the period to end.

## What it costs

- One query a minute while nothing waits, whatever the sites. A site with held runs adds two, two
  more when a provider holds some, and one for each budget with room.
- After midnight a held run waits up to a minute.
- While one branch of a run is held, its other branches still follow the run's limit, and so does a
  run that waits for another workflow's run. A person's card behaves the same.
