# Handoff: model providers, models and jobs as rows (#255, 2026-12-21)

The second stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18), built beside
#257 (usage and budget rows). No model is called yet: that is #256.

## What runs now

- **Plugin kinds** `:model_providers` on `"automation:models"` (`MishkaAutomation.AI.Provider`) and
  `:model_jobs` on `"automation:model_jobs"` (`MishkaAutomation.AI.Job`). The core's providers:
  Anthropic, OpenAI, Google, a model on your server (Ollama, LM Studio, vLLM: the row gives the
  address), another OpenAI- or Anthropic-compatible address. The core's jobs: Default, Fast and
  cheap, Writing, Hardest, Judge (Judge differs from Writing).
- **Rows** (each with `master_*` twins): `ModelProvider`, `ModelProviderKey` (a connection of the
  site; secrets never in headers), `Model` (listed by the plugin or added by hand; off;
  `conformance_at`), `ModelJob` (one per job and site: model, effort, fallback).
- **`MishkaAutomation.AI.Models.for_job/3`**: model, effort, key and fallback in four queries,
  with why it fell back (telemetry `[:mishka_cms, :automation_ai, :fell_back]`).
- **Pages**: Settings, Models and providers and the Provider page read and write the rows
  (`MishkaAutomation.Settings.Providers`); the hub's `provider` and `model` switches too. No
  `StandIns` job, provider, model or limit function is left. A master on All sites is asked to
  pick a site (a provider is one site's).
- **Test kit**: `MishkaAutomation.Test.AIProviderCase` (a developer's provider plugin),
  `MishkaAutomation.Test.Factory.model_provider!/3`, `Dev.Generator.model_provider/1`,
  `model_provider_key/1`, `model/1`, `model_job/1`, `conformed/1`.
- **Boundary**: `test/mishka_automation/ai/boundary_test.exs` fails when a module outside
  `MishkaAutomation.AI` names an AI module (ADR 0041).
- Docs: `docs/ai.md`, ADR 0041 and 0042, `docs/testing-plugins.md` "A model provider and a job",
  GLOSSARY "AI".

## For the owner's host (:4030)

Four new tables: run `mix ash.codegen` and `mix ash.migrate` in `mishka_cms` after pulling, then
restart. `mix dev_reset` (or the samples' seed) adds an Anthropic provider with four conformed
models and the five jobs set; the sample connection "Anthropic key" becomes its key when present.
On a database seeded before, Settings shows every kind as "not connected" until a key is added.

## Left for #256 and later

- The call: ReqLLM with the provider's spec per wire (`Provider.chat_spec`, `messages_spec`, the
  plugin's `spec/2`), `Provider.headers/3` (user agent, row headers, plugin headers, session
  header), the key through the connection's signing, limits enforced (#256, #257's gate).
- The conformance test that sets `conformance_at` (#263). Its `:conformed` actions are skipped
  as hub tools (`hooks/agent_actions.ex`): no person may call them.
- Calls and spend on the cards are still samples (`Settings.Sample.provider_stats/1`,
  `model_calls/1`, `job_calls/1`; #268).
- Add a model takes a typed id; a searchable picker of the plugin's catalog is still to come.

## Gotchas

- `Plugins.values/1` answers a struct: no `values[:key]` (FRICTION.md 2026-12-21).
- An aggregate over another tenant resource needs `multitenancy :bypass` for a master's All sites
  read (FRICTION.md 2026-12-21).
- Rows written in `Ash.DataLayer.transaction/4` must return their notifications and send them
  after (FRICTION.md 2026-12-21).
- GitHub Actions do not start (billing), so CI has not run this commit; the full suite ran
  locally in the lane worktree.

## Fixes after the check (2026-12-21)

- The judge never uses the writer's model by any path: `ModelJobRules` refuses the judge's model
  as the writer's fallback (and the other way round) and the two falling back to one model;
  `planned_jobs` now carries `{model_id, fallback_id}`. `for_job/3` reads the job's row with the
  rows of `ModelJob.apart/1` in its first query and drops a fallback one of them uses ("stop").
  The seed's Writing falls back to Haiku now (FRICTION.md 2026-12-21).
- Settings draws a card for every installed kind with no row ("Add a key", "Add an address"),
  except the OpenAI-compatible kind (`Providers.cards/1`). The head says "Levels and budgets" and
  opens the Trust page, as the board does.
- Sample chips on Settings: the jobs' Calls today head and the three sample facts (conformance,
  cache hits, refusals); `TODO.md` points them at #263, #265 and #268.
- A new key's name is the first "<provider> key", "<provider> key 2", … no connection of the site
  holds (`Providers.key_name/2`, read when the form opens).
- Turning a model or a provider off names the jobs that fall back to it too.
- Left: a first key lists none of the plugin's models; #255 left the pages' controls to their
  stages, and the test's "listing its models" step is #263/#264 (`TODO.md`).
- The jobs table's save bar ("Changes not saved", Discard, Save the jobs) stays, deliberately: it
  is how the gervaz form saves every job in one transaction, and the board draws the same bar
  while its jobs hold changes (`jobsDirty` in `Settings.page`).

## Fixes after the second check (2026-12-21)

- A job's model or fallback that may no longer take a job (turned off, its provider off, or not
  tested) stays the chosen value of its select, marked "(off)" or "(not tested)"
  (`Providers.jobs/2`'s `labels`, `JobRows.with_own/3`), so a save posts it unchanged.
- `Providers.save_jobs/3` writes only the jobs typed differently from their rows; the others still
  count in `planned_jobs` for the judge rule. Saving the judge no longer refuses on Default's
  fallback turned off since; touching Default itself still says its fallback is off.
- Turning a model or a provider off says a job stops when its fallback is "stop" (or off too),
  and that it uses its fallback only when it has one it can use.
- Left as the board draws it: a card with "Add a key" opens the provider's page, whose band has
  the "Add a key" button (`Settings.page` `go: H.go({ provider: p.id })`, `Provider.page` band);
  the board does not open the key form from Settings.
