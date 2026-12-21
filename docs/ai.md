# AI in Automation

How an AI step finds its model. Stage 2 of the plan on #18 builds this part by part; this file
says what is real and what is still to come. The decisions: ADR 0041 (AI is one folder behind
installer events) and ADR 0042 (a provider is a row, a key is a connection, a job names a model).

## The rows

A site keeps four kinds of row, each through its own Ash actions, for a site admin on their site
and a master on any site (`master_*` actions with `site_id`):

| Row | What it is | Page |
|---|---|---|
| `MishkaAutomation.ModelProvider` | who answers: a kind, a name, an address, a wire, headers, limits, `unattended`, off with a reason | Settings, Models and providers; one provider's page |
| `MishkaAutomation.ModelProviderKey` | a connection of the site that holds the provider's key, and when it is used | the provider's Keys tab |
| `MishkaAutomation.Model` | a model of the provider, listed by its plugin or added by hand; off; its conformance mark | the provider's Models tab |
| `MishkaAutomation.ModelJob` | which model does one job, with its effort and fallback | Settings, Which model does which job |

A kind with no row is listed as "not connected" (a card on Settings with "Add a key" or "Add an
address", `Settings.Providers.cards/1`); adding its first key, or setting its address, makes the
row. The OpenAI-compatible kind ("Another provider") needs both and is named by the site, so with
no row it waits in "Add a provider" instead. A first key lists none of the plugin's models yet:
they come with the test's "listing its models" step (#263, #264); until then Add a model adds one
by its id. A local model (Ollama, LM Studio, vLLM) is the kind "A model on your server" with
the address the site gives it, for example `http://localhost:11434/v1`.

## What a step asks

A step names a job. `MishkaAutomation.AI.Models.for_job(site_id, job, started_by: :person)`
answers, in four queries:

```elixir
{:ok, %{provider: provider, model: model, effort: :medium, key: key, fallback: nil, fell_back: nil}}
```

It uses the fallback, and says why in `fell_back` (and telemetry
`[:mishka_cms, :automation_ai, :fell_back]`), when the job's model is off, its provider is off,
not connected, has no key for this run, or may not run with nobody watching (`unattended: false`
and `started_by: :itself`). With neither usable it answers `{:error, why}`; with no row for the
job, `{:error, :no_job}`.

## The rules a job row keeps

- the job is installed, and the models are of the site;
- the model is on and passed its conformance test;
- the fallback is not the model itself;
- a job that must differ from another (Judge from Writing, `ModelJob.apart/1`) shares no model
  with it by any path: not its model, not as a fallback of either, and the two never fall back to
  one model; jobs saved together are checked against each other, so a swap is one save. Should
  a saved row break this anyway, `for_job/3` treats that fallback as "stop".

## Adding a provider or a job

A plugin on `"automation:models"` adds a kind of provider, one on `"automation:model_jobs"` a
job; `docs/testing-plugins.md` shows both with the test kit (`MishkaAutomation.Test.AIProviderCase`,
`MishkaAutomation.Test.Factory.model_provider!/3`).

## Still to come

- the call itself, through ReqLLM with the provider's wire, key, headers and session header (#256);
- usage and budgets on the provider cards (#257's rows, shown by #268);
- the conformance test that marks a model (#263); until then a model added by hand cannot take a
  job, and the samples mark theirs;
- the steps that think (the later issues of Stage 2).
