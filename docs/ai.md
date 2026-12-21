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

## The call

Every model call goes through `MishkaAutomation.AI.Call` (#256): `text/2`, `object/2` (typed
output into a guarded_struct) and `stream/2` (`on_chunk:`), each with one
`MishkaAutomation.AI.Call.Request` (a site, a job or a model, the system prompt, the messages,
tools, `max_tokens`, and the run, step and visit that keep its usage row). It answers
`{:ok, %Answer{}}`, `{:refused, sentence}`, `{:snooze, seconds}` or `{:error, sentence}`; a
stream without its `on_chunk` function answers `{:error, sentence}` before anything is read or
sent.

```elixir
{:ok, %Answer{text: text, usage: usage}} =
  Call.text(%{site_id: site.id, job: "writing", run_id: run.id, step_id: "draft",
              messages: [%{role: "user", content: "Two words for hello."}]})
```

- **Nothing global.** The site's key (`MishkaAutomation.AI.Auth`, opened for one call), the
  provider's address, `max_retries: 0`, the timeout and the headers go to ReqLLM per call. An
  address inside the network is refused unless the host names it
  (`config :mishka_automation, MishkaAutomation.AI.Auth, private_hosts: [...]`).
- **No key in a log line.** A provider may repeat the key in its error, and ReqLLM logs a failed
  stream's answer whole from its own process ("Streaming provider/API request failed: …"), with
  no option to leave it out. So the call runs inside `AI.Auth.unlogged/2`: while it runs, its key
  sits in a table of the node, and a primary `:logger` filter that `AI.Auth` adds cuts every key
  in that table out of every log message, as it is and URL-encoded, whichever process logs it.
  Sentences are cut the same way (`AI.Said.cut/2`). No Mishka code attaches to Finch's
  telemetry (`[:finch, …]`), whose events carry the request with its headers and so the key; a
  host never lists one in `MishkaAutomation.Triggers.Bridges`.
