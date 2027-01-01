# Jido 3, ash_jido, Ash AI and Lua: where to read them

Jido 3 is a beta that moves every week, and Mishka Automation builds on it (ADR 0002). Code here
follows the source and the examples of the exact commits in `mix.lock`, never memory or older docs.

## Fetch and refresh the sources

`tmp/` is gitignored. Clone once, and pull before a task that touches Jido, ash_jido, Ash AI or Lua:

```bash
mkdir -p tmp/refs && cd tmp/refs
git clone https://github.com/agentjido/jido        # main = Jido 3
git clone https://github.com/agentjido/ash_jido    # release/v3 = ash_jido for Jido 3
git clone https://github.com/ash-project/ash_ai
git clone https://github.com/agentjido/skills      # the AgentJido skills (jido, elixir), copied into .claude/skills
git clone https://github.com/tv-labs/lua           # Lua 5.3 VM in Elixir, sandboxed (#94)
git clone https://github.com/ash-project/ash_lua   # Ash resources to Lua, with actor and tenant (#94)
```

```bash
cd tmp/refs/ash_jido && git fetch origin && git checkout release/v3
```

Then check out the commits `mix.lock` names, so what you read is what runs.

## What to read

The AgentJido skills, copied from agentjido/skills 0.8.0, come first: `.claude/skills/jido` (Jido 3
agents, Actions, Signals and Flows, with `scripts/doctor.exs`) and `.claude/skills/elixir` (writing,
checking and reviewing Elixir).

