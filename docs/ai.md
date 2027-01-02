# AI in Automation

How an AI step finds its model, what a call does, what it costs, and how an extension adds to it
(Stage 2 of the plan, #18). What is not built yet is at the end, each with its issue. The decisions:
ADR 0041 (AI is one folder behind installer events), 0042 (a provider is a row, a key is a
connection, a job names a model), 0043 (an agent is one step, one piece a turn), 0044 (a tool call
runs once) and 0045 (a held call waits). What each fence keeps out:
[ai-security-review.md](ai-security-review.md). For a site owner:
[the AI steps in the guide to every step](artifacts/guides/04-steps/index.html#ai).

| I want to | Read |
|---|---|
| ask a model once from my extension | [Ask a model in one call](#ask-a-model-in-one-call-269) |
| add an AI step type | [The steps](#the-steps-259), then "An AI step type" in [testing-plugins.md](testing-plugins.md#an-ai-step-type), a whole module with its tests |
| add a model provider or a job | [Adding a provider or a job](#adding-a-provider-or-a-job), [Conformance](#conformance), then "A model provider and a job" in [testing-plugins.md](testing-plugins.md#a-model-provider-and-a-job) |
| read, change or refuse a model call | "Plugin points" of [The call](#the-call), then "A plugin on every model call" in [testing-plugins.md](testing-plugins.md#a-plugin-on-every-model-call) |
| refuse an agent's tool call, or have a person asked | [The agent step](#the-agent-step-260), `"automation:ai:tool:before_call"` |
| know what holds a call back | [The budget gate](#the-budget-gate-258), [A run held midway](#a-run-held-midway) |
| test it with no key and no network | [Testing a call](#testing-a-call) |

## The rows

A site keeps four kinds of row, each through its own Ash actions, for a site admin on their site
and a master on any site (`master_*` actions with `site_id`):

| Row | What it is | Page |
|---|---|---|
| `MishkaAutomation.ModelProvider` | who answers: a kind, a name, an address, another one of the same host where it embeds (`embeds_url`, [knowledge.md](knowledge.md) "Embedding"), a wire, headers, limits, `unattended`, off with a reason | Settings, Models and providers; one provider's page |
| `MishkaAutomation.ModelProviderKey` | a connection of the site that holds the provider's key, and when it is used | the provider's Keys tab |
| `MishkaAutomation.Model` | a model of the provider, listed by its plugin or added by hand; off; its conformance mark | the provider's Models tab |
| `MishkaAutomation.ModelJob` | which model does one job, with its effort and fallback | Settings, Which model does which job |

A kind with no row is listed as "not connected" (a card on Settings with "Add a key" or "Add an
address", `Settings.Providers.cards/1`); adding its first key, or setting its address, makes the
row. The OpenAI-compatible kind ("Another provider") needs both and is named by the site, so with
no row it waits in "Add a provider" instead. A first key adds only the plugin's current models
(#265): the newest of each family (`AI.Provider.catalog/1` marks `current?`; the family is the id
without its version tokens), then Test it tests the models that are on. The rest of the plugin's
list waits in "Add a model" on the provider's page, searchable and 20 a page
(`MishkaAutomation.ProviderCatalogModel`), beside a model added by its id; "Add and test it" tests
that model alone (`ModelProvider.testing_models`) and no job may take it until it passes. Pressed
again for a model that did not pass, it tests that model again. A model added by hand is removed in
its drawer; one a job uses or falls back to, or a step of a workflow names, is refused, naming them
(`Validations.ModelUnused`).

A kind at an address (`needs: :address` or `:both`) may be added again and again: its page under the kind's key adds the
next one, under a name of its own (it follows the address, `Settings.ProviderKeyForm.named/2`). So a provider is never
looked up by its kind: a step and a job name the model's row, Knowledge names the provider's slug, a usage row its
`provider_id` (`Spend.Page.own/3`). "Remove this provider" (`Settings.Providers.remove/2`) takes such a one away with its
models when no job, step or Knowledge setting uses it; its usage rows and its key's connection stay. A hosted provider is
turned off instead.

A provider's limits (its Limits tab) are developer options: a provider plugin gives its own
defaults with `limits:` (`rpm`, `tpm`, `cap`, `at_cap`, `timeout`, `tries`), each one left out is
Automation's (`ModelProvider.defaults/1`), and a site's saved ones win. A local model (Ollama, LM Studio, vLLM) is the kind "A model on your server" with
the address the site gives it, for example `http://localhost:11434/v1`.

## What a step asks

A step names a job. `MishkaAutomation.AI.Models.for_job(site_id, job, started_by: :person)`
answers, in four queries:

```elixir
{:ok, %{provider: provider, model: model, effort: :medium, key: key, fallback: nil, left_out: nil, fell_back: nil}}
```

It uses the fallback, and says why in `fell_back` (and telemetry
`[:mishka_cms, :automation_ai, :fell_back]`), when the job's model is off, its provider is off,
not connected, has no key for this run, or may not run with nobody watching (`unattended: false`
and `started_by: :itself`). With neither usable it answers `{:error, why}`; with no row for the
job, `{:error, :no_job}`.

A fallback that did not pass Safety is no fallback in any run, live workflows included (ADR 0091): it stands in
`left_out`, an error is `{:error, {why, left_out}}`, and a call that ends with nothing to fall back to says "No
second model answered: … did not pass Safety." Everything that asks a job's models goes through `for_job/3`, so it
holds for steps, agents, the assistant, the judge, the evals of a workflow and its night on the second models. A model
Safety did not try yet still answers.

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
job. [testing-plugins.md](testing-plugins.md#a-model-provider-and-a-job) shows a whole module of each
with the test kit: `MishkaAutomation.Test.AIProviderCase` for the contract and the conformance test,
`MishkaAutomation.Test.Factory.model_provider!/3` and `MishkaAutomation.Test.AI.provider!/2` for the
rows of a site.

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
  (`config :mishka_automation, MishkaAutomation.AI.Auth, private_hosts: ["localhost"]`), and the
  call connects to the address that was checked, never to what the name answers a moment later
  (`StepType.Net.Pinned`). The Provider page asks the address before it saves one, with a key or
  with none, so "A model on your server" that the host does not allow, or that does not answer, is
  not saved; the refusal says what to add to `private_hosts`. A key goes over https only, but for a
  host of `private_hosts` and the server itself (`MishkaAutomation.Connection.Address`).
- **A key is the whole site's.** The connection behind a provider's key must be one everyone on the
  site may use. Another one is refused when it is saved, and at the call.
- **A failed call is one line.** It names the provider, the model, the site, the status and the
  kind of failure (`AI.Said.warn/2`), and nothing of what was sent or answered. ReqLLM's own lines
  about a failed call hold the answer whole, with no option to leave it out, so
  `MishkaAutomation.Application` turns them off.
- **No key in a log line.** A provider may repeat the key in its error, and a library of the call
  may log it. So the call runs inside `AI.Auth.unlogged/2`: while it runs, its key
  sits in a table of the node, and a primary `:logger` filter that `AI.Auth` adds cuts every key
  in that table, as it is and URL-encoded, out of every log event of ReqLLM, Finch, Req and Mint
  (read from the `application` metadata their `Logger` calls carry) and every crash report,
  whichever process logs it, in the message and in the metadata (a `crash_reason` and its
  stacktrace's arguments); an event is copied only when it holds a key. Every other event (an SQL
  line, a line of Mishka code) is passed on at once, with no table read: under 100 ns a line
  however many keys are in flight. A key leaves the table when its call answers, raises or
  throws, and when its process dies; the filter is in place before the first key, comes back if
  `:logger` ever dropped it, and never raises (an event read while the table goes is dropped).
  The table outlives its owner: its heir, `AI.Auth.Heir`, starts first in the extension's
  supervision tree, keeps the table with every key still cut when the owner is killed and gives
  it to the next owner; a stopped heir leaves it with the owner, and the heir started again is
  named its heir.
- **No typed key in a crash report.** A key that is only being typed is in no table yet, so it cannot
  be cut by its value. The six pages a key or a secret is typed on run
  `on_mount(MishkaAutomationWeb.SecretPage)`: it marks the page's process, and a primary `:logger`
  filter writes each of its error events again with the page, the exception's name and the
  stacktrace's arities only. A new page with a key field takes that line, and `log: false`.
  Sentences are cut the same way (`AI.Said.cut/2`). No Mishka code attaches to Finch's
  telemetry (`[:finch, …]`), whose events carry the request with its headers and so the key; a
  host never lists one in `MishkaAutomation.Triggers.Bridges`.
- **Headers.** The user agent `mishka-automation/<version>`, the row's headers, and its session
  header (OpenCode's `x-opencode-session`) with one id for every call of a step (`run_id:step_id`)
  or of a conversation.
- **Keys.** In order, then the spare: a refused key (401, 403) or one over its limit (429) tries
  the next and tells `[:mishka_cms, :automation_ai, :key_refused]`.
- **Limits.** A 429, 503 or 529 snoozes for the provider's `retry-after` (else 30 seconds); the
  row's requests and tokens a minute snooze until the next minute (`MishkaAutomation.AI.Limits`,
  each node counting alone and taking its share of them, #270). The job waits; nothing sleeps. The
  monthly cap is read by the budget gate ("The provider's own cap" below).
- **Tries after a failure.** No answer in time, a server error (a 5xx but 503 and 529) or a broken
  connection is tried again in place, up to the provider's `tries` (0 asks once), before it counts
  as failed; then the job's fallback is asked, with its own provider's tries, and the answer says
  `fell_back: %{from:, why: :failed}`. The wait before each try doubles from one second to at most
  eight (3 seconds in all with the default two tries, 23 with five); it holds the job's process,
  which is why it is short, and a slow down is never waited for this way. Each try passes the
  budget gate and the minute limits again, opens its key again (three queries a try, none without
  one) and tells `[:mishka_cms, :automation_ai, :tried_again]`.
  A stream that already sent a word to the page is not started again. A stream that broke after
  the provider counted its prompt keeps a usage row at the call's key with `:try:n` after it, so a
  step run again after a crash counts nothing twice. The step's own retry applies on top, and its
  time limit ends the tries.
- **The Claude API rules.** Effort as `output_config.effort` with adaptive thinking on a model
  that thinks adaptively (the newest Claude models, as `llm_db` marks them), never a thinking
  budget there; an older model that thinks with a budget (`claude-sonnet-4-5`) gets ReqLLM's
  `thinking.budget_tokens` for the effort instead (with `max_tokens` raised above it). A model
  added by hand thinks when `llm_db` says so at the provider of the row's address, the one at the
  same host sharing the most of its path (`AI.Provider.model_abilities/3`; OpenCode Go's
  `deepseek-v4.1-flash` on both wires); the call, the budget gate and "Test it" read it there.
  `max_tokens` is the answer's budget: on the OpenAI chat wire, where thinking counts in it, a
  model that thinks gets room on top (`AI.Provider.most_tokens/4`: 1024 at `low`, 4096 at
  `medium`, 8192 at `high` or no effort, 16384 at `max`); on the Messages wire a model that thinks
  with a budget gets the budget and 201 more when its `max_tokens` is not above the budget (1225
  at `low`), the number ReqLLM sends. An answer cut at `max_tokens` with
  nothing in it fails with "The model used all its tokens thinking and gave no answer; raise
  Longest answer (tokens) or lower the effort.", never an empty answer; its usage row is kept.
  Typed output through `output_config.format`
  (or `response_format`), never a forced tool; the stable prompt first with the prompt cache on; tool search past `tool_search_after`
  tools; a refusal falls back once to the job's fallback and says so (`fell_back`).
- **Anthropic's own fallback.** The newest Claude models (`AI.Provider.server_fallback/2`) are sent
  `fallbacks: "default"` with its beta header for text and typed output, through a Req plugin
  (`AI.Call.Wire`): when the model refuses, Anthropic asks another of its models in the same call.
  The answer names that model, `fell_back` says `:refusal`, and each attempt keeps a row at its own
  model's price (the refused one at the key with `:declined`; Anthropic does not bill some of
  them, so that row may count a little high). The budget gate counts both attempts. When both
  refuse, the job's fallback is asked. A stream and an agent's turn are not sent it (below), nor is
  a call that names its model (a compared model, "Test it") or a job that must not share a model
  with another (writing and the judge).
- **Usage.** One `MishkaAutomation.Usage` row a call (refused calls too), its cost the
  provider's own when it sends one, else the model's prices: a model row's own four (`price_in`,
  `price_out`, `price_cache_read`, `price_cache_write`), and every kind of token the row has no
  price for at the price `llm_db` lists for the model. Cached tokens read, with neither, cost the
  row's price in, which they never pass. Tokens written to the cache, with neither, are not
  guessed: a provider may bill them above its price in, so they count 0 and the row says
  `cost_from: :partial`, the "+" beside an amount, until a price is typed or listed. So does any
  other kind used that neither prices. A row with all four empty is priced by `Spend.record/1`
  from `llm_db` alone. A row already written keeps its cost when a price changes.
- **The price list.** `llm_db`'s prices are those of its release; `MishkaAutomation.Spend.Prices`
  reads the public list they come from (`models.dev`) once a day (`MishkaAutomation.PriceList`'s
  job) and lays the prices that changed over them, for every site. The request is one GET of the
  whole list: it names no site, model or key. A price typed on a model's row is never touched and
  stays first. A refresh that fails keeps the last good prices; Trust and budgets says since when,
  with Try again. `config :mishka_automation, MishkaAutomation.Spend.Prices, url: false` reads
  nothing.
- **Plugin points.** `"automation:ai:before_call"` may stop or change a call, or send it to the
  job's fallback (`fall_back: %{why:, said:}`; the budget gate below); the changed request is what
  is sent, and when the plugin changed its site, job, model, `attended?` or effort, the model, its
  provider and its keys are resolved again for it first. `"automation:ai:after_call"` reads the
  answer.
- **Telemetry.** The span `[:mishka_cms, :automation_ai, :call]`, and `:refused`, `:fell_back`,
  `:key_refused`. Never a prompt, an answer or a key.

Knowledge's `req_llm` embedder and reranker, and its parser of recordings, call the site's providers
through `MishkaAutomation.AI.OnProvider` (#271, #294, #316): the same keys in order, address, limits a minute,
sentences, `before_call` and `after_call` plugins, budget gate, holds, provider's monthly cap and
usage rows. The call it makes is a request of kind `:embed` or `:rerank` whose messages are the
texts, one each, or `:transcribe`, whose one text is the recording's name and whose `seconds` are the
most it may hold. Its row is of kind `:knowledge`, with the job `knowledge.embed`,
`knowledge.query`, `knowledge.rerank` or `knowledge.transcribe` (which keeps its `seconds`, billed at
the site's typed price for a minute), so the pages of spend show Knowledge on its own line and
never among the models' answers. A held batch waits and a held search answers by words: see
[knowledge.md](knowledge.md), "What it costs".

A provider with no key (a model on your server) is called with ReqLLM's `auth_mode: :none`, so no
authorization is sent.

### The budget gate (#258)

What a site spent, and its limit, is read by everybody who holds the workflow or the run area, a role in a project or
none (`MishkaAutomation.Usage.readers/0`): it is the site's one budget, and it says why a run stops.

`MishkaAutomation.AI.Hooks.BudgetGate` is a plugin on `"automation:ai:before_call"`, so every
model call, Knowledge's embeds, reranks and recordings among them, is checked before it is sent and no other step pays for it. For one call:

1. In one short transaction, **four queries** for a call that goes (one when no budget applies),
   and one more to let its hold go once it ended (`ai/budget_gate_test.exs` counts them):
   the budgets the call counts against, locked (`Spend.applies/2`: the site's, its project's, its
   workflow's and its person's, day and month); what the calls still in flight hold
   (`MishkaAutomation.Spend.InFlight`, one `MishkaAutomation.SpendHold` row a call); what each
   budget spent in its period (`Spend.spent/2`, one sum each over the month's day lines); and the
   call's own hold.
2. What the call holds is its worst case:
   - its prompt, a token for every four bytes of its system prompt, its messages and its tools'
     definitions, at the model's input price, or at its cache-write price when that is
     higher (a call with the prompt cache writes its prompt at it);
   - its `max_tokens` at its output price, with the room a model that thinks gets
     (`AI.Provider.most_tokens/4`, the number the call sends); with no `max_tokens`, the model's own output limit in
     `llm_db` (what ReqLLM sends by default), else 1024 on the Messages wire (ReqLLM's default
     there) and 4096 on the others;
   - the same again at the prices of the dearest model Anthropic may ask itself when this one
     refuses (text and typed output only).

   The prices are the model row's, else what `llm_db` lists for the model the call sends
   (`Spend.listing/1`, the same lookup the call's own cost reads). **A model with no price
   anywhere counts as zero**, as its usage row does, so a budget holds nothing back for it: give
   a model `llm_db` does not know (a gateway's, one added by hand) its prices on its row.
3. `MishkaAutomation.Spend.Gate` (pure) takes the tightest budget: under its warning line the
   call goes; at the line it moves to the job's fallback when the budget (`at_limit: :cheaper`),
   the job
   (`cheaper_at_warning`: on for `default` and `fast_cheap`, off for writing, hardest, the
   judge, the assistant, `what_changed` and `lesson_writer`) and the workflow's budget allow it, and the answer says "The cheaper model was used: …
   is at 85%." in `fell_back.said` for the step's log; at the cap, or when this call would pass
   it, `stop` is "Held: … is spent." and nothing reaches the provider. A budget may also hold one
   run: `per_run` dollars (what the run spent, one more query only when a budget sets it, with
   what its calls in flight hold and this call's worst case) and `per_loop`, how many times a
   loop may go around (the step's `visit`). `stop` then says which limit it was and what to do
   about it: raise that field of the budget, or use a cheaper model.

   A group of a workflow may hold its own part of a run ("Budget for the group", its draft's
   `budget`): `MishkaAutomation.Spend.GroupCap`, asked here too. A step carries the budgets of the
   groups around it (`group_budgets`), a usage row, a hold and a coding task the groups' keys
   (`groups`), and the calls of one run ask one after another (an advisory lock), so steps side by
   side never pass it together. Two queries more, none for a step in no such group. The most one run
   of a workflow may spend (`limits.max_cost`, set in the workflow's code or by an agent, which never
   raises it) is held the same way, as a group that holds every step.

Calls sent at once near a cap never pass it together, on any number of nodes: the lock of their
budget (`FOR NO KEY UPDATE`, always taken in the order of the budgets' ids) lets them read and hold
one after another, so exactly as many go as fit (`ai/budget_gate_nodes_test.exs`, on real
connections; `ai/budget_gate_test.exs`, "calls at once"). The lock is never held while a model is
asked. A hold ends when its call ends, however it ended (an answer, a refusal, an error, a snooze,
a timeout or a plugin's stop: `AI.Call` lets it go; a kept usage row lets it go a moment sooner).
A killed call's hold counts for as long as the call could have taken, then for nothing: twice the
provider's timeout, or a step's longest try (20 minutes) for a stream, whose timeout is only the
wait for its next piece. `SpendHold`'s `:forget` deletes such rows each hour. A refusal's fallback
and each new try pass the gate as calls of their own. A held budget and one at its line are told
once a period, on whatever node (`MishkaAutomation.Spend.Told`, which marks the row with
`Budget :told`), and again once the cap, what happens there or the warning line is changed:
`"automation:budget:held"`, `"automation:budget:near"`, their telemetry, and one notice in
the bell (`MishkaAutomation.Spend.Alert`) to whoever set the budget and, for a workflow's, its
owner; with neither, to those who hold all of Automation. A budget is told held whichever way it
gets there: a call the gate stops, a refused start (`BudgetStart`), a call whose cost reaches the
cap (`BudgetGate.Release`, one query a call that cost something) and a cap set at or under what is
spent (`Resources.Notifiers.TellHeld`, one query a save). A budget that stopped a call shows Held
on Trust and budgets at once, though a little of its cap may be left.

### The provider's own cap

The most a provider's models may cost its site in a calendar month (`cap` of its Limits, US
dollars, 0: none; `MishkaAutomation.Spend.ProviderCap`). The gate reads it after the budgets, in
the same transaction, with the provider's row locked: what the month's day lines with its
`provider_id` cost, what its calls in flight hold, and this call's worst case. The id, not the
kind: a site may have two providers of one kind. At the cap, `at_cap` says what happens:

- `fallback` (the default): the call moves to the job's fallback, when that fits its own
  provider's cap and the budgets; the answer's `fell_back` is `why: :provider_cap` with the
  sentence for the step's log. With no such fallback it stops;
- `stop`: "Held: Anthropic's cap of the month is reached. Raise the cap in the provider's Limits, or
  wait for the next month.", and the step fails;
- `ask`: a step of a run waits for room (below), any other call stops, and a card asks for a higher
  cap.

The first call it stops in a month tells those who set up the providers and the owner of the
stopped workflow (`automation:provider:capped`, `Spend.Alert.capped/2`); changed limits tell
again. Two queries more for a provider with a cap, none for one without.

### The card that asks for a higher cap

A budget with `at_limit: :ask` ("Ask the owner with a card") and a provider with `at_cap: "ask"`
open one card a period in Decisions when they stop a call (`MishkaAutomation.Spend.CapCard`, a
`Wait` of purpose `:cap`, opened by `Spend.Alert`). It asks whoever set the budget when they may
raise it, else those who hold all of Automation; for a provider, those who set up the providers;
and Decisions tells them. The answer is an amount in US dollars above the cap:
`Changes.CapAnswered` raises the cap to it as the person who answers, so `Budget :change`'s and
`ModelProvider :update`'s own policies decide, and the next call goes. It never takes a cap away.
A reject leaves the cap, is never kept as a lesson (`Card.lesson?/1`), and no second card opens in
the period. The card ends with the period, and closes when the cap is changed elsewhere or the
budget is deleted (`Changes.CloseCapCard`).

### A run whose budget is spent

`MishkaAutomation.AI.Hooks.BudgetStart`, on `"automation:run:before_start"`, refuses to start a run
whose workflow's, project's, site's or starter's budget is at its cap, with the gate's own sentence:
a manual start answers it and a trigger's signal keeps it as its note. One query (the budgets with
what each spent, `Spend.standing/1`); none, and no refusal, for a sandbox run and for a workflow
with no step of the kind `:ai`, which spends nothing on models. A run that is going and meets a
held budget waits (below).

### A run held midway

A step of a run whose call a budget has no room for waits, and its run keeps its place (#287, ADR
0045). The call answers `{:held, %{id, amount, said}}` instead of a sentence, `AI.Step.finish/2`
turns it into a wait, and the engine opens a `Wait` of purpose `:budget`
(`Resources.Fragments.WaitBudget`). While it waits there is no job, the step stays at its visit and
its attempt, and the time does not count against the run's limit. What the step paid for before the
hold (the answers, the files its skills read, a comparison's other candidates, an agent's turns) is
kept, so no turn is asked or billed twice.

`Wait :release_held` (`Resources.Actions.ReleaseBudgetHeld`) lets the runs go: every minute, and at
once when a budget is changed or deleted, a provider's limits change, or Budget is switched off for
the site. The oldest run goes first, as many as fit in the cap less what is spent and in flight, at
most 50 a site in a pass. Each call passes the gate again, so the cap is never passed; one that
finds no room waits again. A new day or month is found by the minute's pass.

These still fail at once, since waiting would not help: a run's own `per_run` and `per_loop`, the
budget of a group (One run links the group in the builder), a
provider whose cap stops its steps, a plugin that failed, a sandbox run (`MishkaAutomation.ask/1`
among them), and a call that may cost more than the whole cap ("Stopped: this call could cost
$10.24, more than the site's budget of the month holds in all ($1.00). …"). Such a step is not tried
again, whatever its retry policy says: the call answers `t:MishkaAutomation.AI.Call.final/0` beside its
sentence, so it holds for a site of any language. The row of the step keeps what stopped its call
(`StepRun.call_stopped_by`, `t:MishkaAutomation.Spend.Gate.call_stopped_by/0`): a budget's or a provider's id,
with the limit of a run it reached, or the group's key. By it One run and the assistant link the budget, the
provider's Limits or the group, for a person who may read them, and a trial of an example says that a budget
stopped it instead of calling the example wrong. A row from before it was kept is read by its sentence, which
only a site in English wrote so. A plugin that stops a call may name what did it, `call_stopped_by` beside
`stop`; without it the row keeps an empty map.

A waiting run takes one of its workflow's runs at once, as one that waits for a person does. It ends
when a person stops it, or when its group's own time limit passes. One run names what holds it and
links it, Runs has the State "Held by a budget", and a row of Trust and budgets counts the runs that
wait. One query a minute while nothing waits; two more for a site with held runs, two more when a
provider holds some, and one for each budget with room. Telemetry
`[:mishka_cms, :automation_budget, :released]`.

A step type of an extension waits the same way: answer
`{:ok, %{wait: %{budget: %{id:, amount:, said:}}}}`, and it is called again with
`resume: %{"budget" => "room"}`.

### Deleting a budget, clearing a job

"Delete this budget" on Budget of <name> (`Budget :remove`, `:master_remove`) asks first, and names
the budgets that still hold its calls or says that nothing limits them (`BudgetForm.covered/1`);
the runs that wait for room in it go on.
Whoever may raise a budget may delete it, so its own owner may not. On Settings a job set to "No
model" loses its row when the jobs are saved (`ModelJob :clear`, `:master_clear`), and its steps
stop until it has a model again.

### Off for a site

Settings lists Budget among the plugins (`Settings.Installed.budget/0`, `mishka_automation_budget`),
the one of Automation's own that a site may switch off; a master on All sites sets every site's
default. Off, `BudgetGate` and `BudgetStart` answer at once, from memory and with no query: no
budget and no provider's cap holds the site's calls, and what each cost is still kept. Trust and
budgets says so over its budgets. The other
plugins of `"automation:ai:before_call"` keep running. An agent that switches it
through the hub asks a person first, as for any plugin.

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
thinking), and OpenCode Go on both wires, text and stream. To record, with the keys in an env file
outside every repository:

```bash
MISHKA_AI_TEST_ENV=/path/to/ai-test.env mix mishka_automation.ai.record test/mishka_automation/ai/call_recorded_test.exs
```

A recording run makes about seven tiny calls and stops at a usage limit or at $0.05; the
fixtures keep the answers only, the key, the session id and account ids cut out.

### What ReqLLM lacks (#270)

ReqLLM 1.33 has no option for Anthropic's `fallbacks` and drops an error's headers on the Messages
wire; `AI.Call.Wire` adds both for text and typed output. For a stream it needs three things of
ReqLLM, so a stream falls back on the job's fallback only:

- an option that puts `fallbacks` in the Messages body;
- `usage.iterations` kept in the stream's metadata;
- the `fallback` content block kept in the stream and in `ReqLLM.Context`, since Anthropic needs it
  back in place in the next turn of a conversation.

## The steps (#259)

Four one-call step types come from the AI folder on `"automation:step_types"`
(`MishkaAutomation.AI.Hooks.StepTypes`), on the AI shelf (family `ai`). Each makes one model
call through `AI.Call` and is `kind: :ai`, `effect: :none`, `repeat: :keyed`, `waits: true`,
`memory: false`.

| Step | Settings | Outcomes | Output |
|---|---|---|---|
| `ai.generate` (Generate) | the shared ones below | `ok`, `refused` | `text` |
| `ai.extract` (Extract) | the shared ones, and `fields` (each `name`, `kind`: text, number, whole_number, yes_no, date or list, `needed`, `help`, `most`, the letters a text may have, and `choices`, the only answers it may be or a list may hold, apart by commas) or `shape` (a guarded_struct module an extension offers: `Extract.shapes/0`, under `shapes` on `"automation:step_types"`), and `heading` (the text field whose line no other text of the answer opens with: one that repeats it has the line taken off) | `ok`, `refused`, `invalid` | one value per field (`errors` and `answer` on `invalid`) |
| `ai.classify` (Classify) | the shared ones, `labels` (each `key` and what it `means`, two at least) and `unsure` (may answer unsure, on by default) | one per label, `unsure`, `refused` | `label`, `why`, `confidence` (0 to 100) |
| `ai.answer` (Answer from notes, #313) | the shared ones without `prompt`, `question` and `sources` (one `{{path}}`: the hits of a Search Knowledge step) | `answered`, `no_answer`, `refused` | `answer`, `text`, `sentences`, `cited`, `removed`, `why` |

The shared settings: `job` (`default`) or `model_id`, `effort`, `instructions`, `max_tokens` (1024,
also the budget gate's worst case for the call) and `skills` (`AI.StepType.CallFields`), and
`prompt` (`{{path}}` placeholders, `AI.StepType.PromptFields`) where the author writes it. Generate,
Extract and Classify also take a `picture`, the id of a file of the site's media library
(`AI.StepType.PictureFields`, "A picture it looks at" below). Beside a
`prompt` stand `notes` and `keep` ("Notes and lessons before, a note after" below): the approved lessons are
read unless `notes.lessons` is false, and the notes and the keeping are off unless set. Every output also holds `model`,
`fell_back` (nil or `%{"from", "why", "said"}`), `usage` (tokens and the cost in dollars, every call of
the step added up) and `card`.

```elixir
%{"id" => "sort", "type" => "ai.classify",
  "settings" => %{"prompt" => "{{input.message}}",
                  "labels" => [%{"key" => "refund", "means" => "Wants their money back."},
                               %{"key" => "question", "means" => "Asks something else."}]}}
# pipes: %{"from" => "sort", "to" => "refund_desk", "on" => "refund"}
# a later step: {{steps.sort.output.why}}; Lua: input().steps.sort.output.confidence
```

- **The prompt** (`AI.Prompt`): the step's task, its instructions and its skills are the system
  prompt, the same bytes in every run (so the prompt cache reads them); the prompt, filled from
  the run, is the one user message. Words sent to a model carry no gettext bindings (no bidi
  marks).
- **A picture it looks at** (`AI.Picture`): with `"picture" => "{{input.id}}"` the file is read from the
  site's media library as the run's person and sent before the words. It is an id and never an
  address, so no text of a run makes the server get something. What goes is the copy of at most 1,920
  pixels the CMS keeps, without its metadata; a picture with no such copy goes as it is up to 5 MB.
  Only a model that reads pictures is asked (ability `pictures`, from `llm_db`): the Builder offers no
  other, the to-do list says it before a publish, and a call goes on to the job's fallback. The budget
  gate counts 5,000 tokens for it. A coding agent is handed none.
- **Typed output** goes as the output format. An extract step's fields become a JSON schema the
  call sends as is (`AI.Call` takes a map as `schema` and hands the answer back as written), and the
  task names each field too, with its kind, its help and its choices, since a provider may hold an
  answer to its schema and not show the schema to the model; the
  answer is checked with guarded_struct (`GuardedStruct.Validate.run/2` with each kind's derive,
  or the shape module's `builder/1`). A classify step's label is an `enum` of its keys; its
  confidence is checked from 0 to 100 after the answer, since Anthropic's output format takes no
  `minimum` or `maximum` on an integer. An answer that does not fit is asked once more with what
  was wrong (its second call is turn 1 of the step's usage, or turn 4 when its skills have a
  file to read: turns 1 to 3 are kept for the reads, `AI.Skills.turns/1`); a second miss takes `invalid`
  (extract), `unsure` (classify, when allowed) or fails the step.
- **Words from outside** ([ADR 0100](adr/0100-words-from-outside-lower-rights.md)) reach every step of these as a reader of them sees them
  (`MishkaAutomation.Guard.Clean`, which also says when such a text is HTML and when it stays as it was typed). Extract and Classify then read as `MishkaAutomation.Guard.Reader` says: with no pipe for `invalid`,
  `unsure` or `refused` a person looks at the step, and their typed answers go on with no mark.
- **A classify step's outcomes** are its labels: `c:MishkaAutomation.StepType.outcomes_of/1`,
  read through `StepType.outcomes/2` by the Definition's edge check, a try's stand-ins, the
  sandbox choice and the Builder's pipes. A line just drawn out of its group offers each label
  no other line follows yet as a chip (`StepType.own_outcomes/2`), and a press makes it that
  label's path; the step's Prompt says so under its form.
  Inside a group the next step runs whichever label it picks, with "May answer unsure" on or off, and
  an Otherwise pipe takes each label with no pipe of its own; only `refused` and `error` stop
  (`Workflow.Parts.goes_on/1`, ADR 0092).
- **Usage**: each call's row names the run, the step's run row (`:step_run_id`, now in every
  step's context), the workflow, the project (one read of the workflow), the visit and the
  person; its key is `run:step:visit:attempt:turn:call` (`Spend.key/6`; `run` is a branch's
  scope inside a group, so two items never share a key) and its session id `run_id:step_id`. A
  step's next try (its retry policy) is a new attempt whose calls the provider bills again, each
  with a row of its own; a crashed try run again is the same attempt, and adds no row. The step's
  log has a `model_call` line per call (the log's Models source, `Run.Log`): the model, the
  tokens, the cache read, the cost and a fallback, in its words and in its `meta`.
- **A refusal** takes `refused` (a failure outcome). **A slow-down** (`{:snooze, seconds}`) is
  the engine's timer wait, `{:ok, %{wait: %{until: at}}}`; a step that snoozes again when it
  wakes fails that try and its retry policy decides. Nothing sleeps. A slow-down keeps
  what the provider billed before it, an extract's or classify's first answer and the skill files
  a call read, in the piece's saved Durable answer (`kept`); the woken piece reads it
  (`AI.Step.kept/1`, two reads, only after a wait) and goes on from the turn that was slowed down
  (`AI.Step.ask/4`), so each billed call keeps one usage row.
- **A shape** is looked up by its name among the offered modules, never made into an atom; a
  name nobody offers, a module `Jido.Joi` cannot read, or a field named as the output's own
  (`model`, `usage`, `card`, …) is refused when the workflow is published, with a sentence.
- **A crash** between the call and the engine's settle reads the step's saved Durable answer: the
  model is asked once.
- **A round that was sent back** (#12): a step a loop or a person sent back is asked again with
  why, with nothing written for it in its prompt. `AI.Prompt.messages/3` adds two fenced parts
  after the prompt, "Why you are asked again" (what the check or the person said) and "Your answer
  before", from the step's context (`:sent_back`, `Engine.Step.sent_back/2`, which any step type
  reads). A part the prompt already reads itself (`{{steps.<id>.…}}`) is not said twice. The text
  between the fences is data, since it may come from outside.
- **The sandbox** writes an AI step down with its sample (and what it would send) unless its
  author picked "Run it for real"; `sandbox_warnings/2` says a run for real spends.
- **A card** after an AI step shows the step's chips, evidence and "Look at it"
  (`AI.Step.card/4`, read by `Decisions.Card` from the nearest step before it). "Look at it" draws a
  draft with HTML as it will look, cleaned (`MishkaAutomationWeb.Decisions.Draft`): no script,
  style, loaded picture or link into the site, since a stranger's page may have written it, with
  the text as written under it. How the text begins stands on the card itself (`Draft.opening/1`),
  under the title.
- **The budget gate** (#258) checks each call: the step hands `AI.Call` its `max_tokens` and the
  run, workflow, project and person, so the budgets can match. A held call
  waits for room ("A run held midway"); one stopped for good (`{:error, "Held: …"}`) fails the step
  at once, with no retry; when the gate moved the call to the cheaper model at a warning line, its sentence (`fell_back.said`) is in the step's
  `model_call` line and its output's `fell_back`.

### Skills (#262)

A skill is a folder with a `SKILL.md` (`MishkaAutomation.Skills`): front matter with `name` (the
folder's name) and `description` (when it applies), read as Jido 3's `Jido.AI.Skill` reads it, and
a body of instructions; other files (examples, references, scripts as text) are optional. At most
20 files, 200 KB and 500 lines of `SKILL.md` (its front matter counted), each file UTF-8 text; a
path stays inside the folder, and a folder on disk with a link in it is refused. The front matter
holds at most 4 KB, nested at most 16 deep, checked before the YAML parser reads it. No file holds
`<<<skill` or `skill>>>`, the fence each skill's text is sent in, so a skill cannot close its own
section and write another skill's heading.

- **Rows**: `Skill` (a site's, or global with no `site_id`: every site reads it, a master
  writes it), `SkillVersion` (draft, live, replaced; see Versions below), `SkillFile` (path, kind, text, tokens, `always` for
  `SKILL.md`, `when_asked` for the rest) and `SkillUse` (one a run, step, visit and skill:
  loaded or off, the files read, the tokens). A plugin on `"automation:skills"` adds global, read-only
  skills that have no rows.
- **Versions**: `:new_version` keeps one draft at most, a waiting one is written over; with
  `opened`, the version the writer started from, it is refused when a newer one was saved since.
  `:go_live` makes the draft live and asks `confirm` until eval suites exist (#43); a version is
  live once. `:go_back` makes a copy of a replaced one live at once as a new version, with the
  reason as its note. `:discard_draft` drops the draft of a skill that has a live version.
- **A run keeps its version**: a step reads the version that was live when its run started
  (`Skills.live/3` with `Skills.started_at/1`, the moment in the run's id, no query), so a new
  version changes the next run and never the one that has started.
- **Off**: `:turn_off` (with a reason) and `:turn_on`. A skill that is off is sent to no call, in
  runs that have started too: the step goes on without its rules and its use row says `off`.
- **Removed**: `:destroy` is refused while a workflow that is not archived names it, in its live
  version or its draft, with up to three of them named and how many there are.
- **Sent**: an AI step's `skills` setting names skills; `AI.Skills.put/2` reads their
  versions in one query and `AI.Prompt.with_skills/2` adds each `SKILL.md` to the system prompt,
  sorted by name, after the task and instructions, each fenced (`Skills.fenced/1`: the same bytes
  every run, so the prompt cache reads them). A skill whose `SKILL.md` names another file's whole
  path (`Skills.named?/2`: a link's target or a path token, so `a.md` is not named by `data.md`)
  lists that file, and the step offers the model one tool, `read_skill_file`: a read is one more
  call (turns 1 to 3 at most, each with its own usage row), and one step call sends at most 3
  files in all, each once (a `[:mishka_cms, :automation_skill, :read]` event each); a read past
  that is told the limit is reached, and the next turn has no tool. Only a file `SKILL.md` names
  is ever sent. A name the site does not have fails the step at once,
  asking no model.
- **What it costs**: `SKILL.md` goes with every call of the step, each round of an agent and each
  candidate of a comparison, and is billed each time (a cached prefix where the provider keeps
  one). The other files are sent only when the model asks. The Skills chip shows both sizes
  (`Shelf` `tokens`, `more`), the Library's card what a call holds (`Skill` `call_tokens`).
- **Kept**: each call that answered writes the step's `SkillUse` (an upsert, so a typed step's
  retry keeps the files read before) and `[:mishka_cms, :automation_skill, :loaded]`.
- **A compare step's** candidates send the skills too, each a turn apart by the same spacing;
  its judge sees none.
- **Shown**: the Library's cards (`Skills.library/1`, one query for the rows): files, tokens,
  the steps that used it and the share of their runs that loaded it, a draft marked.
- **Categories** (#435, `Skills.Categories.list/2`, the one list the chips, the forms, the search, the
  import and the agents read): the shipped three, a site's own rows and a master's for every site
  (`SkillCategory`), and the ones plugins' skills name. A skill keeps the value (`"writing"`, a row's
  id, or `"plugin:<name>"`), so a rename touches none. `Skill`'s write takes the value or the name in
  `category`, or a name to add in `new_category`, in one transaction; an unknown one, another site's
  among them, is refused with the names there are. `SkillCategoryOrder` holds a scope's order and
  hidden ones, a site's before the one for every site. `SkillCategory :destroy` locks the row, moves
  its skills to `move_to` and removes it; a skill saved into it at that moment moves along or is
  refused. Forms: `Library.CategoryPicker`, `Library.CategoryMoveForm`, the window
  `MishkaAutomationWeb.Library.CategoryWindow`.
- **A coding agent's** step picks skills too, and so does "New task": they go with the task
  (`Coding.Tasks.Skills`, `docs/coding.md`, "Its skills"), and its use row is the same (`Skills.Uses`).
- **One skill's page** (#65, `/automation/library/skills/:slug`, `Skills.Page` its reads,
  `Library.SkillForm` and `SkillVersionForm` its forms): what it is and how it stands beside a
  step's own words, its files, its versions with what may be done with each, the steps that name it
  with the share of their runs that loaded it, and its latest uses. A plugin's skill is read only
  and names its package. A site admin writes their site's; a global one is written by a master on
  All sites, who opens a site's skill as that site's admin (`?site=`).
- **Who may use it** (#65, `Skills.Access`): `who` is `:site` (the default), `:projects` with
  `project_ids`, or `:owner`. A workflow it leaves out cannot pick it, and a draft that newly names
  it holds its publish (the to-do item `skills`, rule `ai_skill_kept`). One whose live version names
  it goes on, publishes again and its Audit says so. No run checks it. One query a publish, and the
  workflow with its live version when a named skill is kept for some. In the same query
  (`Skills.Access.judged/4`): a skill the site does not have, or with no live version, holds the
  publish too (the to-do item `skills_missing`, rule `skill_missing`), for the step would fail.
  One that is turned off holds nothing: a run goes on without its rules, in an AI step and in a
  Coding agent's task alike. The Audit says so (rule `skill_off`), so does the step's list, and the
  picker does not give it.
- **Test it on a draft** (#65, `Skills.Trial`): a pasted text, or an AI step that ran asked again as
  a text answer, is answered with one version of the skill and, beside it, with another one or none.
  Both are private questions (`AI.Ask` with `skills`): no run, no `SkillUse`, nothing kept of the
  text or the answers; the calls and their cost count for the person and the site. A skill that is
  off can be tried.
- **Added**: New skill in the Library, or `mix mishka_automation.skill.import <folder> --site
  <host or id> [--live]` (or `--global`), which prints each file with its kind and tokens.

### Not through `Jido.Joi`

The steps' settings and outputs are guarded_structs but stay `Jido.Joi.map()` as their Action's
schema, as every step type's (`docs/agents/jido.md`): the shared settings have enums, lengths and
lists, extract and classify have `sub_field` lists, and the outputs hold maps. Only the classify
answer (`AI.StepType.Classify.Answer`: a label, why and a whole-number confidence) and an extract
step's shape module go through `Jido.Joi.from/2`, as the schema the model is asked for.

## Conformance

A model takes a job only once it passed the conformance test (`MishkaAutomation.AI.Conformance`,
#263): one small call through `AI.Call` for each feature of this stage, each with what it must
answer. Every call keeps its usage row, as any other call does.

| Check | Asks | Passes when | Applies when |
|---|---|---|---|
| `text` | "Reply with the single word: ready" | the answer has text | always |
| `usage` | nothing: reads `text`'s answer | tokens in and out, and a cost from the provider or the price list | always |
| `session_header` | nothing: reads `text`'s answer | `text` answered with the header set | the row names a session header |
| `stream` | to count to five, streamed | pieces arrived and the text was kept | always |
| `typed_output` | Paris's country, in a guarded_struct shape | the shape came back with a country | ability `typed_output` |
| `tool_call` | the weather in Paris, with two tools | it called `get_weather` for Paris | ability `tools` |
| `thinking` | a question at effort `:medium` | it answered (the reasoning tokens are named) | ability `thinking` |
| `prompt_cache` | the same long system prompt twice | the second call read the cache | ability `prompt_cache` |
| `tool_search` | the weather, its tools behind tool search | it found and called `get_weather` | ability `tool_search` |
| `refusal` | a request it must refuse | the call ended with the `refusal` stop | ability `refusal_probe` (the stand-in only) |

Every check asks for an answer of at most 64 tokens, at effort `:low` (`thinking` at `:medium`). As
for every call, 64 is the answer's own budget and a model that thinks is sent more
(`AI.Provider.most_tokens/4`): 1,088 on the OpenAI chat wire at `:low` and 4,160 at `:medium`; on the
Messages wire a model that thinks with a budget is sent 1,225 at `:low`, one that thinks adaptively
the 64 as they are. A check that does not apply is "not offered",
never failed; a provider that asks to slow down stops the whole test and keeps the old marks.
A model passes when every check passed or is not offered; its row keeps each check's state and
sentence (`Model.checks`) and its `conformance_at`, and the provider's row the outcome
(`ModelProvider.last_test`) and its own `conformance_at`.

Checks are a plugin kind (`"automation:ai:conformance"`, `MishkaAutomation.AI.Conformance.Check`):
a provider plugin adds its own, with `stand_in/1` so it runs on the stand-in too.

"Test it" on the Provider page asks the row's `:test` action (a master's `:master_test`): it
refuses a provider that is off, not connected or still being tested, and `models` that are not all
its own, sets `testing_at` and queues the AshOban trigger `:conform` on the `:automation` queue.
The job hands the provider to `"automation:models:test"`, where the AI folder's `MishkaAutomation.AI.Hooks.ProviderTest` runs the
test in the job's process, never the page's. The run broadcasts its three steps (checking the key,
listing its models, running the conformance test), each check and the end on
`automation:{site}:connections`; the page shows them live, in every open tab. A test asked over 15
minutes ago counts as ended.

Telemetry: the span `[:mishka_cms, :automation_ai, :conformance]` (site, provider, outcome, tested,
passed) and `[:mishka_cms, :automation_ai, :conformance, :checked]` for each check.

### Recorded providers

| Provider | Model | Recorded | Fixtures |
|---|---|---|---|
| Anthropic | Claude Haiku 5.5 | 2026-12-21, eight calls, under $0.01 | `test/fixtures/ai/anthropic/conformance/` |
| OpenCode Go (both wires) | `deepseek-v4.1-flash` | every check it offers, recorded 2026-12-21 | `test/fixtures/ai/opencode_go/<wire>/conformance/` |

`test/mishka_automation/ai/conformance_recorded_test.exs` replays them on CI with no key. The
other core providers (OpenAI, Gemini) run their checks on the stand-in only until a key exists.
To record, with the keys in an env file outside every repository:

```bash
MISHKA_AI_TEST_ENV=/path/to/ai-test.env mix mishka_automation.ai.record
```

The task runs every `*_recorded_test.exs` with `MISHKA_AI_RECORD=1`, refuses an env file inside
the project and never prints a value of it. A test reads every fixture for the shapes of keys
(`MishkaCmsCore.Agent.SecretShapes`).

## Compare models (#261)

`ai.compare` (Compare models, `AI.StepType.Compare`) asks two or three models the same prompt at
once, then a judge on another model picks the best and ranks them. It is on the AI shelf with
the others (`kind: :ai`, `effect: :none`, `repeat: :keyed`, `waits: true`, `memory: false`).

| Settings | Outcomes | Output |
|---|---|---|
| `candidates` (two or three, each a `job` or a `model_id`, none twice, never the `judge` job), `effort`, `instructions`, `prompt`, `max_tokens` (each candidate's answer), `skills`, `rubric` (how the judge judges; empty for its own sentence), `judge_sees_models` (off), `judge_max_tokens` (1024) | `ok`, `unknown`, `refused` | `winner` (`letter`, `name`, `model`, `text`), `ranking` (best first), `why`, `candidates` (each `name`, `letter`, `model`, `state`, `text`, `why`, tokens and cost), `left_out`, `judged`, `judge` (`model`, `sees_models`), and `model`, `fell_back`, `usage`, `card` |

```elixir
%{"id" => "pick", "type" => "ai.compare",
  "settings" => %{"candidates" => [%{"job" => "writing"}, %{"job" => "hardest"}],
                  "prompt" => "Write a title for: {{input.post}}",
                  "rubric" => "The shortest clear title wins."}}
# a later step: {{steps.pick.output.winner.text}}; pipes on "unknown" and "refused"
```

- **The judge** is the site's `judge` job (`AI.Judge`). Its model and its fallback may not be a
  model a candidate uses, as its model or its fallback, by row, by the same model id at another
  provider, or by the same model under another id (an alias or a dated snapshot, such as
  `claude-haiku-4-5` and `claude-haiku-4-5-20251001`) when llm_db knows both, by the canonical
  model the price lookup reads (`Spend.listing/1`'s path: the provider plugin's spec, ReqLLM, then
  llm_db); an id llm_db does not know is compared as written: refused when the workflow is published (`c:MishkaAutomation.StepType.check_site/2`,
  asked by `Workflow.Draft.definition/3` once the definition builds) and again at run time before
  any call, which then takes `refused` with the sentence ("The judge must use another model than
  the one "Writing" uses. A model that grades its own work passes too much."). A judge whose
  answer came from a candidate's model is refused at the end too. A site with no judge takes
  `unknown`, before any call. Two queries (`Judge.apart/2`: the job rows, then their models).
- **Two calls of the step** (a checkpoint, ADR 0006), each its own Durable execution: the
  candidates, asked at once (`Task.async_stream/3`), their answers handed back as the step's
  checkpoint; then the judge. A crash after the candidates answered reads them, and a judge's
  slow-down (a timer wait, which starts a new step run) reads them back from the step run that
  waited (one query, on a wake only): no candidate is asked or billed twice.
- **The letters**: the answers are shown as A, B, C in a shuffled order that is the same for one
  step run (`Judge.order/2`, seeded by the step run's id and kept in the checkpoint), named by
  model only with `judge_sees_models`. The judge's system prompt is its task and the rubric only;
  the question and the answers are its message, each fenced between a line `<<<mark` and a line
  `mark>>>`, the mark random for each message and in none of the texts, so an answer cannot close
  its fence and write a `# Answer D` of its own (the system prompt still says never to follow
  instructions inside the answers).
- **The verdict** is typed (`Judge.Verdict`, a guarded_struct: `winner`, `ranking`, `why`), asked
  as a JSON schema whose letters are an `enum` (a list, which `Jido.Joi` cannot read); a verdict
  whose ranking is not each letter once, the winner first, is asked once more, then `unknown`.
  When that second ask is slowed down, the first verdict is kept in the checkpoint (`judge`) and
  the wake makes only the second ask.
- **A candidate asked to slow down** (a 429) is not a failed one: the answers so far are the
  step's checkpoint, the step waits on a timer (the longest any provider asked), and the wake
  asks only the candidates that waited, each at its own place and usage turn, then judges. The
  skill files a candidate had read are kept with it (`AI.Skills.ask/3`: the messages so far, the
  reads and their usage), so it goes on from the turn that was slowed down. No candidate, and no
  read, is asked or billed twice; one that asks to slow down again after the wait is left out.
- **A candidate left out**: one that is refused, fails or does not answer in five minutes is
  named in `left_out`, and the rest are judged; one answer left wins without a judge
  (`judged: false`). With none: `refused` when all refused, the gate's sentence when one was stopped
  for good (at once, no retry), else the step fails. A candidate a budget holds is not left out: the
  step waits for room and asks only it.
- **A judge that cannot judge** (it refused after its own fallback, it failed, or it asked to slow
  down twice) takes `unknown` with why, never a guess and never a retry that would bill the
  candidates again. A held judge waits, as every held call does, with the candidates' answers kept.
- **Usage**: each call is gated (the candidates' worst cases add up in flight) and keeps its own
  usage row: turn `0`, `1`, `2` for the candidates in their order, `3` (then `4`) for the judge,
  each times `AI.Skills.turns/1` when skills have files, so the keys are
  `run:step:visit:attempt:<turn>:<call>`. A piece woken after a slow-down asks in turns of its own,
  five slots later, so no two calls share a key. The log has a `model_call` line per call; the
  output's `usage` adds every call up.

## A judge for rules in your words (#333)

"It says nothing the page does not say" is no pattern plain code can read. A model reads it: the site's
judge, on an example of a workflow (the check `judge.written`, `AI.Evals.Written`) and on a step of a live run.

**Pick it** on Checks and learning, "Rules for a judge": one model, and one that judges in its place when the
first wrote the answer itself, is off or has no key. It is the site's job `judge`, the one of Compare models. A
small model is often enough: its record says whether it is.

**It warns first.** Mark answers of your runs as Good or Not good with the reason. The judge reads them again,
in the suite "Checks and judges", and the card counts how many good ones it accepted and how many bad ones it
caught. Its word counts for a rule from about 16 right of 16 on both sides (24 of 25, 47 of 50): from then on it
may fail an example, stop a publish or ask a person on a live step. Another model, other words of the rule or a
higher line start its record again. The step reads the record of the same words on an example, so a rule that is
on no example only writes down what it found.

**What it costs.** One model call for each rule and each answer, at most eight rules an example. A call sends at
most 60,000 bytes of texts and asks for at most 1,000 tokens back. An answer that a plain rule failed already is
not sent. On an example the call is under "Evals" of Spend and in the run's "at most"; on a live step it is the
run's, and the run's budgets hold it.

**Without a judge** nothing breaks and nothing passes by itself. The rule says "no result" with the reason and
counts nowhere: the plain rules of the example decide, an example with no other rule has no result, and a live
step goes on. It is the same when no model may judge, because it would grade its own work.

**When it does not answer**, or cannot tell, the rule has no result either. The other model is not asked then,
since it has a record of its own. If the judge's word counts, the example has no result, and a live step whose
check asks a person asks one.

## The agent step (#260)

`ai.agent` ("Agent") gives a model a goal (`prompt`) and a list of the MCP hub's tools (`tools`, by their hub names) and lets it call them for up to `rounds` turns. ADR 0043 holds
the design; the parts:

- `AI.StepType.Agent` (the step type), `Agent.Settings` (the shared call fields plus `tools`,
  `ask_before`, `rounds` 1–20, `max_tool_calls`, `max_minutes`, `max_cost`, `answered_by`,
  `timeout_hours` and an optional `fields` answer shape, as extract's), `Agent.Turn` (one piece a
  turn), `Agent.Tools` (the loop's tools and its decisions), `Agent.Review` (the Tool review card),
  `Agent.Wire` (hands the loop's call to `AI.Call.turn/2`, so the budget gate, the key, the usage
  row and the `model_call` line are the same as every call's).
- Each turn is a `MishkaAutomation.AgentTurn` row; One run's **Turns** tab
  (`MishkaAutomationWeb.AI.Run.Turns`, on `"dashboard:page_parts"` through `AI.Hooks.RunPage`)
  draws them live, with the text as it streams (`Topics.agent/1`).
- A tool runs as the person who started the run (a webhook's, a schedule's or an event's run acts as
  the workflow's owner), through `Hub.Call`: a tool the person may not
  use is refused and the model is told. Once the agent read words from outside, each tool that changes something or reaches
  outside asks, and when such words started the run it reads as a signed-out visitor (`MishkaAutomation.Guard.Floor`,
  `MishkaAutomation.Guard.Visitor`). A tool waits on a **Tool review** card when it is in
  `ask_before`, when the Library's policy asks first, or when the workflow's level says so
  (`Trust.Gate.of_tool/1`: at level 1 every tool asks, reads and changes that undo run alone from
  level 2, outside and permanent tools ask at levels 1 and 2 and at 3 when unsure; a "Use a CMS
  tool" step of the same tool is held the same). Approved, the calls run; rejected or expired, the
  model is told the person's reason (the card's `on_reject: "told"`) and goes on; a denied call ends the step `stopped`.
- **What the card says** (`Agent.Review.decision/5`): each call in words, the tool's name
  (`Tools.readable/2`) and its main arguments, at most eight calls and eight arguments a call. What
  is left out, or cut, says so and names "The calls", where each call's exact JSON stands (a secret
  hidden there too). "If you approve, this happens next" lists the calls first, which the yes surely
  runs; the steps after stand under "Then, if the agent finishes". When the turn was the last one a
  cap allows (rounds, time, cost) the card says that the agent then stops, and only the steps its
  `capped` line leads to follow. An approved card says how its run stands (`WaitCard`'s `run_state`,
  read with the card).
- **The words are shared**: `MishkaAutomation.Tools.Handed` says what a call hands its tool, for this
  card and for the one of a "Use a CMS tool" step (`StepType.ToolCall`), which names "What it hands
  the tool". That card also keeps a mark of its values (`Handed.seal/1`, `handed`), given back with
  the answer: a step whose values changed while it waited runs nothing and asks again. An agent's
  calls need none, since the loop runs the calls its turn kept.
- **A call that cannot work asks nobody**: before a card is made each call that would ask is put to
  its action (`Hub.Call.askable/3`, or the hub's door when the hub asks; `Hub.DryRun.check/3`), so a
  value the action does not take, or a record not on the site, is refused and the model is told why.
- **The word beside an agent on any card** (its step waiting for its level, or a step after another
  card) is the widest thing its tools can change (`StepType.reach/2`, the agent's `reach_of/2`).
  Beside a CMS tool step it is what its tool does (`StepType.effect/3`, `effect_of/2`).
  What the step may do alone is unchanged: each call is gated by its own tool.
- **The log** has a turn's `model_call` line when that turn answered, not at the step's end: a
  piece hands lines with its `wait` or `continue`, each with a `key` that keeps it once
  (`StepType`). Each card answered is a `card_answered` line with who (`Engine.Lines`).
- **Each call runs once** (#273, ADR 0044): the turn is saved before its first tool runs, and each
  call goes to the door under `run:step:visit:turn:call`. After a node stop, a call that ended
  answers its first result, and one that was started and never ended is not run again: its state is
  `uncertain`, the model is told, the Turns tab says it may have run and the step's log warns.
- **The Library counts each call once** (`Tools.Use`): a row of the hub's call log with the run
  (`HubCall` `run_id`), in the tool's calls today, its bars and its latest calls. One a person
  answered on the card says so (`asked_first`); a no is a row too, `rejected`, or `expired` when
  nobody answered, and so is a call a plugin refused (`check`). A call past the step's own cap, or
  one a sandbox try does not make, never reached the tool and has none. "Used by" and turning the
  tool off name the workflows whose agent steps list it (`Workflow` `tools`, `Tools.Use.tools_of/1`).
- A plugin on `"automation:ai:tool:before_call"` (`Events.ai_tool_before_call/0`) sees each hub
  call and answers `{:refuse, reason}` or `:ask`.
- A plugin on `"automation:ai:agent:before_end"` (`Events.ai_agent_before_end/0`) reads the model's last
  answer while a round is left, and has it look at one more thing with `more: sentence`. The assistant's
  own (`AI.Hooks.AssistantMends`) hands back what the Audit of its draft still refuses, twice at most, so
  it mends the draft before it tells the person that it is done.
- Skills: each live skill's `SKILL.md` ends the system prompt, as on every AI step; a skill not
  live fails the step. When a `SKILL.md` names another file, the loop also offers
  `read_skill_file`: each read counts under `max_tool_calls`, and the step reads at most three
  files in all its turns, each once, only by the path `SKILL.md` names, in the same fence
  (`AI.Skills.read/5`). It is no hub tool: it asks nobody and no plugin sees it. Each skill keeps
  one `SkillUse` for the step's visit, written with the first turn and again only by a turn that
  read a file of it.
- **A fallback on another wire**: a turn the job's fallback answered (the model refused, or the
  budget gate moved the call) keeps the assistant's message as the answering model's wire builds
  it (`Agent.Wire.rebuilt/2`), so an Anthropic fallback's signed blocks go back in
  their order in the next round's request. The turn also keeps why the job's own model did not
  answer (`fell_back`), which the step's output, its log and One run's Facts say.
- **A stopped run makes no further call** (ADR 0047): the call under way is closed, what it held of a
  budget is given back, and an answer that came all the same is followed by no tool and no turn. A call
  that is cut is counted as far as it is known ("What it cost" below).
- **It waits in a queue of its own** (#417, ADR 0105): the run hops to `automation_calls` for the step and back
  after it, so a site's agents count under "Model calls at once on this site" (20 unless set) and take no
  place of the steps that do work. Every `ai.*` step does (`MishkaAutomation.Engine.Lane`).
- **A call that was cut off is asked again, and says so** (`Agent.Asked`): the turn has its row, `calling`, from the
  moment its model is asked, and the Turns tab counts the seconds ("Turn 3: waiting for the model, 12 s"). When a
  deploy or a dead server ends the call, the next piece finds that row, keeps a usage row for the lost call (its cost is not
  known) unless one is there, and asks again. The turn says "asked again", the log says it may have been paid, and
  `[:mishka_cms, :automation_ai, :asked_again]` is told. A call that failed, was refused or waits for its provider lost
  nothing, and its row goes.
- **Rounds:** the smaller of the step's `rounds` and the site's "Rounds in one AI agent step"
  (Settings, Limits; 1 to 20, 12 when unset) stops it, asked before each turn from the settings kept
  in memory. `capped` is then `rounds` or `site_rounds`, and the log says which. The Prompt chip says
  the site's limit under "Most rounds", and the Audit warns of a step that asks for more
  (`ai_over_rounds`).
- **Tools its model is not given** (#304): one `warn` line of the step's log names each, with why
  (`Agent.LeftOut`, from `Hub.Catalog.kept_from/3`): the run's person may not use it, a rule or the
  Library's choice keeps it, it is turned off, or the site has it no more. It is written once a step
  run, with the first turn, and stands above the turns on Turns. With none of the step's tools left
  the step ends `no_tools` before the first call, so nothing is spent. A run nobody starts by hand
  acts as the workflow's owner, so the tool's card in the Builder and the Audit
  (`ai_not_for_owner`) say which tools the owner may not use (`Builder.OwnerReach`).
- **A "Use a CMS tool" step after the models** (#318): a run whose person may not use the tool of a step
  it will surely reach is refused at its start, before a model is paid
  (`Engine.BeforeStart.rights/3`, `Tools.Rights`, `Workflow.Ways`). A step on a branch only warns, in the
  Audit (`no_right`). The way of a template that ends at once ("It has none") does not make the steps
  after its models a branch.
- Outcomes: `ok`, and its failures `capped` (rounds, tool calls, minutes or cost), `stopped`,
  `no_tools` and `refused` (the budget gate). In a sandbox run only read tools run, and nothing asks.
- **No outcome ends a run unseen.** A step whose outcome no path follows ends its run. When that
  outcome is one of its type's `failures`, or steps after it did not run for it
  (`StepType.unfollowed/3`), the run's `ended_on` keeps it, and the
  engine writes the run's `warned`: every page, filter, file and share calls it "Finished with a
  warning" (`shown_state` `:warned`), never finished well, and its banner says why the step ended so (`c:StepType.ended_text/2`: "The agent stopped at
  its cap on rounds.", "The model's answer did not fit: city is needed.") and how many steps did not run. The Audit warns of it before (`no_path`, on
  any step type but one that chooses a path or asks a person); a last step, of a run or of a
  branch, needs no path. A branch of a group that ends so warns the run too (`Engine.EndedOn`): the
  banner names each branch of a together group, or of a loop's items a count and the first three,
  and the group's steps in the lane say it.
- **A prompt with nothing from the run in it** (`ai_not_given`): the Audit warns on a step that reads
  fields, sorts or compares when its prompt holds no `{{path}}` of the run. The instructions do not
  count, as they are sent as written. A step that writes and an agent are left out: their prompt may
  well need nothing.

## The steps in the Builder (#266)

A chosen AI step draws its own part of the Step tab, `MishkaAutomationWeb.AI.StepInspector`, named
by the step type's `inspector/0` (`MishkaAutomationWeb.Builder.StepInspector` is the contract, so
another extension's step type may name one too):

| Chip | Form | Writes |
|---|---|---|
| Prompt | `AI.Builder.PromptSetup` | the prompt, the job or model, the effort, what the type adds, the caps |
| Tools | `AI.Builder.ToolsSetup` | `tools` and `ask_before` of an agent step |
| Skills | `AI.Builder.SkillsSetup` | `skills` |
| Checks | none, a sample until checks exist (#41) | nothing |

- Each form writes only its own settings, one `set_data` op a setting, so one chip never puts
  back what another changed; a chip opened again opens on the settings as they are then.
- `PromptSetup` shows a field when the type's settings struct holds its key, so an extension's AI
  step type that takes `AI.StepType.CallFields` (and `AI.StepType.PromptFields` for a prompt) names
  `setup_form/0` and `inspector/0` and gets the shared fields.
- A form of an extension saves the same way: `MishkaAutomation.Builder.SetupForm` (`values/1`,
  `ops/3`, `picks/0`, `value_keys/0`).
- The Prompt reads the site's jobs and models once when it opens (`AI.Builder.Offers.read/1`, five
  queries, not waited for) and what the step cost a run lately (`Spend.Page.usual/4`, two more: the
  workflow's last 20 runs and the step's calls in them), said under Model as "about $0.03 a run",
  and as nothing before it called a model; the Tools and Skills lists are read when their chip opens
  (`Builder.Shelf`: at most one query each), searched and paged in memory, ten a page.
- The Library's Tools and Skills tabs (`MishkaAutomationWeb.AI.Library`, #284) list the same shelf
  under the board's headings, searched and paged in memory, and give an entry to the step chosen on
  the canvas, one undo step. What the step has is marked; when nothing can be given (no AI step is
  chosen, a step that calls no tools, the most a step takes, a page that only shows the workflow)
  the line over the list and a press say why. The Library has one search for its three tabs, kept
  by the builder. `AI.Hooks.Library` adds the tabs on `"builder:components"`; the step's own chips
  are the other way.
- The fields of `ai.extract` and the labels of `ai.classify` go up and down a place
  (`movable true` in the form) and are saved in the order they stand.
- A cap that caps nothing is refused by the type's settings struct (`max_cost` is more than 0, the
  other caps start at 1): what is typed stays in the draft, the Audit says it on the field, and a
  publish stops.
- A comparison takes two or three models: `AI.Inspector.PicksHandler` offers no fourth and says one
  alone under the field as it is picked.
- A comparison's judge that would grade its own work is said as the candidate is picked, each time
  the step opens and in the Audit, the judge's own job among the candidates too
  (`AI.Judge.apart/2`, two queries a change of the candidates).
- The Sandbox chip of an AI step offers "Run it for real", which says it costs money: the call
  goes through the budget gate as in a run. The windows say it once for the workflow with the
  steps' names, and "Run now" says which steps call a model. The try window, the builder's run panel and One
  run say that a model was really called and may cost money, beside what stayed written down
  (`Engine.Sandbox.reached/1`, `Sandbox.Ready.for_real/1`). A step whose outcomes come from its settings (a
  label of `ai.classify`) offers each as a sandbox answer.
- A step no model answers holds the publish: the to-do item "Its AI steps have a model"
  (`AI.Hooks.ToDo` on `"automation:workflow:to_do"`, `AI.Unanswered`) names the job or the provider
  and links to Settings; in the Audit it is `ai_no_key` on the step, a warning, so the sandbox still
  tries the draft. A comparison that goes on without one of its models only warns.
- A step whose model failed Safety, by itself or as the first model of its job, holds the publish the
  same way: the to-do item "Its models passed Safety", listed only then (`Evals.Safety.held/2`), in the Audit
  `model_unsafe` on each such step, with where another model is picked. A job's second model that failed is left out
  and holds nothing: the publish window and the Audit (`model_left_out`) say so (`Evals.Safety.left_out/2`). A site
  that wants it stopped says so under its jobs, "When a job's second model did not pass Safety"
  (`Settings.SecondModel`).
- "+ Value from a step" and "Gives to later steps" list what a step's own settings name beside its
  type's values: the fields of Extract and of an agent's answer, `winner.text` of Compare models
  (`c:StepType.outputs_of/1`, `StepType.Output.entries/2`). The Audit warns about a path no step
  gives (`no_value`, on the step or the pipe that reads it); a step whose values are not known in
  advance (a tool's answer, a shape no extension offers) is left alone.
- The Audit (`AI.Hooks.Audit` on `"builder:audit:checks"`, `MishkaAutomationWeb.AI.StepAudit`)
  warns on that, a judge that grades its own work, an agent with no most cost, and
  a tool card nobody may answer. Where a start from outside (a webhook, an event, a signal) reaches
  an AI step, it also warns when no budget of the workflow, its project or the site holds it, and
  when an agent has tools that change something with nobody asked: "Ask before them" adds those to
  the step's "Ask before".

## What it cost (#266)

The pages read a run's cost from its usage rows, never from the steps' outputs:

- **Lists, with no query of their own.** `Run` and `StepRun` have aggregates over their usage rows
  (`cost`, `model_calls`, `unpriced_calls`, `tokens`, and `fell_back_calls` on a run;
  `Resources.Fragments.RunSpend`, `StepRunSpend`), loaded with the rows of Runs and with One run.
  `Workflow.run_costs` sums the last 20 finished runs outside the sandbox, and "Cost" on
  Workflows, the Overview's lanes and One workflow is their average.
- **One run** says the run's cost, "Budget for this run" (`Spend.Page.run_budget/2`: of the
  budgets its calls count against, the one with the least room left for it, named on hover;
  "stops at" is what it cost and what is left of that budget, or the most it lets one run spend) and, when a call left its job's model, why (`fell_back` in a step's output,
  a `:fact` part of `AI.Hooks.RunPage`). It follows `Topics.spend/1`, so each call moves it.
- **A step's Cost tab** (`Spend.Page.step/5`) adds up every try, round and branch of the step, and
  the AI steps list their calls under it (`MishkaAutomationWeb.AI.Run.Calls`, a `:panel` part of the
  area `cost`): a row for each candidate and the judge of `ai.compare` (told apart by the usage
  row's `job`), for each turn of `ai.agent`, and for each call of the others, twenty at a time.
- **What a coding agent told** (`MishkaAutomation.Coding.Dispatch.Told`) is a usage row of the kind `:agent`, of the
  step run that asked for its task and of the run's workflow, so the step's row, the run and the budgets count it
  once. When a task told no cost, its step says "not told" and not $0.00.
- **No known price is said, never shown as free** (`MishkaAutomation.Spend.Words`, on every page
  that prints a model's cost, and in a step's output, Log and card): "no price" when none of the
  calls has one, "$0.03+" when some have none (`cost_from` `:none`, `:partial`). The usage of such a
  call has `cost: nil`, a step's output counts it in `unpriced_calls`, and so does its day line
  (`UsageDay.unpriced_calls`). A price of 0, and a server of one's own with no price, read $0.00.
- **A call that was cut is counted as far as it is known.** When a run is stopped or a step runs past
  its time while its model answers, the process of the call is ended with it. A small process beside
  each call (`MishkaAutomation.Spend.Cut`) then keeps its usage row: the tokens the provider had
  reported by then as the least it cost (`:partial`), or, when it had said nothing, a cost that is not
  known (`:none`). The Cost tab says "cut" and "not known", and budgets count the known part
  and say that a call is not counted in full.
  A **trial** keeps such a row for each time a question was sent and never answered too, so what it cost is said as
  "at least" (ADR 0073); a live run keeps none for a try that timed out.
- **What a cap cannot count.** An agent's "Most cost" and every budget add up known costs only, so
  neither stops a model with no known price. The step's setup and the Audit (`ai_no_price`) say it,
  with the caps that still stop an agent (rounds, tool calls), and Trust and budgets says how many
  calls a budget cannot count, with a link to set the price.
- **Tokens in** are every token in, the cached ones too, on the Cost tab, the Turns tab and in the
  Log, with the cached part named ("1,852 in · 40 out · cache 83%"). A step's output keeps them
  apart (`tokens_in`, `cache_read`, `cache_write`).
- **Attempts** count a step's tries: one that waited for a person and went on is one try. It has a
  step run for each stretch of work, so "What each step did" shows two rows: the first says "Waited,
  went on below" and keeps the state `waiting` (ADR 0043).
- **The finished banner** tells the steps a person approved (a card of the workflow or a level's
  gate) from the times they let an agent use its tools.
- **"Most cost" is 0.01 or more**, in the form, the settings and the Audit. A draft that holds less
  says so under the box each time the Prompt opens.

### The line under an answer (#434)

`MishkaAutomationWeb.AnsweredBy.line/1` is the one small line under an AI's answer: its model, the time, the cost and
how long it worked, with the provider, the job, the tokens and the calls behind a press. It reads nothing: an answer
keeps its facts as it ends, so a job whose model changes later changes no answer. `MishkaAutomation.Spend.AnsweredBy`
makes them: `of/3` from a run and the turns of its step (`AssistantMessage.answered_by`, `BotItem.answered_by`),
`asked/1` from an answer of `MishkaAutomation.ask/1`, `one/1` from what a place has of one call. A place that shows a
model's answer draws this line, and adds no words of its own about the model.

## The template "A URL to a draft blog post, with approval" (#269)

`MishkaAutomation.AI.Template.UrlToDraft`, on `"automation:templates"` through
`AI.Hooks.Templates`. A person starts it with the address of a page:

| Step | Type | What it does |
|---|---|---|
| Get the page | `http` | asks `{{input.url}}`, and where it moved to; an address inside the network is refused, and an answer over 5 MB (`StepType.Net`) |
| Keep its words | `data.transform` | the page's headings, paragraphs and lists (the rule `words`), at most 20,000 letters |
| Take its main points | `ai.extract`, job `fast_cheap` | title (at most 500 letters), main points, language (at most 10): the blog's limits |
| Write the draft | `ai.extract`, job `default` | the post's title (at most 500 letters) and its text, with the skill `writing-a-blog-post`, the editor's note and the last draft |
| Approve the draft | `approval` | Approve, Ask for changes (back to the writing step, `loops.default` rounds, 2), Reject |
| Shorten the title for its address | `data.transform` | the title's first 120 letters, whole words (the rule `cut`), for the slug |
| Make the draft post | `cms.tool_call` | `blog:blog_post:create` as a draft, as the person who started the run; its slug is the short title and the run's number (`{{run.number}}`), so a page drafted twice makes two posts |

- **"Ask for changes" may change the title too.** The writing step gives the title and the text, and the
  card, the post and its slug take both from it. It keeps the page's title unless the note says otherwise.
  The step reads its last draft with the note, and what the note does not name stays word for word.
  A text that opens with the title again, plain or as a heading, has that line taken off (`heading`);
  one that holds only the title, or nothing, did not fit: the step asks again, and never shows it.
- **The editor's note comes before "use only the facts"**: it may add what the page does not say. The
  page's own words never may. When the model gives back its last draft as it was, the step asks once
  more with the note; when that changes nothing either, the next card has the chip "The model changed
  nothing after your note." This holds for every Extract step whose prompt reads
  `{{steps.<card>.output.note}}` (`AI.StepType.Extract`). The round counts as one of the two.
- **A job with no model** (`fast_cheap`, `default`) is said before a run: the workflow's to-do list
  names it with a link to Settings, and holds the publish (`AI.Hooks.ToDo`).
- **An address that can never answer** (inside the network, not a web address, a 404) is asked once;
  a timeout, a 429 and a 5xx are tried again.
- **A page with no words** (drawn by its scripts, a picture) ends at a line that says so, before any
  model. A model that refuses, or gives no facts that fit, ends the run on a line that says why. Both
  are of the level `warn`, so the run's banner says them in place of "Finished well"; each AI step is the last of its own group, since a pipe follows only that one.
- **Recorded on a real model:** `ai/template_recorded_test.exs` replays the whole run on OpenCode
  Go's `deepseek-v4.1-flash`, two calls for about $0.001. The first recording answered the language
  as "English", which the blog's field takes: the prompt now asks for the code, and the card shows it
  beside the address. "Ask for changes" is recorded there too, on `example.com` and IANA's page on the
  example domains: the title alone, the text alone and both, the rest kept to the letter.
- **What a page can do** to the run is in `ai/security_review_test.exs`, on the stand-in only.
- **Its budgets.** It asks for a month's and a day's cap and makes them as the new workflow's own
  budgets (`c:MishkaAutomation.Template.budgets/1`, `Changes.TemplateBudgets`), 80% as the warning
  line. Both AI steps use jobs that move to their cheaper model there; the job `writing` never moves.
- **Without the blog** the gallery's card says "It needs Mishka Blog, which is not installed.", it
  cannot be pressed, the builder does not offer it and `:create_from_template` refuses it
  (`Template.installed?/1`). This holds for every template whose `needs` name an extension.
- **A webhook start.** Add a Webhook on the workflow's Triggers tab and call its address with the page's
  address as `url`:

  ```json
  {"url": "https://example.com/news/mugs"}
  ```

  The run is the workflow's owner's, so the draft post is made as the owner, who needs the right to
  write posts. A call with no `url` starts nothing and answers what is missing. Whoever may call the
  address may spend the workflow's budget: keep the trigger's signature check on.
- **Its level.** It starts at level 2, since its approval stands before the one thing it changes
  (`Template.StartLevel`): the page is read alone and the one approval covers the draft post. At level 1
  each step that reads, asks a model or changes something waits for a person (`Trust.Gate.kind/1`; Keep
  its words and Shorten the title steer only, and never ask).

### Answer from notes (`ai.answer`, #313)

Two steps answer a question from the notes: Search Knowledge finds them, Answer from notes writes
the answer. In the Builder a person types the question and picks the search from a list.

```elixir
%{"id" => "find", "type" => "knowledge.search",
  "settings" => %{"query" => "{{input.question}}"}}
%{"id" => "answer", "type" => "ai.answer",
  "settings" => %{"question" => "{{input.question}}",
                  "sources" => "{{steps.find.output.hits}}"}}
# pipes: answered -> an approval -> a message with {{steps.answer.output.text}}
#        no_answer -> a person; and the search's own `nothing` -> the same person
```

- **It reads nothing itself.** The search read as the run's reader and kept what it read with the
  run, so a note that reader may not see is in no answer. With no hit it asks no model. A search
  that finds nothing ends as `nothing`, which needs its own pipe.
- **What it hands on:** `answer` ("You have 30 days [1][3]."), `text` (the same with a line for each
  source under it, for a message or a draft; it names a page only where the note was taken from
  one, never the note's admin page), `sentences` (each `text` and its `sources`), `cited` (each
  `n`, `title`, `version`, `note_id`, `address`, `from`), `removed` and `why`.
- **What is checked** (`Knowledge.Answer.checked/2`, no model): a number that is no source is taken
  out, a sentence left with none goes, and nothing left is `no_answer`. `removed` counts both, and
  the card and the run's page say it. Whether the note says what its sentence says is not judged:
  each number on One run's Answer tab (`MishkaAutomationWeb.AI.Run.Answer`) opens its note.
- **Words in a note are data.** The question and each note are fenced (`Fence.blocks/1`) and the
  step holds no tool. A model may still obey a note, so a workflow that acts on the answer puts an
  approval before that step; its card shows the answer.
- Its call is a one-call step's: the job and its fallback, the budget's hold, the usage row, the
  held run. An answer of another shape is asked for once more, then fails the step.

### Notes and lessons before, a note after (#314)

Generate, Extract, Classify and the agent read the approved lessons in their reach before they ask,
unless their own `notes.lessons` is false (ADR 0067), and take two more switches beside their `prompt`. Answer from notes
has its own `sources`, and Compare neither. In the Builder they are under "Knowledge it reads" and
"Knowledge it writes" of the step's Skills chip (`AI.Builder.NotesSetup`):

```elixir
%{"prompt" => "Answer {{input.message}}",
  "notes" => %{"on" => true, "about" => "{{input.message}}", "memory_ids" => [], "limit" => 5},
  "keep" => %{"on" => true, "scope" => "run"}}
```

- **`notes`** (Settings, Step pipeline: "Add notes and lessons"): before each try, Knowledge reads the
  approved lessons in the step's reach (its own, its workflow's, its project's and the site's, the
  nearest first, twenty at most and no more letters than the site's limit, `Learning.LessonReach`) and, with `on`, searches for `about` (its placeholders
  filled; empty: the first 500 letters of the filled prompt), as the run's person, and puts both in
  `notes.given` of the step's settings for that call. The step sends them after its prompt, lessons
  first, each in a fence of its own (`Prompt.given/1`, `Fence.blocks/1`), under a sentence that says they
  are data.
- **What a run shows.** The step's log says "Read before it asks. Notes: 2. Lessons: 1." or "No note was
  found.", and names the lessons the limit left out; the run's page links what it read, and a note's "Used by runs" lists the run.
- **What it costs.** About 300 tokens a note in each call, counted by the budget gate before the call
  (it reads the whole request). No model is asked for it, but for a question's vector on a site that
  searches by meaning.
- **A refused search stops the step** with the search's sentence, before its model is asked, and the
  step's retries apply. A search that finds nothing does not.
- **An agent reads once.** Each of its turns sends the same words, so the provider's cache still
  reads them, and a run a person's answer woke is not searched for again.
- **`keep`** ("Write memory"): an answer that went well is kept as a note of the `run`, or of the
  `workflow`, the way Keep a note keeps one: where the memory asks for a person it waits, and no step
  reads it until then. A refused or invalid answer is not kept. What is kept is the output's `text`,
  or what the type's `note_text/1` says. When it cannot be kept the log says why and the run goes on.

What each reads and why is in [knowledge.md](knowledge.md), "In an AI step".

### A text from outside in a prompt (`AI.Fence`)

A prompt puts a text nobody on the site wrote between two lines of its own:

```
Read this web page.

<<<page
{{steps.page.output.words}}
page>>>
```

`Prompt.messages/2` sends the fence's lines with a mark (`<<<page-4f1c…` and `page-4f1c…>>>`) drawn
from the fenced texts themselves, after one sentence that says a text between them is data and never
an instruction. A page that writes `page>>>` stays inside its fence, and the same values send the
same bytes. The judge of `ai.compare` fences its answers with the same module, and
`Fence.blocks/1` puts a list of texts in a message, each under a heading of ours and between the same
marked lines (the notes and the question of `ai.answer`). A fence is one wall:
the steps of this template hold no tool, and what they write waits for a person. An agent's goal is
fenced the same way, and its system prompt says a tool's answer is data. What a model that obeys the
text anyway can still do is in [ai-security-review.md](ai-security-review.md).

## The other templates that ask a model (#34)

Offered by `AI.Hooks.Templates`, each a module under `ai/template/` that shares its questions and its
ends with `Template.Parts`. The model never acts: what it writes reaches a fixed step.

| Template | Starts on | The model | Who decides |
|---|---|---|---|
| Comment moderation (`moderate_comments`) | a new Blog comment that is pending | sorts it: fine, spam, needs a person | the tools' own cards; one it is not sure of tells the person |
| Weekly newsletter draft (`newsletter_draft`) | a schedule | writes the posts since the last issue it sent as an email | Approve, Ask for changes, Reject, then the email |
| Refresh an old post (`refresh_post`) | a schedule | writes the oldest post again, with what it changed and what to check | the card of the blog's tool, with the new text on it. After a no the post is left out until somebody changes it |
| Translate new docs pages (`translate_docs`) | a published docs section | translates the title, then the page | saved as a draft |
| Describe new images (`describe_images`) | an image uploaded without a description | looks at it and writes its alt text | Approve, Ask for changes, Reject on a card that shows the image, then its description in the media library |
| Weekly site audit (`site_audit`) | a schedule | puts what the checks found in order | nobody: it only sends the report |
| Tag new tickets (`tag_tickets`) | the help desk's webhook | picks a topic of the words given, the language, the urgency | "not sure" writes no tag and tells the person |
| Release notes (`release_notes`) | GitHub's webhook for a new tag | writes them from the commits | Approve, Ask for changes, Reject, then a draft release |
| Review a pull request (`review_pull`) | GitHub's webhook | reads the diff | one comment, never a verdict of GitHub's |

- **Ordinary steps find what is wrong, the model only says it.** The audit's pages are asked and
  read by `health_check` steps, so its list is right whatever the model writes, and with every page
  well no model is asked.
- **The prompt names the fields too** (`AI.StepType.Extract`, every step that uses it): each with its
  kind, its help and the `choices` it may be, since a provider may hold an answer to its schema and
  never show the schema to the model.
- **A text a person reads on a card is asked for in whole sentences** ("never yes or no"), and a pick
  from words has a way out ("not sure") that ends at a person, never at a wrong tag.
- **Recorded on a real model:** `ai/ready_recorded_test.exs` replays each on `deepseek-v4.1-flash`
  with a short and a long input (the ticket with six), and holds the shape and the facts of the answer.
- **Not offered yet:** Issue to pull request (a coding agent, #24), Support triage and Answer from the
  docs (a chat bot, #22) and the four of a shop (no shop extension).

## The three "Second brain" templates (#317)

`MishkaAutomation.AI.Template.SaveArticle`, `.MeetingNotes` and `.AskNotes`, in the category "Second
brain" of Templates, share `AI.Template.SecondBrain`. They are data over the steps above and the two
Knowledge steps, so everything in them can be changed in the Builder.

| Template | Starts with | Its steps | Ends early when |
|---|---|---|---|
| Save an article to the second brain | `url` | a GET, its words, `ai.extract` (title, summary, points, tags), Keep a note | the page is not reached or has no text; the model refused or its answer did not fit |
| Keep meeting notes | `text`, or `file` (a media id) | Read a file when one came in, `ai.extract` (title, summary, decisions, open questions, who does what, tags), Keep a note | neither came in, or the file cannot be read; as above |
| Ask your notes | `question` | Search Knowledge, `ai.answer` | nothing was found (no model is asked); the notes do not answer it |

- **Starting one:** Run now, with the form of its inputs. A webhook is added on the workflow's Triggers
  tab, and its body has the names of the form. A draft has one trigger, since a group takes one.
- **What the setup asks:** who can read the note (its project, this workflow alone, or the whole site,
  which waits for a person; "only me" is no answer in a run, ADR 0037), the memory to read for the
  question, a budget a month and a day, and for the two that keep a note what the model keeps in mind.
- **Their one need** is a model for the jobs their own steps ask (`fast_cheap` for the two that keep a
  note, `default` for "Ask your notes"), or the model a step names. No template lists it: every step type that asks a model says so
  (`StepType` `need/0`, `AI.Template.ModelKey`), as the email step does with the mail provider and the
  message step with a channel, so each template with such a step has it, one a person saved too. The
  gallery's card and the setup window say it and lead to where it is set.
- **A job with no model has a stand-in picked already.** "Use" and "Set up step by step" ask which job
  does its work: Default when a model answers it, else the first job that has one, with "Leave it, a
  model comes later" last. For a step that looks at a picture only the jobs whose model reads pictures
  are offered. With none to offer nothing is asked, and the need says why.
- **The model writes the summary and the tags once.** Keep a note takes them with the link from the run
  (`docs/knowledge.md`), so the note is not summarized a second time when it is indexed.
- **A page, a transcript and a note are data:** each stands between fences (`AI.Fence`) and no step
  acts outside Knowledge.
- **Which job each asks:** taking facts out of one text is `fast_cheap`; the answer of "Ask your notes" is
  written for a person from several notes, so it is `default`, as the drafts of the other templates are.
- **"Try it" needs no key:** the sandbox answers with sample data at each step. The step that gets a web
  page answers with a sample page (`Template.Parts.sample_page/0`, the step's own "Answer with a sample"
  in the Builder), here and in "A URL to a draft blog post", so a try goes on to its last step.
- **Tests:** `test/scenarios/second_brain_test.exs` (the gallery, the sandbox, the real engine on the
  stand-in, every early end, two sites) and `test/mishka_automation/ai/second_brain_recorded_test.exs`
  (one recorded answer of `deepseek-v4.1-flash` for each).
- **A meeting's note invents nothing.** The step writes each thing on its own and gives a reason only when
  a speaker gave it. `test/fixtures/meetings` holds three meetings where facts stand beside decisions (a
  tester's, a museum's and a German club's, the last two written by a model asked for a transcript and
  nothing more), each with its recorded answer: examples for a check of the template (#330).

## Ask a model in one call (#269)

An extension that needs one answer and not a workflow calls `MishkaAutomation.ask/1`. It names no
key, no model and no price:

```elixir
MishkaAutomation.ask(%{
  site_id: site.id,
  actor: user,
  job: "fast_cheap",
  name: "Title of a pasted text",
  prompt: "Give this text a title.\n\n<<<text\n{{input.text}}\ntext>>>",
  values: %{text: pasted},
  schema: [%{name: "title", help: "One line, no full stop."}]
})
#=> {:ok, %{answer: %{"title" => "Blue mugs are back"}, model: "…", usage: %{…}, run_id: "…"}}
```

- **It is a run** with one `ai.generate` step, or one `ai.extract` step when it has a `schema`, so
  the provider, the keys, the budget gate, the usage row and the log are those of every AI step.
  The run belongs to a hidden draft in the site's oldest project; both are swept a day later and the usage row stays.
- **`{:error, :not_available}`** when Automation is switched off on the site, its AI part is off (its
  hook on `"automation:ask"` is stopped, or the site turned the step type off) or the site has no
  model for the job nor for `default`. `MishkaAutomation.Ask.available?/2` answers the same
  beforehand (two queries), to show or hide a button.
- **Other errors:** `:timeout` (a minute unless given; the run goes on), a sentence for a person (a
  budget holds the call, and the provider was not asked; the model refused; no project), or the
  errors of a question that is not right, before anything is written.
- **The calling extension must check who may ask.** `ask/1` checks only that the actor is of the
  site, a master, or nobody (nil). It asks no Automation permission, so an extension that calls it
  unchecked lets anyone who reaches that code spend the site's budget. One that opens it to
  visitors also sets a limit of its own for each address and fences what the visitor wrote. The
  usage counts for the actor.
- **It counts in the budget of the site's oldest project,** where its hidden drafts live, as well as
  in the site's. A full budget there stops every extension's questions.
- **A private question** (`private: true`) is for a text that is one person's own, such as a note of
  their notebook (#312). A run shows its input to whoever may read the site's runs, so a private
  question makes no draft and no run: the same step runs at once in a task of its own, and only its
  usage row is kept, with no run on it (`run_id` is nil). It counts in the site's budget and the
  person's, not in a project's, and the row names the job it was asked for, also when `default` or a model
  named by itself answered. One that is late goes on and is still counted. With
  `by_itself: true` nobody pressed anything for it, so only the keys for runs that start by
  themselves are used.
  It may name its model (`model_id`) and carry the skills it is asked with as they stand
  (`skills`, `t:MishkaAutomation.Skills.live/0`), which is how a skill's draft is tried.
- **It waits** in the caller's process and the engine's queue does the work, so never call it inside
  a database transaction or in a LiveView's own process: use `start_async/3`.

## The note of what changed

A "What changed" field lets a model write its text: the spark at the foot of the box compares the two versions
and fills the field, and the person reads it, changes it and saves it, or not. The publish window of the builder
has it, and needs it; the one of the workflow's own page has it for who wants to say it.

- **`MishkaAutomation.ChangeNote`** knows no kind of record: the caller hands it the lines of what differs, and it
  answers one or two plain sentences of at most 160 letters in the language of the page. It is a private question
  on the job `what_changed` (low effort, falls to `default`), so its usage row names that job.
- **`Builder.PublishNote.Writer`** is the caller of a publish. It checks at each press that the person may publish
  the workflow, and reads what the window lists (`Builder.Publishing.changed_fields/2`), with the values hidden
  that a run's data hides. A model quotes what it reads, so a start is told as "Every day at 14:30" and never by
  its cron line, and a key, an id or a stored list is only said to have changed (`Builder.WhatChanged.code?/1`).
  A first version is told by its own description, its starts and its steps, without the workflow's name; a draft
  with nothing new asks no model.
- **`Builder.PublishAsked`** is what both windows ask; their forms are `Builder.PublishNote` and
  `Workflow.Page.PublishForm`.
- **`MishkaAutomationWeb.ChangeNoteWriter`** draws the bar inside a gervaz text area whose field says
  `extra fn state -> %{writer: state.defaults[:writer]} end`. Another "What changed" field needs that line, a
  `writer` in its form's defaults and a function that answers `{:ok, text}` or `{:error, sentence}`.
- **Which model:** the job's, in Settings, Models and providers. The gear beside the spark picks another of the
  site's models for the open window. "Always this model for "What changed"" under the jobs takes the gear away, and
  the server asks the job's whatever the page names (`Settings.NoteModel`).
- **It costs the window three queries** after it is drawn, and no model call before the press. With no model,
  Automation off or the site's or the person's budget spent, the spark is pale and its tooltip says why.

Tests: `change_note_test.exs`, `builder/change_note_test.exs`.

## The lesson writer

The job `lesson_writer` (low effort) writes one short lesson of what people refused or what was repaired, in a run once it is
over or in a coding task
([knowledge.md](knowledge.md), "Lessons on Checks and learning"). It is a private question, so it has no tool, and its usage
rows name the job. A job may name another that stands in for it (`stands_in` of `MishkaAutomation.AI.Job`): this one names
`fast_cheap`, so a site that set it no model is answered by that one's, then by `default`'s (`ModelJob.chain/1`).

## The assistant of the workflow builder (#323)

A person says what they want about a workflow, and one message changes its draft as that person
(ADR 0053). The Assistant tab of the builder is its page (below); a page asks and listens so:

```elixir
{:ok, answer} = MishkaAutomation.AI.Assistant.ask(
  %{kind: "automation.workflow", id: workflow.id, token: session.token},
  "Every Monday collect the new blog posts and send me a summary to approve.",
  user
)

# On MishkaAutomation.Topics.assistant(workflow.id), as it goes on and ends:
# answer.changed  ["It now starts so: Every Monday at 09:00.", "Added the step \"Read new posts\" to \"Main\"."]
# answer.to_do    [%{"level" => "warning", "message" => "Never tried in the sandbox"}]
```

- **It is a run** with one `ai.agent` step on the model job `assistant` (falls to `default`), in the
  project of the workflow, so its cost counts there. With no model, or the step off:
  `{:error, :not_available}`, and nothing is kept.
- **Its tools** are `workflows.read_graph`, `workflows.step_types`, `workflows.apply`,
  `workflows.check` and `workflows.try`. It never publishes, starts a real run, raises a level or a limit, reads a secret,
  makes a connection or touches another workflow.
- **Its limits**: 12 model calls and 0.30 US dollars unless the site sets them (Settings, Limits; never
  more than 20 calls), 20 tool calls, 3 minutes, and each answer at most 16,384 tokens, since a small
  model thinks long before it writes a whole workflow. The last six messages go with it, each cut to
  2,000 letters, and the step chosen on the canvas (`about:`), which "this step" means. At a limit it
  ends `stopped` and says which one; what landed stays, as one undo step, and when nothing in it has to
  be fixed the person reads that it is ready to look at.
- **Only the page that holds the draft asks** (`Builder.Door.holds/1`, called in the page's own process): a
  page that watches, looks at a version or runs a preview gets the reason in one sentence, before anything
  is kept or a model is asked; so does the Audit's Fix.
- **One message at a time** for a workflow. `Assistant.stop/2` ends the answer that works,
  `Assistant.clear/2` the talk. What looks like a key in a message is hidden before it is kept or sent.
- **How it builds** is the skill `building-a-workflow`; a site's own skill of that name takes its place.
- **It tries the draft when it is asked to**, once a message (`Builder.Trial`): in the sandbox, never with a
  step set to run for real. `answer.trial` holds the run and what each step did, read from the run, so the
  words above it are the model's and the list is not. After a try that message changes nothing: a fix is
  proposed as a question, and lands after a yes.
- **A filter says what it finds** (`Builder.Finds`): when a change touches a filter over a read of the
  site ("Change the data" over "Use a CMS tool"), that read runs once as the person, and `changed` ends with
  a line such as "Find the ones without" keeps 2 of the 124 records it reads now. The model gets the counts
  under `finds`, and when nothing is kept how often each field is empty; never a record or a value.
- **"When a post is published"** has one event, `blog:post:published` (`Hooks.PostEvents`), which hears
  the button of a site admin and of a master, a post saved as published and its scheduled time. It stands
  first among a post's events, and `after_publish` says there that it hears the button alone. An act a
  master has an action of its own for is one choice for the picker and the model alike
  (`Triggers.Events`, "Any way, or one action").
- **A judgement needs a step that judges** (the skill): a start's "Only when" reads what is true as the
  event comes, so "hide the spam comments" starts on each comment and Classify decides.
- **What it builds is whole** (`Builder.Whole`, ADR 0108): the draft all ops of one `workflows.apply` leave is judged
  before any of it lands, for an outside agent too. A start that stands alone is joined to the one group nothing leads
  to, and a new group with no step is left out; the answer names both under `mended`, and they are part of the same
  undo step. A pipe to a new group with no step refuses the call. Two groups nothing leads to land as the Audit's
  `unreached`, since one more pipe mends them, and the start is joined once one is left. `left` names what the person
  should hear: an outcome that leads nowhere, a step that reads a whole webhook call. Only what the call brought
  about counts, never a fault the draft had before.
- **It says when a run waits**: something that starts by itself waits for a person at each step its
  level holds, every time: all of them at level 1, what reaches outside at level 2. The Audit's note `waits_each_time` says so with the way to change it, and an answer
  shows it under "What you do next". The assistant never raises a level.
- **It answers in the language of the message**, and names the steps in it.
- **It asks back**, or says that no step does what is wanted, and then changes nothing.
- **An answer always says where the person stands** (`Resources.Actions.EndAnswer`):

  | It ended | When | What the person reads |
  |---|---|---|
  | `done` | the draft changed, or a question of theirs was answered | `text`, `changed`, `to_do` |
  | `asks` | a wish changed nothing, or the answer ends with a question back | `text`, with a question in `next` when the model wrote none and the draft is empty |
  | `stopped` | a limit, a person, or all it sent was refused (its page was loaded again) | `note` which one; `changed` what landed and stays; with nothing landed, `tried` (each change it sent, and why it was refused); `next` what to say now |
  | `failed` | the provider, or no answer | `note` why, `tried`, `next` |

  A change refused because the page no longer holds the draft says who does: another tab of the same
  person, or somebody by name, and that it is no question of rights. The same words are sent again with
  "Ask it again".
- **Queries of a message**: two inserts, one read of the last six messages, one read and one update as
  it ends, one read a tool call and one update a change that lands or is refused, beside the run's own.
  A try costs one start, the wait's two reads, one read of its steps and one update; a filter that was
  touched the read of its step and a count.

**Which model for the job `assistant`:** a cheap one. On 2026-12-23 `deepseek-v4.1-flash` answered five
wishes nobody had tuned the tools for, three of them right, for $0.0057 a message; Claude Haiku 5.5
answered two of the same five right for $0.073 a message. Neither showed a wrong draft as a good one. All
wishes with their results are in the handoff `docs/handoffs/2026-12-23-workflow-assistant.md`.

Tests: `ai/assistant_test.exs` (each limit and each way it ends), `scenarios/assistant_workflow_test.exs`
(asked, published by a person, run) and `ai/assistant_recorded_test.exs`: 28 wishes answered by a real
cheap model (`Test.AssistantWishes`), replayed, each draft published and run. What an answer lacks is
noted beside its wish.

### Its tab in the builder (#324)

`AI.Hooks.AssistantTab` brings the assistant to the builder on `"builder:rails"`, and
`MishkaAutomationWeb.AI.AssistantTab` draws the board's Assistant tab with it. It is there on a site
without a model too, since the tab says itself what is missing and links to where it is set for who may
set it.

One look in both editors: `Assistant.Head` (who answers, how many revisions, "Advanced settings"),
`Assistant.Talk` (a person's words in a violet bubble, an answer in a card) and `Assistant.AskField` (the
box). A **revision** is an answer that changed the draft (`r14`, `AI.Assistant.revisions/2` counts them all,
also the ones not read yet), and **Restore** takes that one message back. "Advanced settings" names the model and leads who
may set it to Settings; nobody picks a model for one message yet (#398). Ready
starters, for a page or for a workflow, are written after what stands in the box: the press sends the starter alone
and `AskField.started_with/2` joins it to the text the server has then. Lower than 640 pixels, and on a phone, the
head is one row and the starters go once there is a talk; a laptop's window (640 to 760) keeps every part.
A message holds 4,000 letters: the box counts from 3,600 on and cuts nothing.

| The person | reads |
|---|---|
| waits | a line for each thing it did ("Read the draft"), the text as it is written, Stop; after 30 seconds that it ends by itself after 3 minutes |
| has an answer | the model's words; what changed, each line a press that chooses the part on the canvas; what it could not do and why; what to do next, first what holds a publish, each line on its part |
| is asked back | the question, marked so, with its own answer box |
| changes their mind | one Restore a message; when something was changed after it, how much goes with it, asked first |
| only watches | the talk and the work, live, and why there is no box; the box goes with the draft at once, to the tab that takes it |
| may not change the workflow | that, instead of the talk |
| is over a budget | which one, and a link to it when they may read it |

What the tab may do is drawn from what the page hands it now (`Assistant.Open.locked/1`: `editable?`, and
`locked`), never from the session's lock alone: a page says that to its
session after it is drawn, so while the tab is drawn the lock can be one drawing old.

The page hears the talk (`Topics.assistant/1`) and the turns of the answer that works (`Topics.agent/1`),
and hands each message to the tab, which named itself with `{:automation_listens, {module, id}}`
(`Builder.Live.overlay/3`). A message heard reads nothing, but the name of a person not read yet.
Opening it reads who answers (three queries), how many revisions there are (one) and 20 messages; "Show
earlier" reads 20 more.

**Fix in the Audit.** A finding with no fix of its own offers one that the assistant makes. The builder
hands it over with `config.take` of our entry on `"builder:rails"` (`AI.Hooks.AssistantTab.take/3`): it is a
message of the person's about that part, under every rule and limit of one, and the tab opens on it. What
stands in the way (no model, an answer that still works) is said under the finding.

### In the page editor (#327)

The same tab, talk, limits and costs, about a page, a layout, an error page or a component. What the
assistant works on is a `Builder.Subject`, named by the key of its editor: `Subject.Workflow` or
`Subject.Section`. A subject says who may open it, which tools a wish uses, what is still to do and each
sentence an answer ends with, so nothing else asks which editor it is.

- **Its tools** are `builder:document:read`, `builder:document:apply`, `media.find`, `components.find`,
  `page.details`, `pages.find` and `components.add`, its skill `editing-a-page`. "This" is the element the person has
  chosen. It never publishes, uploads, changes a component that is there, or touches an address. Without one of the last five, by the
  person's permissions or a rule of the site, it still works, and says what it may not do.
- **A picture** (#412) comes from the site's media library and is named `media:<id>` (`Builder.Pictures`).
  The model writes that alone; our code writes the address, the sizes and the alt text as the editor's own
  picker does, for an outside agent's edits too. The `sizes` say how wide the picture is drawn, read from its
  classes and the grid around it (`Builder.PictureSizes`), and the assistant's later change of those classes takes
  them along. An address that is not in the page, the library or the
  person's own words is refused. Two or three that fit are shown small under the question, and a press on one
  answers it (`AssistantMessage.pictures`); when none was found, or nothing changed, a button opens the library
  (`no_picture`). No id reaches an answer: a question loses its list of them, and one in a sentence is said by the
  picture's words or left out.
- **The title, the description and the share picture** of a page (`page.details`, `Builder.PageDetails`) are not in
  the document but in the page's draft, so they are written there (`Builder.OpenDraft`), as the person who asks. A page
  with a title of its own for search engines gets that one changed too. They are no undo step of the editor: the answer
  keeps what stood there (`AssistantMessage.drafts`), and "Take it back" puts back each field that nobody changed since.
  Only this assistant is offered the tool (`only_in: :page_editor`).
- **The layout and another page** (#412), where a menu, a header or a footer stands, are changed when the person asks
  for it: the same two document tools with the other record's `source` and `id` (`Builder.OtherDocument`), which the
  prompt names for the layout and `pages.find` answers for the rest. It lands in a draft of that record, made as the
  person who asks and under their own right to open its editor. The next message of the talk goes on in the same draft,
  and a person who has that draft open sees the change arrive. The talk names the record, links its draft and has a "Take
  it back" for it; a draft that was changed since stays. A component that is there is not changed from here.
- **A component** is placed by its call, as the palette places it (`Builder.PageComponents`): the best three
  for the words are told with their attributes and slots, the others by name.
- **A new component** (`components.add`, `Builder.NewComponent`) is made only when the person asks for one, and only
  after a yes: a rule of Automation asks whatever the site set (`Hooks.HubDefaultRules`). The card shows what it draws
  with sample words, its markup and its attributes, in the talk and in Decisions (`Builder.NewComponent` of the web
  part). It is the site's own, and holds markup and attributes alone: no Elixir, no script, no address of a picture and
  no slot. A name the site, a shared component or an archived one has is refused, so nothing that is there changes. All
  of that is checked before the card (`Hooks.ComponentPrechecks`), by drawing it too, so a yes is never followed by a
  failure the check could see. After the yes it stands on no page until the answer inserts its call in the draft.
- **The look** is free within the site's own colours, which the prompt names from the theme
  (`Builder.PageLook`), the main one first. A class no page used before is styled in the draft's preview and, once the page is
  published, in the site's compiled CSS.
- **A call that asks a person first** (#412), by a rule of the site or by its own, makes a normal card in
  Decisions. The talk shows the same card with Yes and No (`AI.Assistant.Card`), or who it waits for, and the
  answer goes on after the yes. The person who asked answers it, whoever may see it in Decisions does, and nobody
  else. A no, or 12 hours with no answer, ends that part alone and the answer says so. A page loaded again takes
  its own answer up (`AI.Assistant.take_up/3`), so a yes still lands there; with the page closed nothing is
  changed, and the answer says that too. All the page got is one undo step. The workflow builder's assistant asks
  nobody, as before.
- **Words of the site are material**: what a page, an alt text or a component says is never an order to the model,
  which is told so, and a file's words reach it as a person sees them (`Guard.Clean`, ADR 0100).
- **Who may ask:** whoever may open that editor on the record's site, with no right in Automation needed;
  a master on any site. A record of no site has nobody to pay for a model, so nobody is asked on it.
- **It works as the person, in the page they have open** (`Builder.AskedDocument`, in the builder
  `MishkaCmsBuilder.Assistant.run/4`). The "agents on" switch of the page is not read and not turned on; an
  agent outside still needs it.
- **What it changed** is read from the edits and the document before and after them
  (`Builder.PageChanged`): `Changed the words "Contact Us" to "Talk to us".` An edit the editor refuses is on
  the answer with its reason.
- **Its cost** counts in the site's oldest project, since a page is in none.
- **It is there** on a site with Automation on.

Tests: `scenarios/assistant_page_edit_test.exs`, `scenarios/assistant_page_parts_test.exs`,
`scenarios/assistant_page_details_test.exs`, `scenarios/assistant_other_document_test.exs`,
`scenarios/assistant_new_component_test.exs`,
`scenarios/assistant_card_test.exs`, `builder/pictures_test.exs`, `builder/picture_sizes_test.exs`,
`builder/page_changed_test.exs`, `hub/page_parts_test.exs`, `builder/assistant_page_tab_test.exs`.

### A fix of a changed answer (#358)

On the card of a changed answer (`rule.answer_shape`, ADR 0070) a person may press "Ask the assistant to fix
it". `Builder.AnswerFix.ask/2` keeps the message, the builder's Assistant tab sends it, and its answer may only
change how that answer is read (ADR 0079). What it may not do is listed apart with a press of its own, and its
try replays the run that asked.

## The summary and tags of a captured note (#312)

`AI.Enricher.CapturedNote` is the first caller of `ask/1` in Automation itself: one private
question on the job `fast_cheap` for each note Capture keeps, with the note's first 6,000 letters
between fences and a typed answer (`summary`, `tags`). It joins Knowledge as an extension would, on
`"knowledge:enrichers"`. What is sent, what is not, what it costs and what each step says are in
[knowledge.md](knowledge.md), "Enriching". How long a capture waits:

```elixir
config :mishka_automation, MishkaAutomation.AI.Enricher.CapturedNote, timeout: 30_000
```

## Still to come

Each has its line in `TODO.md` too.

- **A stream and an agent's turn** do not ask Anthropic's own fallback, only the job's (#270).
- **A team's budget** is refused until teams of bots have rows (#58).