- **Headers.** The user agent `mishka-automation/<version>`, the row's headers, and its session
  header (OpenCode's `x-opencode-session`) with one id for every call of a step (`run_id:step_id`)
  or of a conversation.
- **Keys.** In order, then the spare: a refused key (401, 403) or one over its limit (429) tries
  the next and tells `[:mishka_cms, :automation_ai, :key_refused]`.
- **Limits.** A 429, 503 or 529 snoozes for the provider's `retry-after` (else 30 seconds); the
  row's requests and tokens a minute snooze until the next minute (`MishkaAutomation.AI.Limits`).
  The job waits; nothing sleeps.
- **The Claude API rules.** Effort as `output_config.effort` with adaptive thinking on a model
  that thinks adaptively (the newest Claude models, as `llm_db` marks them), never a thinking
  budget there; an older model that thinks with a budget (`claude-sonnet-4-5`) gets ReqLLM's
  `thinking.budget_tokens` for the effort instead. Typed output through `output_config.format`
  (or `response_format`), never a forced tool; the stable prompt first with the prompt cache on; tool search past `tool_search_after`
  tools; a refusal falls back once to the job's fallback and says so (`fell_back`).
- **Usage.** One `MishkaAutomation.Usage` row a call (refused calls too), its cost the
  provider's own when it sends one, else the model's prices: a model row's own price in and out,
  and every kind of token the row has no price for (cache reads and writes always, since a row
  keeps no cache price) at the price `llm_db` lists for the model. A kind used that neither
  prices counts 0 and the row says `cost_from: :partial` (a model added by hand that `llm_db`
  does not know, with cache tokens); a row with no price of its own is priced by
  `Spend.record/1` from `llm_db` the same way.
- **Plugin points.** `"automation:ai:before_call"` may stop or change a call, or send it to the
  job's fallback (`fall_back: %{why:, said:}`; the budget gate below); the changed request is what
  is sent, and when the plugin changed its site, job, model, `attended?` or effort, the model, its
  provider and its keys are resolved again for it first. `"automation:ai:after_call"` reads the
  answer.
- **Telemetry.** The span `[:mishka_cms, :automation_ai, :call]`, and `:refused`, `:fell_back`,
  `:key_refused`. Never a prompt, an answer or a key.

Knowledge's `req_llm` embedder and reranker sign with the same `AI.Auth` and word a provider's
failure with the same `MishkaAutomation.AI.Said`.

### The budget gate (#258)

`MishkaAutomation.AI.Hooks.BudgetGate` is a plugin on `"automation:ai:before_call"`, so every
model call is checked before it is sent and no other step pays for it. For one call:

1. The budgets the call counts against (`Spend.applies/1`: the site's, its project's, its
   workflow's and its person's, day and month) and what each spent in its period
   (`Spend.spent/2`, one sum each over the month's day lines): **two queries**, one when no
   budget applies.
2. What the calls still in flight hold against each (`MishkaAutomation.Spend.InFlight`, one
   atomic ETS counter a budget, no query, no process to wait on), plus this call's worst case: a
   token for every four bytes of its system prompt and messages at the model's input price, and
   its `max_tokens` at its output price (the model row's prices, else `llm_db`'s; a missing price
   or no `max_tokens` counts as zero).
3. `MishkaAutomation.Spend.Gate` (pure) takes the tightest budget: under its warning line the
   call goes; at the line it moves to the job's fallback when the budget, the job
   (`cheaper_at_warning`: on for `default` and `fast_cheap`, off for writing, hardest and the
   judge) and the workflow's budget allow it, and the answer says "The cheaper model was used: …
   is at 85%." in `fell_back.said` for the step's log; at the cap, or when this call would pass
   it, `stop` is "Held: … is spent." and nothing reaches the provider.

Calls sent at once near a cap never pass it together on one node: each sees what the calls held
before it hold, so exactly as many go as fit (`ai/budget_gate_test.exs`, "calls at once"). A hold
ends when its usage row is kept, its process exits, its next call starts, or twice the provider's
timeout passes. Each node holds its own calls: a cluster may pass a cap by what its other nodes
hold in flight. A held budget and one at its line are told once a period on each node:
`"automation:budget:held"`, `"automation:budget:near"` and their telemetry.

### Testing a call

`MishkaAutomation.Test.AI` starts a stand-in provider on a local port that speaks both wires,
JSON and streams (`MishkaAutomation.Test.AIStandIn`; ReqLLM streams through Finch, which
`Req.Test` does not reach), makes the provider rows on a site, and waits on the call's telemetry:

```elixir
stand_in = AI.stand_in!([{:text, "Hello"}, :refusal, {:status, 429, [{"retry-after", "7"}]}])
AI.provider!(stand_in, actor: admin, tenant: site.id, wire: :openai_chat)
AI.assert_called(AI.follow_calls(), site_id: site.id, outcome: :answered)
```

`test/mishka_automation/ai/call_recorded_test.exs` replays answers recorded from real providers
(`test/fixtures/ai/`): Claude Haiku 5.5 (a cache write and read, a typed answer with adaptive
thinking), and OpenCode Go on both wires once its answers are recorded (its allowance was spent
on 2026-12-21; those tests skip until then, `TODO.md`). To record, with the keys in an env file
outside every repository:

```bash
MISHKA_AI_TEST_ENV=/path/to/ai-test.env MISHKA_AI_RECORD=1 mix test test/mishka_automation/ai/call_recorded_test.exs
```

A recording run makes about seven tiny calls and stops at a usage limit or at $0.05; the
fixtures keep the answers only, the key, the session id and account ids cut out.

### What ReqLLM lacks (#270)

- Anthropic's server-side `fallbacks` field cannot be added to the body; the call falls back
  itself.
- On the Messages wire an error keeps no headers, so `retry-after` is lost there.

## Still to come

- calls and spend on the provider cards and the jobs (#257's rows; People, the Overview and the
  Control room read them since #268);
- the conformance test that marks a model (#263); until then a model added by hand cannot take a
  job, and the samples mark theirs;
- the steps that think (the later issues of Stage 2).
