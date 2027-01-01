# Handoff: a suite for coding agents, and a price a person types

2026-12-27. `docs/coding.md` ("The suite on Evals", "What a runner is sent") says what it does, `docs/evals-plugins.md`
how a subject waits.

- **No second engine:** a try is a `CodingTask` of the kind `:eval`, made by `Coding.Eval.Work` and found again by its
  `step_key`, `eval:<run>:<case>:<try>`. Whatever changes for every coding task changes for a try too.
- **A new place that tells kinds of tasks apart** has to answer for `:eval` as well. It belongs to nobody's floor
  (`Coding.Floor`), ends without a person (`Checks.Outcome`) and asks nobody (`Coding.Tasks.Ask`).
- **What says nothing of the agent is no result:** checks that could not run, a machine that was away or could not start
  it, a person who stopped it. A limit that was reached is the agent's own, so the case fails.
- **A subject that `waits`** is asked for the same try until it is over, so `outcome/2` must find its work and never start
  it twice. The run keeps which examples wait in `about.waiting` and asks those first.
- **The cost comes a moment after the end:** the runner tells its last turn late, so `Work` waits up to two minutes for it.
- **A price a person typed** is for a model by its name (`Machines.Price`), and goes before the lists
  (`Dispatch.Prices.typed/2`). Whoever reads the price of a machine's model asks `Dispatch.Ready.model/1`.
- **A host** needs `mix ash.codegen` and `mix ash.migrate` for `price`, `priced_at` and `priced_by_id` of the machines.
- **Tried with a real model:** OpenCode with deepseek-v4.1-flash solved a small case in one round, 59 seconds and
  $0.027 at a price typed for the machine. The runner, its sandbox and the checks were real, GitHub's API a stand-in.
- Tests: `test/mishka_automation/coding/eval/suite_test.exs`, `test/mishka_automation_web/coding/eval_suite_page_test.exs`,
  "work that takes longer than a try" in `test/mishka_automation/evals/runner_test.exs`.
