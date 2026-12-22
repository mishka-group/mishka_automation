# Handoff: the budget gate (#258, 2026-12-21)

A stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18), after #256 (the call)
and #257 (usage rows, budgets). What it left is #272.

## What is real now

- `MishkaAutomation.AI.Hooks.BudgetGate`: a plugin on `"automation:ai:before_call"`, started
  through `MishkaAutomation.Plugins.ai_hooks/0` (the core `Application` never names an AI
  module). Every model call is checked; no other step is. `docs/ai.md` "The budget gate".
- `MishkaAutomation.Spend.Gate`: the pure decision (tightest budget, `:go`, `:near`, `:cheaper`,
  `:stop`), `worst/3`, `tokens/1`.
- `MishkaAutomation.Spend.InFlight`: the worst cases of calls in flight, one row a call
  (`MishkaAutomation.SpendHold`, #272); `held/1`, `against/2`, `hold/3`, `release/0`. Released by
  `AI.Call` when a call ends, whatever it answered, and sooner by `BudgetGate.Release` on
  `"automation:spend:recorded"`. A killed call's row counts until its `until`; `:forget` deletes
  it. The gate locks the call's budgets (`FOR NO KEY UPDATE`, by id) in one short transaction, so
  no node passes a cap.
- `Spend.spent/2`: what each of a call's budgets spent in its own period, one query.
- `Spend.listing/1`: what `llm_db` lists for a model spec (prices, limits), read by the gate's
  worst case and the call's cost alike; and `record/1` now prices the kinds it can (`cost_from: :partial` for the
  rest) and answers `{:error, _}` for a cost that is not a number.
- `AI.Call`: a before-call plugin may set `fall_back: %{why:, said:}`; the call moves to the job's
  fallback (`AI.Models.to_fallback/3`, no query) and the answer says `fell_back: %{from:, why:,
  said:}`. A refusal's fallback passes the before-call plugins too (gated and held).
- `AI.Job` has `cheaper_at_warning` (on for `default` and `fast_cheap`).
- Events `"automation:budget:held"` and `"automation:budget:near"`, once a period, whatever the node (`Budget :told`);
  telemetry `[:mishka_cms, :automation_budget, :checked | :held | :near]`.
- What a budget holds since #272: `at_limit` (`:cheaper`, `:hold`, `:ask`), `per_run`, `per_loop`
  and `why`; the held and near notices in the bell (`Spend.Alert`) and Held live on Trust and
  budgets; a run not started while its budget is spent (`AI.Hooks.BudgetStart`); a provider's own
  monthly cap (`Spend.ProviderCap`, by the `provider_id` of usage rows and day lines); the card
  that asks for a higher cap (`Spend.CapCard`, a `Wait` of purpose `:cap`); Budget's switch on
  Settings (`Settings.Installed.budget/0`). `docs/ai.md` has a part for each.
- `Spend.Told` tells that a budget is held or near its line, once a period, whichever way it got
  there: the gate, a refused start, a call that reaches the cap, a cap set under what is spent. A
  refused start's transaction is rolled back, so it tells from a task of its own.
- A budget can be deleted (`Budget :remove`) and a job cleared (`ModelJob :clear`), each with its
  master twin.
- `AI.WorstCase` is what a call may cost at most; `Spend.Gate` the pure decision.
- Test kit: the stand-in's `{:hold, turn}` and `AIStandIn.release/1` keep calls in flight at once.

## Numbers

- With budgets: four queries a call that goes (budgets, holds, day lines, its own hold) and one to
  let the hold go; three for one that stops; one without budgets; two more for a provider with a cap;
  one more when a budget sets `per_run`; one before a run with an AI step starts; one after a call that cost something and one a saved
  budget (is it held now?); none for a step that calls no model (`ai/budget_gate_test.exs` counts them).
- Six calls at once, $7 spent of $10, $1 worst case each: three go, three stop, $10 spent.
- Five calls at once with no `max_tokens`, $70 spent of $100, 1024 tokens out at $10,000 a
  million ($10.24 each): two go, three stop, $90.48 spent (before the fix all five went).
- Many connections: 60 calls at once over four budgets, exactly as many go as fit
  (`ai/budget_gate_nodes_test.exs`). The added time a call is on #272.

## For the steps that think (#259, #260, #266)

- A step calls `AI.Call` with `run_id`, `step_id`, `visit`, `workflow_id`, `project_id`,
  `actor_id`, `started_by_kind` and `max_tokens`; without `max_tokens` the worst case counts the
  model's own output limit in `llm_db` (1024 on the Messages wire, 4096 elsewhere, when it lists
  none), so pass the step's own.
- `{:held, hold}`: hand it to `AI.Step.finish/2`, which waits for room (#287).
- `{:error, "Held: …"}` is final: answer `{:error, %{message: sentence, retryable: false}}`.
- Put `answer.fell_back.said` in the step's `log:` ("The cheaper model was used: …"):
  `ai/budget_gate_run_test.exs` shows it with a test step type.
- `ai.agent`'s turns are calls, so each turn is gated with no extra code.

## Open

- #287 is built (2026-12-22): a run held midway waits and keeps its place (ADR 0045, `docs/ai.md` "A run held midway").
- #58: a team's budget is not held to its site (no team rows).

## Gotchas

- The gate is on in every test (an app hook); a test with budgets near their cap sees it.
- `FRICTION.md` rows of 2026-12-21 (the event the gate sits on, the fallback move, the race, the
  grouped read).
