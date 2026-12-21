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
- Test kit: the stand-in's `{:hold, turn}` and `AIStandIn.release/1` keep calls in flight at once.

## Numbers

- With budgets: four queries a call that goes (budgets, holds, day lines, its own hold) and one to
  let the hold go; three for one that stops; one without budgets; none for a step that calls no model (`ai/budget_gate_test.exs` counts them).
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
- `{:error, "Held: …"}` is final: answer `{:error, %{message: sentence, retryable: false}}`.
- Put `answer.fell_back.said` in the step's `log:` ("The cheaper model was used: …"):
  `ai/budget_gate_run_test.exs` shows it with a test step type.
- `ai.agent`'s turns are calls, so each turn is gated with no extra code.

## Open

- #272: a held run not started, the Settings switch, the provider's own cap, the owner's alert
  and the Held broadcast, the cap's form fields.
- #58: a team's budget is not held to its site (no team rows).

## Gotchas

- The gate is on in every test (an app hook); a test with budgets near their cap sees it.
- `FRICTION.md` rows of 2026-12-21 (the event the gate sits on, the fallback move, the race, the
  grouped read).
