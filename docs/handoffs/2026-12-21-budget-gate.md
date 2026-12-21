# Handoff: the budget gate (#258, 2026-12-21)

A stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18), after #256 (the call)
and #257 (usage rows, budgets). What it left is #272.

## What is real now

- `MishkaAutomation.AI.Hooks.BudgetGate`: a plugin on `"automation:ai:before_call"`, started
  through `MishkaAutomation.Plugins.ai_hooks/0` (the core `Application` never names an AI
  module). Every model call is checked; no other step is. `docs/ai.md` "The budget gate".
- `MishkaAutomation.Spend.Gate`: the pure decision (tightest budget, `:go`, `:near`, `:cheaper`,
  `:stop`), `worst/3`, `tokens/1`.
- `MishkaAutomation.Spend.InFlight`: the worst cases of calls in flight, one atomic ETS counter a
  budget; `reserve/3`, `release/0`, `sweep/0`, `others/1`, `once?/2`. Released by
  `BudgetGate.Release` on `"automation:spend:recorded"`.
- `Spend.spent/2`: what each of a call's budgets spent in its own period, one query.
- `Spend.price_list/2`, and `record/1` now prices the kinds it can (`cost_from: :partial` for the
  rest) and answers `{:error, _}` for a cost that is not a number.
- `AI.Call`: a before-call plugin may set `fall_back: %{why:, said:}`; the call moves to the job's
  fallback (`AI.Models.to_fallback/3`, no query) and the answer says `fell_back: %{from:, why:,
  said:}`.
- `AI.Job` has `cheaper_at_warning` (on for `default` and `fast_cheap`).
- Events `"automation:budget:held"` and `"automation:budget:near"`, once a period on each node;
  telemetry `[:mishka_cms, :automation_budget, :checked | :held | :near]`.
- Test kit: the stand-in's `{:hold, turn}` and `AIStandIn.release/1` keep calls in flight at once.

## Numbers

- With budgets: two queries a call (`mishka_automation_budgets`, `mishka_automation_usage_days`),
  one without; none for a step that calls no model (`ai/budget_gate_test.exs` counts them).
- Six calls at once, $7 spent of $10, $1 worst case each: three go, three stop, $10 spent.

## For the steps that think (#259, #260, #266)

- A step calls `AI.Call` with `run_id`, `step_id`, `visit`, `workflow_id`, `project_id`,
  `actor_id`, `started_by_kind` and `max_tokens`; without `max_tokens` the worst case counts no
  output.
- `{:error, "Held: …"}` is final: answer `{:error, %{message: sentence, retryable: false}}`.
- Put `answer.fell_back.said` in the step's `log:` ("The cheaper model was used: …"):
  `ai/budget_gate_run_test.exs` shows it with a test step type.
- `ai.agent`'s turns are calls, so each turn is gated with no extra code.

## Open

- #272: a held run not started, the Settings switch, the provider's own cap, the owner's alert
  and the Held broadcast, the cap's form fields, holds across nodes.
- #58: a team's budget is not held to its site (no team rows).

## Gotchas

- The gate is on in every test (an app hook); a test with budgets near their cap sees it.
- `FRICTION.md` rows of 2026-12-21 (the event the gate sits on, the fallback move, the race, the
  grouped read).
