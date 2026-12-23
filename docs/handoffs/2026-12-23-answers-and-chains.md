# Answers and chains, 2026-12-23

## Done

- **Nobody is asked about a tool that cannot run** (off, Never, gone). A step type says why in
  `cannot/2`; `Engine.Walk` asks it before a card opens. `trust/tool_level_test.exs`.
- **A model call that is cut keeps a usage row** (#320, closed): `Spend.Cut`, a process beside each
  call. Budgets and the pages of spend say "not all known". `ai/stop_test.exs`.
- **A run answers whoever started it** (#146, ADR 0048): the step `flow.answer`, `Run.Answer` (the
  words, the wait, the signed address), the webhook's `respond: "output"` for durable and memory
  workflows, `API.run_answer/4`, the hub's `runs.answer`. `run/answer_test.exs`,
  `triggers/webhook_answer_test.exs`.
- **A run's call to its own site's API keeps its chain** (#147, ADR 0015): `Hooks.ApiOrigin`;
  `origin:` on `API.start_run/5` and `API.signal/4`. `triggers/own_api_test.exs`.

## Open

- #146, a CMS event that waits for the workflow's word: the installer's taps first
  (mishka-group/mishka_installer#131). The step and the words are there to use.
- #147, one test: the answer of a `before_*` event carries its origin. It waits on that.

## Gotchas

- In the suite's sandbox a process keeps its connection until it ends. To see whether a process that
  waits holds one, start the suite once with a real pool (`DBConnection.ConnectionPool`, three
  connections) and read `DBConnection.get_connection_metrics/1`.
- A reply sent to an alias can arrive just before `Process.unalias/1`: take it out after
  (`Memory.call/3`).
- What a killed process knew is gone with it, so whatever must be kept is told to another one first.
