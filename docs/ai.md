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

A kind with no row is listed as "not connected"; adding its first key, or setting its address,
makes the row. A local model (Ollama, LM Studio, vLLM) is the kind "A model on your server" with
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
- a job that must differ from another (Judge from Writing) does not use its model; jobs saved
  together are checked against each other, so a swap is one save.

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
