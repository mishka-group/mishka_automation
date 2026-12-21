# Handoff: the conformance test and "Test it" (#263, 2026-12-21)

A stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18), built on the model call
(#256). Next on the Provider page: #264 (its first key lists the plugin's models, the rest of the
board) and #265 (the Models tab reads each model's checks).

## What runs now

- `MishkaAutomation.AI.Conformance.run/2`: three steps (the key, the models that are on, the
  checks), each check of each model through `AI.Call` with `max_tokens` 64 and effort `:low`;
  every call keeps its Usage row. The checks are a plugin kind (`:ai_conformance`,
  `"automation:ai:conformance"`, `Conformance.Check`): text, usage, session_header, stream,
  typed_output, tool_call, thinking, prompt_cache, tool_search, refusal (`docs/ai.md`
  "Conformance" has what each asks and how it is judged).
- Marks: `Model.checks` (each check's key, state, sentence) and `conformance_at` through
  `:checked`; `ModelProvider.last_test`, `conformance_at`, `testing_at`, `tested_by_id` through
  `:tested`. Both actions refuse every person (their policy); the run writes them unauthorized.
- "Test it": `ModelProvider` `:test` / `:master_test` (`Settings.Providers.test/2`) refuse a
  provider that is off, not connected or still being tested, set `testing_at` and run the AshOban
  trigger `:conform` (queue `:automation`, one attempt, `on_error: :conform_failed`). The job's
  `:conform` action fires `"automation:models:test"`; `AI.Hooks.ProviderTest` (registered by
  `Plugins.ai_hooks/0`) runs the test in the job's process. A test asked over 15 minutes ago
  counts as ended (`ModelProvider.testing?/1`).
- The page follows `automation:{site}:connections` (`Topics.provider_tests/1`): its step, each
  check as a stream line, the end. Pill "Testing…" with the pulse, the band and bar of the board,
  "All its models passed" and its toast, the Overview fact "Passed just now"; a failure is a rose
  band (FRICTION).
- Telemetry: span `[:mishka_cms, :automation_ai, :conformance]`, event `[..., :checked]`.

## Recorded

- Claude Haiku 5.5 on Anthropic's API: eight calls on 2026-12-21, `max_tokens` 64 each, under one
  cent; fixtures `test/fixtures/ai/anthropic/conformance/` (scrubbed; a test reads every fixture
  for key shapes).
- OpenCode Go: recorded on both wires later on 2026-12-21 (`test/fixtures/ai/opencode_go/`); no test skips.
- Record with `mix mishka_automation.ai.record` (refuses an env file inside the project).

## Test kit

- `Test.AI.provider!(…, conformed: false)` leaves the models untested; `Test.AI.conformance_turns/2`
  gives each check's stand-in turns in order; `Test.AI.env_path!/2`.
- `Test.AIProviderCase.conformance!/2`: the conformance contract for a provider plugin's author.
- Tests: `ai/conformance_test.exs` (14), `ai/conformance_recorded_test.exs` (1 + 2 skipped + the
  fixture scan), `mishka_automation_web/provider_test_it_test.exs` (5: site admin, second tab,
  failure, master on a picked site, another site's provider refused, turned off).

## Host

New columns: `mishka_automation_model_providers.testing_at`, `tested_by_id`, `last_test`;
`mishka_automation_models.checks`. The host runs `mix ash.codegen` and `mix ash.migrate`.

## Gotchas

- ReqLLM raises `max_tokens` for an Anthropic model that thinks with a budget (FRICTION).
- Tests that plug the stand-in kind are `async: false`.