| Need | Read |
|---|---|
| How Jido 3 is put together | `jido/README.md`, `jido/components.md` (every component and its boundary), `jido/docs/architecture/` |
| How to write it | `jido/examples/` (26 chapters, about 200 examples; start with `00_start_here`), `jido/guides/`, `jido/usage-rules.md` |
| Moving from Jido 2 | `jido/guides/reference/v2-to-v3-migration.md` |
| Actions, Flows, Signals | `examples/01_actions`, `02_flow_authoring`, `03_flow_execution`, `08_signals_and_messaging` |
| Durable runs, waits, resume | `examples/12_persistence`, `examples/13_durable_execution`, `guides/durability/`; `Jido.Durable` in `components.md`; ADR 0004 |
| AI agents and reasoning | `examples/15_ai_agents` to `22_application_evaluation` (Jido AI is inside Jido 3) |
| Ash resources as Jido actions and agent state | ash_jido `release/v3`: `guides/`, `lib/ash_jido/`; the Ash-backed agent state is on the branch `feat/ash-row-agent-state` (`AshJido.State.DSL`, `guides/agent-state.md`), not merged yet |
| CMS tools, MCP, vectors | `ash_ai/README.md`, `ash_ai/documentation/`, `ash_ai/lib/ash_ai/mcp/` |
| Lua scripts in a sandbox (#94) | `lua/README.md` (sandbox, `Lua.API` and `deflua`), `lua/lib/` |
| Ash resources from Lua, with actor and tenant | `ash_lua/README.md`, `ash_lua/documentation/`, `AshLua.Docs` in `ash_lua/lib/` |

## Known facts (2026-11-30)

- `jido` 3.0.0-beta.3 is on Hex; main has moved past it. It is one package now: `jido_action`,
  `jido_signal` and `jido_ai` live inside it. It needs `zoi ~> 0.19` and `req_llm ~> 1.30`.
- `ash_jido` 3.0.0-beta.1 on Hex pins `zoi` 0.18.7 and the old split packages, so it cannot sit
  beside Jido 3. Its `release/v3` branch builds on Jido main at a pinned commit.
- A Hex package cannot depend on a Git dependency, so Mishka Automation cannot be published to
  Hex while it needs these Git pins (it is not released now).

## Jido.Durable, as the engine uses it (ADR 0004)

Checked on main `14424fe4` with a PoC (2026-11-30). Read `lib/jido/durable.ex`,
`guides/durability/*` and `examples/13_durable_execution` before changing the engine.

- A Flow is acyclic; a loop is a bounded `iterate`, whose body cannot wait. The engine cuts a
  Definition into acyclic pieces and runs each with `Jido.Durable.start/4` (id `run:piece:visit`).
- A waiting execution resumes only on the same Flow and Action code (MD5); after a change it
  returns `:execution_definition_changed`. So no piece waits inside Jido: a wait ends the piece.
- Durable has no scheduler and no list of executions: the AshOban host starts, resumes and
  recovers pieces, and writes our rows from `status/2` and `result/2`.
- `Jido.Persistence.Ecto` accepts only plain `:binary` columns; an Ash resource can own the table
  with an Ash type whose `ecto_type/0` is `:binary`, so `mix ash.codegen` makes it.
- Long AI work is Jido's durable ReAct (tool review included), one AI step type (#18).
- A finished piece is deleted with `Jido.Durable.delete/2` (agentjido/jido#597, on main since
  `f85e158f`, 2026-12-18; no Hex release has it yet). It answers `:ok`, `{:error, :not_found}`
  (already gone), `:execution_busy` (another operation holds the lock) or `:not_finished`
  (ready, waiting, uncertain); `Engine.DurableCleanup` counts the first two as done and leaves
  the rest for the next `:forget_pieces` sweep.

## The pin: main `1173f0cc` (#218, 2026-12-21)

`mix.exs` pins `jido` to main `1173f0cc` (agentjido/jido#618, the newest commit of Jido 3 on
2026-12-21) and takes `ash_jido` from `release/v3` (`d009f106`). `ash_jido` pins `jido` to
`5dd9eb5c` itself, so our `jido` line keeps `override: true` until it moves. `zoi` stays 0.19.0:
Jido and ash_jido ask `~> 0.19.0` (0.20.1 is on Hex). What changed since `f85e158f`, checked
against every Jido call here (`grep -rn "Jido\." lib test`):

- **#614 (breaking):** `Jido.Persistence.Ecto` keeps Agents as SQL rows in a second table
  (`<byte table>_agents`, here `mishka_automation_durable_records_agents`). Automation starts no
  Agent, so the table is not made and nothing reads it. Durable executions stay byte records in
  `MishkaAutomation.DurableRecord` (the default `execution_layout: :binary`), so the table and
  its resource did not change and no migration was needed.
- **The namespace pins the layout:** Jido writes a manifest into a namespace the first time it
  opens it (`records: %{agent: "sql-v1", execution: 3, wake: 3}` now, `agent: 3` before) and
  refuses to start on one another layout opened: `{:persistence_namespace_mismatch, expected,
  actual}`. Jido's guide says to take a fresh namespace, never to delete the manifest, so the
  engine's namespace is `"mishka_automation/2"` (`engine.ex`). Records of the earlier
  `"mishka_automation"` stay in the table; `Engine.DurableCleanup` never reaches them.
- **#615 and #618:** `execution_layout: :native` keeps Durable executions in five SQL tables and
  adds `Jido.Durable.list_executions/2` (discovery by ready, open waits or due time) and
  `inspect_execution/2`; `start/4`, `resume/3` and `signal/5` take `:max_components`. Not used:
  the five tables come from Jido's own migration helper, which hard rule "migrations by
  `mix ash.codegen` only" refuses unless each becomes an Ash resource, and the AshOban host
  already knows every piece from its own rows. The native layout would need yet another
  namespace.
- `Jido.Durable.start/4`, `ref/2`, `result/2`, `delete/2` (same four answers), `Jido.Exec.run/4`,
  `Jido.Flow.new!/1`, `Jido.Flow.Ref`, `Jido.Signal.new!/3`, `Jido.Expr`,
  `Jido.Error.retryable?/1` and `Jido.Durable.Operation`'s lock key (used by two tests) did not
  change. The examples `12_persistence` and `13_durable_execution` did not change.

### GuardedStruct schemas through `Jido.Joi.GuardedStruct` (#609, checked 2026-12-21)

`Jido.Joi.from!(Jido.Joi.GuardedStruct, Module)` takes only a plain struct: `String.t()`,
`integer()` and `boolean()` fields, a `derives:` of at most `sanitize(trim)` and
`validate(<type>, min_len=N)`, single nested `sub_field` objects, no `main_validator`,
`validator`, `auto:`, `from:`, `on:`, `domain:`, `struct:` or `structs:`, and literal defaults.
No step type's settings fit (each was asked with `Jido.Joi.GuardedStruct.schema/2`), so every
Action schema here stays `Jido.Joi.map()`:

| Shape | Why it does not fit |
|---|---|
| `Engine.Step` params | `settings`, `data`, `context` are open maps |
| a step type's `%{settings:, input:}` | `input` is the step before's open output |
| `Http`, `HealthCheck`, `Delay`, `Condition`, `Join` settings | a `main_validator` or a custom callback |
| `Human` (Approval, Question, Recover), `ForEach`, `Caught`, `Signal`, `Script`, `Log`, `Subflow`, `SendEmail`, `SendMessage`, `ToolCall` settings | a `derives:` beyond trim and `min_len` (enums, lengths, formats) |
| `Notify` settings | a `list()` field |
| `Transform` settings | a `dynamic_field` (any names, any values) |
| `FanOut` | no settings |
| the AI steps' settings (`ai.generate`, `ai.extract`, `ai.classify`, #259) and their outputs | enums, lengths and lists, `sub_field` lists, map fields; only the classify answer and an extract shape module go through the adapter, as the model's output format (`docs/ai.md` "Not through `Jido.Joi`") |

`Engine.Step` calls a step type's `run/2` itself, so a step type's schema is never what checks
its settings: the settings module's own builder does (`engine/step.ex`). A new Action whose input
fits the list above uses the adapter (a tool of the AI step, #256 and later).

## The agent loop: Ash AI's ToolLoop, not Jido's ReAct (spike #7, 2026-12-21)

Run on Jido `main` `1173f0cc`, Ash AI 1.5.6 and ReqLLM 1.33.0; the table is on #7 and the plan on
#18. `ai.agent` runs on `AshAi.ToolLoop`: it keeps no state, so a tool review is a decision card
and the turns are our rows. What Jido 3's `Jido.AI.Reasoning.ReAct` did on the same task:

- A tool review (`tool_policy review`) waited, survived an OS restart with a persistent instance
  (`Jido.activate_agent/3`), and resumed after the tool's Action and the agent's settings were
  changed. A change of Jido's own ReAct modules was not tested.
- The review window is fixed at 5 minutes (`@window_ms` in `react/actions/request_tool_review.ex`).
- The default inference client reads ReqLLM's global config; a key per site needs our own
  `Jido.AI.InferenceClient` with an inference binding.
- On a node that had not loaded Jido's modules, activation answered
  `{:error, :invalid_persistence_record}` (safe term decoding) until they were loaded.
- `Jido.Joi.from!(Jido.Joi.GuardedStruct, Module)` gave a tool its schema from a guarded_struct.

## Ecosystem packages (checked 2026-11-30)

Hard rule 21: use a Jido ecosystem package before writing our own. Refresh this table with
`gh repo list agentjido --limit 100 --json name,description,pushedAt` and
<https://jido.run/ecosystem>. New repos appear every month, so sort them by last push. "Fits" means it runs on Jido 3, keeps data in Ash rows or behind an
Ash boundary, and can isolate sites.

Which package to look at first, and which ones Jido 3 made needless: [ecosystem.md](../ecosystem.md). This table says what we
found when we tried to use one.

| Package | What it is | Where it would serve us | Fits now? |
|---|---|---|---|
| `jido` (main) | Agents, Actions, Flows, Signals, Durable, AI, Statechart and Ecto persistence plugins | Every step is a Jido Action; AI agents; signals | Yes (pinned) |
| `ash_jido` (`release/v3`) | Ash actions as Jido Actions; Ash-row agent state | CMS steps and AI tools from our resources | Yes (pinned). Its `main` is on Jido 3 too (checked 2026-12-28) |
| `jido_mcp` | MCP clients and servers as Jido Actions | MCP hub (#19, plan #169) | **Retired** (checked 2026-12-12): it was built on `ex_mcp` 1.x and Jido 2.3, and is not kept up for Jido 3. The hub is Ash AI (ADR 0021); see "The MCP hub's library" below |
| `jido_chat` + `jido_chat_*` (Slack, Telegram, Discord, WhatsApp, Teams, GitHub, X, Signal) | One chat core with channel adapters | "Post to the channels", bots and chat triggers (#22, Stage 6) | On Jido 3 on its `main` (3.0.0-dev, checked 2026-12-28), with the adapters inside; the single `jido_chat_*` packages are the old line. Read it before the next step of #22 |
| `jido_connect` | Spark DSL for connectors, credential leases, webhooks | Outside-service steps and triggers | Its `main` is the Jido 3 line (checked 2026-12-28), not on Hex: not yet |
| `jido_memory` | Memory runtime for agents | Knowledge and memory (#23, Stage 7) | **No** (checked 2026-12-19, 1.0.2): it needs `jido ~> 2.4`, keeps records by namespace with no site and no policy, and its README says its Postgres store "is not pgvector" and it is not a semantic memory. Knowledge is our own on Ash (ADR 0037, `docs/knowledge.md`); a `Jido.Memory.Provider` that reads Knowledge can come with the AI step (#247). Look again when it runs on Jido 3. Re-checked 2026-12-20: its newest commits (to `1ca747eb`, 2026-12-04) are dependency bumps. Checked 2026-12-28: `main` is 2.0.0 and asks for exactly Jido 3.0.0-beta.3; its fit with sites and permissions was not read again |
| `jido_browser` | Browser actions for agents | A "read a page" step | No: planned for deprecation, `Jido.AI.Browser` is inside Jido 3 (checked 2026-12-28) |
| `jido_eval` | Agent and LLM evaluation | Checks and evals (#25, Stage 9) | **Not for Knowledge** (checked 2026-12-19): its README says it is planned for deprecation in favour of `tune`; the Knowledge suite's measures (recall, mean reciprocal rank) are rank arithmetic and need no judge (#242). Check `tune` before #25. Re-checked 2026-12-20: newest commits (to `c6859e9a`, 2026-12-18) refresh dependencies only |
| `plumbline` 0.9.0 | Quality checks of an Elixir package, for developers and coding agents: a five-step ladder, a lock CI holds, mutation challenges. A dev tool: it runs beside the code and needs no Jido | The report a coding agent works against (#24); ideas for checks (#25) | **Borrow ideas, not a dependency** (checked 2026-12-23): the shared CI already runs what its ladder measures, and it broke its own file format between 0.7 and 0.9 within two days. Why, in #214 |
| `jido_otel`, `jido_live_dashboard` | OpenTelemetry bridge, LiveDashboard pages | Operations | No: both planned for deprecation; Jido 3 has its own telemetry and OpenTelemetry (checked 2026-12-28) |
| `jizoku` + `kansoku` | Durable workflow runtime and its dashboard | — | **Deprecated** (its author, 2026-11-30): its work moved into Jido core as `Jido.Durable`. Do not use it; use `Jido.Durable` (ADR 0004). |
| `jido_ecto`, `jido_statechart` | Being deprecated | None: Jido 3 has both inside | No |

### The MCP hub's library (checked 2026-12-12, read from each library's source)

With `jido_mcp` retired and no official Elixir MCP SDK, the hub is Ash AI 1.5.6 for its own
server and for outside servers, with `ash_authentication_oauth2_server` for the agents' browser
sign-in (ADR 0021, research comment on #1). It needs no new dependency for the server and runs
each call as the caller on the site through Ash. `MishkaAutomation.Hub.Protocol` is a small
behaviour, so another library can stand in for it later.

| Library | Why it is not under the hub |
|---|---|
| `ex_mcp` 1.8.2 | Dropped for the hub on 2026-12-13 (#185, ADR 0021 amendment): 1.8.2 (2026-12-07) is still the newest; full lists are built on Ash AI, and its two extras (a pushed `list_changed`, MCP tasks) cost a global call on every request. `Hub.Protocol` still lets it stand in later. One maintainer, 46.6k downloads, being renamed to `arbor_mcp`; it starts about twelve processes with one global session manager on every call's path, and brings cowboy, plug_cowboy, mint, mint_web_socket, ex_json_schema and jose. Its OAuth only checks a token; no Ash wiring for one user on one site |
| `anubis_mcp` 2.2.0 | One maintainer, 656k downloads; one named server process for every site and one OAuth address, so a site of its own needs work around it; brings `peri` |
| `jido_connect` | No MCP server; the host keeps the credentials; pinned to another Jido and not on Hex |

Ash AI's gaps, none blocking version one: it keeps no sessions (Streamable HTTP POST only) and
says `tools/list_changed` is false; both are noted upstream work in #1. Its `tools:` is a fixed
list, so a full group's own tools are added to its `tools/list` answer before it is sent
(`Hub.Protocol.Full`, #185) until Ash AI takes `tools:` as a function of the request.
