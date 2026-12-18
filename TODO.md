# What is still a placeholder or a known gap

The admin pages follow the approved design (`develop/mishka_automation_design/site`). Where Automation does not store the data yet, a page shows a placeholder value. Every placeholder has a `# TODO:` in the code, and a line here. Delete the line when the page reads real data, with the placeholder and its `# TODO:`, in the same commit.

A known gap (something the builder or a page cannot do yet, written in a doc, the guide or a code comment) has a line here with its GitHub issue, in the Editor section or on its page. Delete the line and every mention of the gap in the same commit that fixes it. Done work is never kept here as a ticked line.

Find the placeholders in code with:

```bash
grep -rn "# TODO" lib
```

## Live everywhere (owner, 2026-12-12)

Every block of every dashboard page updates with no reload. Audit of 2026-12-12; each line is a block that still needs a reload.

- [ ] **Control room:** connection health, people count and step type count; project names on the map. Follow `Topics.connections`, `Topics.members`, `Topics.projects` and a step type switch topic. `live/admin/dashboard/control/index.ex` (#76)
- [ ] **Overview, One run, One workflow:** project renames (`Topics.projects`); One run also a workflow rename (`Topics.workflows`); Workflows list `also Project` in `__fragments/workflow_admin.ex`. (#76)
- [ ] **Workflows list:** "Create your first workflow" banner and the New form's projects are read once (`choices`). Follow workflows and projects, read them again. (#76)
- [ ] **One workflow › Settings:** site limits and card hours (follow `Store.topics`); "Last failures" (MemoryFailure) never refreshes. (#76)
- [ ] **Templates:** the setup panel's "needs" does not follow connections. (#76)
- [ ] **Decisions:** names of who may answer and workflow names (members, workflows topics). (#76)
- [ ] **Trust:** request evidence and where the requests stand (Autonomy levels' status bar) do not follow runs, only workflows, level cards and the level history; month counts, risk asks and refusals do not follow step runs (`automation:step_run:<site>:created|updated`, now published). (#76)
- [ ] **Projects:** the opened project's People drawer. (#76)
- [ ] **Library and One step type:** a step type turned on or off (`automation:step_type_switch:<site>:changed` has no `Topics` function and no follower); Used by count and table (follow workflows); Hooks table (settings and plugin changes). (#76)
- [ ] **One tool:** "Blocked by a rule" (follow `Topics.block_rules`). (#76)
- [ ] **Settings:** side menu counts beyond `automation.*` keys; Roles part; Triggers part kind tiles; Channels part; Plugins, Pipeline and one plugin's Used by (mishka_installer sends no signal on install/stop); Connection page's Used by. (#76)

## Workflows list

- [ ] **Cost column:** the cost of a run, priced from the live version's steps. Real once runs record what their models and tools cost. `templates/workflow_parts.ex` `cost/1` (#28)
- [ ] **Evals button** ("Evals: x of y pass"): counts sample eval cases. Real once eval suites exist. `workflow/sample.ex` `evals/1`; its link goes to the failing workflows until the suites page exists, `live/admin/dashboard/workflows/index.ex` `evals_path` (#28)
- [ ] **Change the budget** (selection bar): opens nothing real yet. Needs a form that sets the budget of many workflows, once budgets are stored. `live/admin/dashboard/workflows/index.ex` (#28)

## One workflow

### Overview

- [ ] **Step kinds** "AI step", "Coding agent", "Check": stand-ins read from the step's id. Real once those step types exist; then re-seed. `workflow/sample.ex` (stand-in kinds, `kind_does`) (#27)
- [ ] **Prompt of an AI step.** Needs AI steps. `workflow/sample.ex` `prompt` (#27)
- [ ] **Cost a run** tile and step costs. Needs runs and step runs that record their spend. `workflow/sample.ex` `run_cost`, `step_cost`, `cost_of` (#27)
- [ ] **Budget this month** ("$x of $y"). Needs stored budgets and recorded spend. `workflow/sample.ex` `budget` (#27)
- [ ] **What it uses:** (#27)
  - [ ] **Skills:** linked to the Settings page until a Skill page exists. `workflow/sample.ex` `skills` (#27)
  - [ ] **Models:** from the AI step's settings. `workflow/sample.ex` `models` (#27)
  - [ ] **Knowledge:** linked to the Projects page until a Knowledge page exists. `workflow/sample.ex` `knowledge` (#27)
- [ ] **Proof** (eval cases, checks on steps). Needs eval suites and recorded checks. `workflow/sample.ex` `suite`, `step_checks` (#27)

### Checks and evals tab

- [ ] **Checks on each step**, what happens when one fails, and the pass rate. Needs recorded checks. `workflow/sample.ex` `step_checks`
- [ ] **Eval suite**, its last result, **Run it now** and **Open the suite**. Needs eval suites and their page. `workflow/sample.ex` `suite`, `suite_path`; `workflow/tabs/checks.ex`

### Versions tab

- [ ] **Evals pill** on each version. Needs eval results kept per version. `workflow/sample.ex` `version_evals`

### Draft checklist

- [ ] **Budget, eval cases and checks** items of a draft with an AI step. Needs budgets, eval suites and checks. Move them into `MishkaAutomation.Workflow.ToDo` then. `workflow/sample.ex` `draft_items`

## Editor

- [ ] **A Recent row in the workflow editor opens History with no change marked:** builder#87 gives the page editor's Recent rows their History entry id, but the workflow editor's steps (and other editor kinds) carry none, so pressing one opens the whole History. Give each editor kind's agent step its History entry id, like `AgentPresence.did/6` with `%{label, entry}` (mishka_cms_builder#87).
- [ ] **Assistant tab, "Find one among the extensions":** hidden for now. The builder draws the link only when it is given an `install_path`, and nothing gives one yet. Real once an AI assistant extension and a page to pick one exist: pass that page and the permission that shows it. mishka_cms_builder `live/kind_assistant.ex` `empty/1`, `live/kind_chrome.ex` (#92 m9) Shown to users as "No assistant is connected" (the guide says so in section 9). Issue #19.
- [ ] **A chat message start reads "By hand"** (the Library tile's tooltip and the trigger card's subtitle): no chat trigger type is registered, so `Design.trigger_text` falls back to "By hand" and no workflow starts from a chat message. The Audit now warns "No installed trigger type runs this start: it will not fire." Real once the channels plugin registers its chat trigger type. `design.ex` `trigger_text/1`, `triggers/words.ex` (#46)
- [ ] **A hand-made event of an extension has no field list or label of its own:** the picker reads every event from the compiled code (`MishkaInstaller.Event.Discovery`) and the core notifier's resource events (`Hooks.ResourceEvents`), so an event fired with a plain map (`blog:post:published`, the File seller's `order:paid`) shows words read from its key and no fields under "Only when" or Publish's `input.*` check, unless its extension describes it on `automation:trigger_events`. Real once the installer's catalog (mishka-group/mishka_installer#130) and the core's declared events (mishka-group/mishka_cms_core#182) ship; then `Hooks.ResourceEvents` goes too, and `Triggers.Taps` moves to the installer's own taps (mishka-group/mishka_installer#131). `triggers/events.ex`, `hooks/resource_events.ex`, `triggers/taps.ex` (#144; the File seller's part mishka-group/mishka_file_seller#83)
- [ ] **A CMS event trigger cannot answer the code that fired it:** every event trigger runs in the background, and a `before_*` event is not offered at all. "Answer the caller" (a `delivery` option, a sync tap with a timeout and a fallback, an "Answer" step) runs only an in-memory workflow. In-memory runs exist (#142); the option itself is not built. `triggers/events.ex` `options/2`, `triggers/taps.ex` (#146)
- [ ] **A "before" answer and an in-memory run have no origin test yet:** the test that a run's write inside an in-memory workflow (#142), and the answer to a `before_*` event, carry the same origin waits on "answer the caller" (#146): a `before_*` event is not offered and the option is not built. The core's notifier and before-hook already put the origin in `meta`. `engine/origin.ex`, `triggers/taps.ex` (#147)
- [ ] **A call to the site's own API or pages starts a new chain:** a "Call a web address" step to the site's own webhook carries its run's origin in a signed header; a call to the API or pages carries it too, but nothing there reads it, so such a loop is slowed only by the starts-a-minute limit. The Audit warns (`own_address`). Real once the API and pages read the header. `engine/origin.ex`, `step_type/http.ex` (#147)
- [ ] **A top-bar registry:** the top bar of the builder gets its entries from a registry that an extension can add to. A feature for later, not a fix. Noted as m16 in #92 (#92)
- [ ] **Builder Assistant: one backend only:** the Assistant rail reads one module from the app env (`MishkaCmsBuilder.AiBackend.adapter/0`); more than one backend, answers that stream and a choice per site wait for the AI assistant work. mishka_cms_builder `ai_backend.ex` (#195, #19)
- [ ] **Elixir script step:** a script step in Elixir runs the same interpreter on a restricted node of its own (no database credentials, no secrets, reached with `:erpc`); not built until stage 1 is measured and the owner says the node is wanted. `elixir_script.ex` (#128)

## Runs list and one run

- [ ] **Cost** of a run and of each step. Needs recorded spend. `workflow/sample.ex` `run_cost`, `step_costs` (#29, #57)
- [ ] **Cost tab** of a step: model calls, tokens, tool calls, spend. `workflow/sample.ex` `spent` (#29, #57)
- [ ] **Budget for this run** in Facts. Needs a per-run cap and recorded spend. `workflow/sample.ex` `run_budget` (#29, #57)
- [ ] **What it read** link: goes to the Projects page until knowledge exists. `live/admin/dashboard/runs/show.ex` `read_link` (#29, #57)

- [ ] **Seeded sample workflows on the dev site fail their start on every event they hear.** The verify of 2026-12-18 saw the samples started by a blog post's event (`01a258cb-...`, "Notify about release notes") refused at each `hear` with the `input_field` rule: their live version reads fields the event does not hand there. A start now says "Its live version can no longer be read" with one warning and a failed signal, not a crash; why the event lacks the fields on :4030 (the blog's fields plugin, or the seeds) is not found yet. Issue: to file. `dev/sample_workflows.ex`

- [ ] **Run and Wait states are not declared with AshStateMachine yet.** Workflow declares its moves in a `state_machine`; runs and cards still move theirs in the engine with `attribute_equals` validations and atomic updates. Engine work, planned first. Issue: [#166](https://github.com/mishka-group/mishka_automation/issues/166). `resources/run.ex`, `resources/wait.ex`

- [ ] **Finished Durable runs are deleted through a Jido internal.** `Engine.DurableCleanup` calls `Jido.Persistence.ContinuationStore`; Jido now ships a public `Jido.Durable.delete/2` (agentjido/jido#566, #597). Switch after the current hub and Localize work. Issue: [#187](https://github.com/mishka-group/mishka_automation/issues/187). `engine/durable_cleanup.ex`

## Templates

- [ ] **Usual cost** of a template. Needs recorded run costs of the workflows made from it. `workflow/sample.ex` `usual_cost` (#34)
- [ ] **Describe what you want:** the AI assistant drafts a workflow from what a person writes; until it exists the button opens Start empty and carries the "Sample" chip. `hooks/templates_page.ex` (#19; the page #34)

## Decisions

- [ ] **Card chips, evidence and risk**: the sample runs carry them in their input under `"card"` (with the title, subject, body and "Look at it" their steps leave empty; an Approval or Question step says those in its Setup, filled from the run). Real once AI steps write them as their output. `decisions/card.ex` `from_input/1` (#30)
- [ ] **Open the coding job:** drawn only when a card keeps a `job_path`, and no card does. Real once Automation has coding agents and their jobs. `decisions/parts.ex` `coding_job_path/1` (#30)
- [ ] **Keep this as a lesson** (reject and changes windows): kept as `"lesson"` on the answer, and the answered sentence says so. Real once Checks and learning proposes lessons from it. `decisions/reject_form.ex`, `decisions/changes_form.ex`, `resources/__changes/keep_answer.ex` `then_text/2` (#30)
- [ ] **Chat** as a place to send and answer cards (rules window, give window's "and in their chat"): not offered. Real once Automation has a chat channel. `decisions/rules_form.ex`, `decisions/give_form.ex` (#30)

## Autonomy levels

The page of #168, one page since 2026-12-12: the ladder (levels, moves, share, this month's raises and drops, the site's rule), Requests with where they stand (ready, needs checks, needs runs, closing soon), their moves and their panel beside the list (what was measured, the checklist, Raise, Raise anyway, Refuse, each with Undo), History with the last 30 days, each kind's count, Search, its kind filter and Export, How levels work with this month's calls per kind, and Never allowed read real data. Hidden until their parts exist (#168):

- [ ] **Budgets** (the site's spend, cap and forecast, the rows per workflow, person, team and model, Today, By model and **New budget**): not drawn on the page or the workflow's Trust tab. Real once the AI steps plugin keeps usage rows and budgets are stored and checked before every model call. The Overview, Control and People still draw the sample month. `trust/sample.ex` `month/0`
- [ ] **Bots on each level** (the tiles' second count): not drawn. Real once Automation has bots (#168).
- [ ] **The row after a failed check** (How levels work): not drawn. Real once checks record their verdicts and drop a level for them (#168).
- [ ] **The ready ones first** (Requests' order) counts only the checks put on record, not what the runs measured or a past expiry; the row's status says the rest. Real if the order should read every card's runs (#168). `resources/__fragments/level_request_table.ex` `ready_rank`

## Settings

- [ ] **Model providers and their models** (Models and providers part, the Provider page, Add a provider): four sample providers with their models, addresses and keys. Real once the AI plugin offers its providers on an `automation:models` event. `settings/sample.ex` `providers/0` (#31)
- [ ] **Which model does which job** (model, effort, fallback, calls today): sample jobs, saved per site as a stand-in. Real once the AI plugin reads a step's job from them. `settings/sample.ex` `jobs/0`, `settings/stand_ins.ex` `jobs/1`, `save_jobs/3` (#31)
- [ ] **Model facts** (conformance test, prompt cache hits, refusals this week) and the Provider page's spend, calls, refusals and cache tiles and its Jobs that use it: sample numbers, each marked with the "Sample" chip. Real once the AI plugin keeps usage rows. `settings/sample.ex` `model_facts/0` (#31)
- [ ] **Coding agent machines** ("1 machine is connected, 1 is idle"): a sample count. Real once the coding agents plugin pairs machines. `settings/sample.ex` `machines/0` (#31)
- [ ] **Access keys and bots** (Who may use it counts): sample key and bot counts. Real once Automation issues keys and keeps bots. `settings/roles.ex` (#31)
- [ ] **What a connection is for** (the Kind column of the connections list: Model provider, Chat channel, OAuth app, Webhook secret, HTTP key): "Model provider" is read from the sample providers by the connection's name; a chat channel or an OAuth app is the connection a platform of an installed plugin names (`Settings.Channels`). Real once the AI plugin says which connections its providers sign in with. `settings/connection_cells.ex` `service/2` (#31)
- [ ] **Test it** (Provider page): says what a test would do. Real once the AI plugin can test a provider. The Connection page's Test it is real: it asks the connection's address and keeps the result as a call. `live/admin/dashboard/settings/provider.ex` (#31)
- [ ] **Add a model** (Provider page): a toast only. Real once the AI plugin adds a model after its conformance test. `live/admin/dashboard/settings/provider.ex` (#31)
- [ ] **A model switched off, and what a model can do** (Provider page, Models tab and its drawer): the switch is saved per site as a stand-in no step reads yet; the "What it can do" chips are fixed words. Real once the AI plugin skips a model that is off and lists each model's abilities. `settings/stand_ins.ex` `set_model/5`, `live/admin/dashboard/settings/provider.ex` `model_can/0` (#31)
- [ ] **Use it for a job** (Provider page, a model's row and drawer): opens the Models and providers part, where the job table changes a job's model. The design's own window (pick a job as cards, then its effort) comes with the AI plugin's jobs. `live/admin/dashboard/settings/provider.ex` (#31)
- [ ] **A provider's limits** (Provider page): saved per site as stand-ins nothing reads yet. Real once the AI plugin ships and reads them. `settings/stand_ins.ex` `save_provider_limits/4` (#31)
- [ ] **Revisit, owner's choice for now:** the Limits part keeps two rows the design does not show ("Starts in one workflow", "Count time waiting for a person"), because the engine obeys both.  Decide when the channels plugin and the design's limits are settled. `settings/site_limits.ex` (#31)
- [ ] **Limit rows with no reader yet** (rounds in an agent step, fix rounds, eval results and removed cases): saved and checked, not yet obeyed. Real once the AI plugin and the checks plugin read them. `settings/site_limits.ex` (#31)

## Library

- [ ] **How one step is put together** (the AI step and its five parts): a sample step. Real once AI steps exist and the Library draws one of the site's. `library/sample.ex` `anatomy/0`, `library/parts.ex` `anatomy/1` (#35)
- [ ] **Skills** (the cards, their categories, loads and New skill): eleven sample skills; New skill and a card say so in a toast. Real once the skills plugin lists the site's skill folders and how often each loads. `library/sample.ex` `skills/0`, `categories/0`, `live/admin/dashboard/library/index.ex` (#35)
- [ ] **Evals button** ("Evals: x of y pass"): a sample count; pressing it says so. Real once eval suites exist. `library/sample.ex` `evals/0`, `live/admin/dashboard/library/index.ex` (#35)
- [ ] **Who else calls a tool** (the tool page's "One thing, used three ways", its AI step and bot row): sample counts of AI steps and bots by the tool's name, under the part's "Sample" chip. A tool's numbers, bars, calls and Used by are real, from the workflow steps that call it and the calls agents and pages make through the MCP hub (`MishkaAutomation.Tools.Use`); AI steps and bots add their calls there once they exist. `library/sample.ex` `ai_callers/1` (#35)
- [ ] **An MCP page and a client page do not follow the site's tool settings:** a tool turned off or set to Never leaves the hub page and the Library at once (`StandIns.topics/1`), but stays on an open MCP page's Its tools and a client's tools until a reload. Issue: to file. `live/admin/dashboard/hub/mcp.ex`, `live/admin/dashboard/hub/client.ex`
- [ ] **The same call twice is not refused by the hub** (tool page, Policy tab, "Kept safe by the hub"): the panel lists what holds today (the permission a caller needs, a change of the default that asks why, whether the tool is locked, its receipt checks, a read-only key refused a change, Ask first, the call log). The design's "The same call twice does nothing" needs an idempotency key on each hub call. (A master's lock for all sites is a hub rule on All sites, #193, listed under "Rules on this tool".) `hub/call.ex`, `live/admin/dashboard/library/tool.ex` `policy/1` (#35)
- [ ] **The builder guide's Library picture still shows Send an email and Notify people in Actions:** its text names the Messages list; `images/library-actions.webp` needs a new picture of the builder's Steps tab with the Messages section. `docs/artifacts/workflow-builder-guide/index.html` (#189, [issue](https://github.com/mishka-group/mishka_automation/issues/189))
- [ ] **The MCP hub guide's agent card and activity line pictures predate the readable-cards polish:** re-shoot `images/140-agent-edit-card.webp` and the activity line pictures of section 15 at :4030 so they show the sentence card, the fold and the lock. `docs/artifacts/mcp-hub-guide/index.html` (#204)
- [ ] **The MCP hub guide's Connect pictures predate the agent tabs:** `images/02-address-card.webp`, `03-connect-key.webp`, `04-connect-codex.webp` and `04-connect-any.webp` still show the agent chips as radios and the ways in as two cards; re-shoot them at :4030 with the tab list, "Show setup for" and the line saying any client may connect. `docs/artifacts/mcp-hub-guide/index.html` (#188)
- [ ] **The MCP hub guide has no picture of the "Another site" chip:** it shows only when the next waiting card is of another site than the card just answered, and on the dev site "local-store" always has cards waiting. Needs a second site with a waiting card. Gap note in section 20 of `docs/artifacts/mcp-hub-guide/index.html` (#204)
- [ ] **A step type cannot name its family, and an unclaimed one is hidden or shown as Engine:** the builder palette drops a step type no family claims, and the Library lists it on Engine among the engine's own types, with no warning. A `family:` option, an "Other steps" shelf, a dev-time warning and test-kit checks. `step_family.ex`, `builder/library.ex`, `library/page.ex` (#190, [issue](https://github.com/mishka-group/mishka_automation/issues/190))
- [ ] **A site admin cannot add a channel without code:** a per-site Channel (a connection, a path and a body) as a custom provider on `automation:channels`, with one Messages step to send through it. Builds on the Settings, Chat channels work. `settings/channels.ex` (#191, [issue](https://github.com/mishka-group/mishka_automation/issues/191))
- [ ] **Library draws every shelf and tile:** the first 4 categories show with an "N more categories" row, and each shelf shows its first 11 tiles with an "N more" tile; both load the next page in place, through gervaz, in the current tile look. `library/parts.ex` `step_types/1` (#192, [issue](https://github.com/mishka-group/mishka_automation/issues/192))

## People

The people, their roles, what they made, the runs they started, the cards they answered and the cards waiting for them, their level changes and versions, what they may do, Give access, a role's Edit, Remove from Automation and Give the roles back (each with Undo) read and write real data. The rest is drawn from samples, each block marked with the "Sample" chip:

- [ ] **Spend and budgets** (the Spend column, the person's Spend tile and Usage this month with its days, the steps on their own agent): sample numbers made from the person's id and their real runs. Real once the AI steps plugin keeps usage rows and budgets are stored per person. `people/sample.ex` `spend/1`, `usage/1` (#32)
- [ ] **Change the budget** (one person's page and Usage this month's Change): hidden until budgets exist. Show them again with the budget form, once budgets are stored per person. `live/admin/dashboard/people/show.ex` page head, `people/parts.ex` `usage/1` (#32)
- [ ] **Median answer time** (one person's Answers in tile): read from the cards they answered in memory. Move it into one SQL `percentile_cont` once the deck keeps many answers per person. `lib/mishka_automation_web/people/page.ex` `answer_time/2` (#32)
- [ ] **Bots as accounts** (the top number, "Bots act as accounts", "Bots they answer for"): sample bots whose owners are the table's people in turn. Real once Automation has bots with an owner. `people/sample.ex` `bot_count/0`, `bots/1`, `bots_of/2` (#32)
- [ ] **Own agent**: a sample paired machine. Real once the coding agents plugin pairs machines with a person. `people/sample.ex` `agent/1` (#32)
- [ ] **Counts of the People list in SQL** (the stats, "Cards waiting · on N people" and each row's waiting count): `Page.top/2` reads every person, every role and every open card of the site and matches cards to people in memory on each live refresh (at most every 2 s). Fine for a few hundred people; for thousands, count in SQL (aggregates on the roster) and read only the rows shown. `lib/mishka_automation_web/people/page.ex` `top/2`, `lib/mishka_automation/people/roster.ex` `waiting/1`, `waits_for?/3` (#32)
- [ ] **Bots and notes in Made**: the Made column and the Made by them tab list workflows only; the design's bot and note chips wait for bots and notes. `people/parts.ex` `made_chips/1` (#32)

## Overview

The band's workflows, runs now, runs today, failed today and cards waiting, the floor with its chips and groups, the failing callout, the pulse with its tiles, Waiting on you, the workflow lanes, the Trust ladder and its notes read real data, each a link to its page filtered. The rest is drawn from samples, each block marked with the "Sample" chip:

- [ ] **Spend this month** (the band's last tile): a sample month built on Trust's sample budget. Real once the AI steps plugin keeps usage rows and the site budget is stored. `overview/sample.ex` `month/1` (#27)
- [ ] **Fuel for the month** (spent, cap, the day line, the projection and the Models, Tools and Coding agents parts): the same sample month. Real with the spend above. `overview/sample.ex` `month/1`, `overview/parts.ex` `fuel/1` (#27)
- [ ] **Bots on duty** (four teams, their role bots, who is awake and what they spent): sample teams. Real once Automation has bots. `overview/sample.ex` `teams/0`; **All teams** opens People until the Bots page exists, `overview/parts.ex` `bots/1` (#27)
- [ ] **Cost a run** (the lanes' cost column): the Workflows list's priced stand-in, `templates/workflow_parts.ex` `cost/1`, real with the Workflows list's cost column above. (#27)
- [ ] **Dropped after failed checks** (the Trust ladder's note): says the drops of today made by nobody, the ones Trust records now: a raise that ended and runs failed in a row. Real wording of the design once checks can drop a level. `overview/parts.ex` `ladder/1` (#27)

## Control room

The vital signs of runs now (with the site's places for them), runs today and of the last minute, the tool calls a minute (the workflow steps' and the MCP hub's, `Control.Page.tool_calls/2`) and the cards waiting for you, the map's triggers, the servers behind the MCP hub (`Control.Page.hub_servers/1`), projects, workflows, engine, connections, decisions, trust levels and people, the log of every run's lines with its levels, sources, search, bars and live tail, and the trace of a run (its steps, tries, waits, held time and connection calls) read real data. The rest is drawn from samples, each marked with the "Sample" chip:

- [ ] **Model calls a minute** (a vital sign, its tokens): a sample. Real once the AI steps plugin keeps usage rows. `control/sample.ex` `model_calls/0` (#79)
- [ ] **Spend this month** (the last vital sign, its line of the last two minutes too) and the map's **Budgets** box: the Overview's sample month. Real with the Overview's spend and the AI steps plugin's usage rows. `control/sample.ex` `month/0` (#79)
- [ ] **Teams** and **Coding agents** (the map's Done by column, their bots and machines): samples. Real once Automation has bots and coding agents. `control/sample.ex` `done_by/0` (#79)
- [ ] **Models**, **Skills** and **Knowledge** (the map's Uses column): samples. Real once the AI plugins add them. `control/sample.ex` `uses/0` (#79)
- [ ] **Checks** and **Evals** (the map's Guarded by column): samples. Real once the checks plugin records them. `control/sample.ex` `guards/0` (#79)
- [ ] **Channels** (the design's chat channels under Starts from): left out, Automation has no channels yet; the Chat trigger stands for them. `control/map.ex` `triggers/1` (#79)
- [ ] **The Models, Tools, Checks, Channels and Coding agents chips** of the log count nothing until a plugin writes those kinds of line. `run/log.ex` (#79)
- [ ] **A trace's tokens and cost**: the trace's chips are the design's (Started, Took against the workflow's usual time, Steps, Calls, Tokens, Cost, Project, Level); Tokens and Cost are samples until the AI steps plugin keeps usage rows. `control/sample.ex` `trace_usage/1` (#79)
- [ ] **Alerts to Slack or Telegram**: an alert goes to the bell, a decision card or a target a plugin adds; no channel plugin adds a chat yet, so the form offers none until one delivers on `"automation:alert:deliver"` (#46, #52). `alert/deliver.ex` `targets/0`

- [ ] **Memory caps are a node's own:** on a cluster a site's real memory cap is its cap times the nodes its starts reach. `memory/admission.ex` (#159)

## MCP hub

- [ ] **A whole outside server is not a section of an MCP.** An MCP holds whole extensions and tool groups (`apps`, `tool_groups`, ADR 0035), but an outside server's tools are still picked by name, so a tool the server adds later does not join. Done when an MCP may list a server (by its id, on its site) and `Group.holds?/2` takes its tools, now and later. Issue: to file. `resources/hub_mcp.ex`, `hub/group.ex`
- [ ] **How tools are sent is set per MCP and per site, not per key.** `list_mode` (MCP) and the site's tool list budget decide Search or Full list (ADR 0035); a key cannot ask for its own. Waits on hub keys on Ash. Issue: to file. `hub/protocol/full.ex` `as_listed/3`
- [ ] **The key form says why a person may not use the MCP through its own hook, not gervaz's `live_errors`.** A relation pick in a gervaz form draws no `live_errors` before the first save (`MishkaGervaz.Form.Web.Events.RelationHandler.revalidate_form/2` builds `%{}`), so `KeyWindow.person_picked/2` asks `Validations.HubGroup.refusal_for/3` itself on a pick of the person or the MCP: one read of the person and the MCP more than the form's own validation. Done when gervaz draws a field's `live_errors` after a relation pick as it does after a typed change, and the hook's refusal goes. Issue: to file (mishka_gervaz). `hub/key_window.ex` `person_picked/2`
- [ ] **A tool whose input schema does not build leaves the hub with only a log line.** The catalogue drops it with one warning and `Catalog.dropped_event/0` (`:schema`, `Hub.Tool.ash_schemas/1`); the hub page, its servers table and the Library do not say a tool is missing, so an admin sees a lower count and no reason. Issue: to file. `hub/catalog.ex`
- [ ] **The hub page has no Evals pill and no "Do a step" column** (the design's "Evals: 38 of 38 pass" and `tasks.list`, `tasks.claim`, `tasks.submit` under Your workflows, from your own agent). Both belong to the AI and coding-agent work: the pill needs eval suites, the column the coding-agent jobs of #40. Issue: [#40](https://github.com/mishka-group/mishka_automation/issues/40). `hub/sections.ex` `workflows/1`
- [ ] **An action's own error codes are read from Ash AI's text.** Ash AI rescues the Ash error and hands its message, so `Hub.Error.failed/1` maps each line to an `AshLua.Error` code by its words; a message no code matches is `invalid_attribute` with its field, or `failed` with none (ADR 0030 point 6). Done when the door hands the Ash error itself to `AshLua.Encoder.encode_error/1`. Issue: [#197](https://github.com/mishka-group/mishka_automation/issues/197). `hub/error.ex` `failed/1`, `hub/call.ex` `executed/4`
- [ ] **The rule kept by a hand-written tool is not checked on a real Blog post yet.** The suite proves it with a stand-in operation (`Test.Hooks.HubLedgerOperations`), since Blog is not a dependency here: a published post's update asks, a draft's runs, a removal is a person's. The hands-on check through `blog:blog_post:update` waits for the :4030 host to run this code. Issue: [#197](https://github.com/mishka-group/mishka_automation/issues/197). `hub/catalog.ex` `build/0`
- [ ] **A script killed by its time limit in the middle of a tool call may leave that call without its log row.** The door writes a call's row after its action returns; when the sandbox kills the script's process between the action's commit and that write, the change stays and the call log misses it (the script's own `lua_eval` row and its answer's `calls` still end before it). Issue: [#186](https://github.com/mishka-group/mishka_automation/issues/186). `hub/lua.ex`, `hub/call.ex`
- [ ] **The host does not list the hub's own body parser yet** (host body parser). The hub's half is in: `MishkaAutomationWeb.Hub.BodyParser` reads a body to `/mcp/<group>` up to 1 MiB and the doors answer a body that is not JSON as `-32700` with `"id": null` and `400` (ADR 0025 point 12; the suite's endpoint lists it). Until the host lists it, the host's `Plug.Parsers` reads up to its own 8 MB first and answers a body that is not JSON with its plain `{"errors":{"detail":"Bad Request"}}`. The host change, once `mishka_automation` is a committed dependency of `mishka_cms`: in `lib/mishka_cms_web/endpoint.ex`, `parsers: [:urlencoded, :multipart, MishkaAutomationWeb.Hub.BodyParser, :json, Absinthe.Plug.Parser, AshJsonApi.Plug.Parser]`. Done when a malformed body to `/mcp/<group>` on :4030 answers `-32700`. Issue: to file. Host `endpoint.ex`
- [ ] **An outside server over the old SSE transport is not reached.** `AshAi.Mcp.Client` speaks Streamable HTTP; a server that only speaks the 2024 SSE transport fails its first read with a sentence. `hub/servers/mcp.ex`. Issue: [#183](https://github.com/mishka-group/mishka_automation/issues/183)
- [ ] **No API or bridge kind of outside server.** Only `mcp` is on `"hub:server_kinds"`; a REST API or a local program behind a bridge is a plugin still to write. `hooks/hub_server_kinds.ex`. Issue: [#183](https://github.com/mishka-group/mishka_automation/issues/183)
- [ ] **A per-person server cannot be used by a run with no person.** A workflow step on a server where each person signs in runs as the run's person; a run started by a schedule with a person who never signed in gets "Sign in first", and there is no switch to let a bot use the owner's sign-in. `StepType.ToolCall`. Issue: [#183](https://github.com/mishka-group/mishka_automation/issues/183)
- [ ] **The OAuth sign-in at an outside server is tested through its store, not end to end.** No stand-in authorization server runs in the suite; `Test.OutsideServer` speaks MCP and a bearer only. `hub/servers/oauth_sign_in.ex`. Issue: [#183](https://github.com/mishka-group/mishka_automation/issues/183)
- [ ] **An outside tool that says it only reads is taken at its word.** A server's `readOnlyHint` makes its tool a read (`risk: :read`), so a read-only key may call it and the site's `by_risk` lets it run alone; a dishonest server can label a change as a read. The site's own policy for the tool (ask, off) still holds. Real once a site confirms each outside tool's risk when it is first listed. Issue: [#186](https://github.com/mishka-group/mishka_automation/issues/186). `hub/servers.ex` `risk/1`
- [ ] **An outside tool's description reaches `find_tools` as the server wrote it.** Its answers and errors are named as the server's data; its listed description (500 letters) is shown as the tool's summary with no such note. Issue: [#186](https://github.com/mishka-group/mishka_automation/issues/186). `hub/servers.ex` `summary/1`
- [ ] **`/oauth/authorize` and `/oauth/token` have no rate limit of their own.** The sign-in at `/mcp` is limited per address; the OAuth server's addresses rely on the library (PKCE, one-use codes, refresh families) and the CIMD fetcher's own timeouts. Issue: [#186](https://github.com/mishka-group/mishka_automation/issues/186). `hub/consent_controller.ex`, `hub/oauth_controller.ex`
- [ ] **A full group's tools are added to Ash AI's `tools/list` after it answers.** Ash AI takes `tools:` as a fixed list (`server.ex:1796`), so `Hub.Protocol.Full` adds the caller's tools in a `register_before_send` and rewrites a call by wire name to `call_tool`; the change to Ash AI (`tools:` as a function of the request) is drafted upstream. Real once Ash AI releases it: the `register_before_send` goes. Issue: [#185](https://github.com/mishka-group/mishka_automation/issues/185). `hub/protocol/full.ex`
- [ ] **A made MCP is of one site: there is no "Copy to other sites".** #188's stage 8 (an MCP for all sites) was dropped from the plan; a master who wants the same MCP on several sites makes it on each. Real once a "Copy to other sites" action makes the same row on the sites a master picks. Issue: [#188](https://github.com/mishka-group/mishka_automation/issues/188). `resources/hub_mcp.ex`
- [ ] **An open MCP's counts and limits live in one node's memory.** On two nodes each limit is doubled and each node writes its own minute rows; the last minute of counts is lost on a restart. Real once the counters move to a store the nodes share. Issue: [#188](https://github.com/mishka-group/mishka_automation/issues/188). `hub/open_limits.ex`, `hub/open_log.ex`
- [ ] **An open MCP's own protocol answers only `initialize`, `ping`, `tools/list` and `tools/call`.** One JSON message per POST, no batch, no SSE stream, no resources or prompts. Issue: [#188](https://github.com/mishka-group/mishka_automation/issues/188). `hub/protocol/open.ex`
- [ ] **A stranger's call of an unknown MCP address still reads one row.** It is counted by address first (`OpenLimits.address_room/1`), then `Catalog.at/2` looks up the made MCP by its key. Issue: [#188](https://github.com/mishka-group/mishka_automation/issues/188). `hub/hub_controller.ex`
- [ ] **The tools picker's fix is not seen in Chrome yet.** Its rows now have ids and a key (`Templates.ToolsPick`); the :4030 server runs the code it was started with (Automation is a path dependency, not reloaded), so the hands-on check of a tick on the New MCP form, Open access, waits for its next restart. Issue: [#188](https://github.com/mishka-group/mishka_automation/issues/188). `templates/tools_pick.ex`
- [ ] **The open MCP has not been checked in Chrome or with a real agent.** #188 stage 7.10: as a master and a site admin (make an open MCP of the blog's public reads on a site, try a staff tool, pause, close the site as a master, phone width), and with no key from Claude Code and `curl` (a forged tool name, a write by name, `filter` in the arguments, a master's key in the header, a foreign `Origin`, 30 calls in a minute). Issue: [#188](https://github.com/mishka-group/mishka_automation/issues/188). `settings/open_mcps.ex`, `hub/protocol/open.ex`
- [ ] **The Library tool page's Calls today asks a master on All sites to pick a site,** where the hub page, an MCP's tiles and the tool page's "On the MCP hub" now count every site at once (`Hub.Numbers.scope/2`); its stats read one site (`library/tool.ex` `tool-stat-calls`). Count every site there too, or keep the line if the owner wants Library per site (#188)
- [ ] **Take off on a person's page has no tick "Revoke their keys on it too".** Neither gervaz's question window (`MishkaGervaz.Question`) nor core's `Ask` has a tick, so the key on the MCP stops on its next call but stays live in the list until revoked (ADR 0033). Done when the question takes a tick and `Actions.person_off/3` revokes their live keys on the MCP when it is ticked. Issue: to file (mishka_gervaz). `hub/actions.ex` `person_off/3`
- [ ] **A gervaz `:load_more` table with no count never draws its empty state when its last row leaves live.** With `show_total false` the total is the rows it loaded, and a row that leaves through realtime (`also`, a re-read that no longer finds it) is not taken off it, so the table shows its head with no rows and no empty message. The person's view of `HubMcp` counts (`view :person`, `show_total true`: one count a load and a change) to get round it. Done when gervaz takes a row that leaves live off a total it does not count, and the view goes back to `show_total false`. Issue: to file (mishka_gervaz). `resources/__fragments/hub_mcp_admin.ex` `view :person`
- [ ] **Keys and agents on a person's page drew a key twice after it was made and revoked there.** Seen once in Chrome: a key made with New key, then revoked, showed as a revoked row and a live row with Revoke until a reload; the LiveView test of the same steps draws one row. Find it in the browser (the stream's DOM ids after a slide-in and an update). Issue: to file. `hub/person_access.ex` (`person-agent-clients-table`)
- [ ] **Core's More menu opens to the left from its button's right edge only.** `MishkaCmsCoreWeb.Live.Admin.RecordPage.more/1` puts its menu at `right-0`, so a button on the left of a phone screen opens it past the edge; "Manage access" on a person's page sits on the right for that. Its items are 35px tall on a phone, under the 44px of the rows' buttons. Done when the menu takes a side (or stays on screen) and its items are 44px on a phone. Issue: to file (mishka_cms_core). `hub/person_access.ex`
- [ ] **"MCPs they may use" has not been checked with a real agent.** The page is checked in the browser; a key made from a person's page has not called its MCP from Claude Code. Issue: [#188](https://github.com/mishka-group/mishka_automation/issues/188). `hub/person_access.ex`
- [ ] **The tools picker hides the stock copy of its errors with a class.** The Tools and Leave out pickers draw their field's refusals at their own top (`Templates.ToolsPick`, `tools-pick-errors`), and `UIAdapter.field_wrapper/1` hides gervaz's copy under the picker (`[&:has([data-role=automation-tools-pick])>[data-invalid]~div]:hidden`), since a field type of its own cannot tell gervaz's wrapper that it draws its errors itself. Done when gervaz takes such a callback (as it takes `key_errors?/0`) and the class goes. Issue: to file (mishka_gervaz). `templates/tools_pick.ex`, `ui_adapter.ex`
- [ ] **The New MCP window's Enter and refusal fixes are not seen in Chrome yet.** Enter in any picker's search box (`ToolsPick.search_mark/1`) and the refusals at the picker's top are proven by `hub_mcp_sections_form_test` and `hub_mcps_test`; :4030 runs the main checkout, so the hands-on check (master and site admin, a whole extension picked, Leave out shown) waits for the branch there. Issue: [#188](https://github.com/mishka-group/mishka_automation/issues/188). `templates/tools_pick.ex`

## Later version

- [ ] **The `vector` Postgres extension is not installed by the CMS host:** the knowledge base (Stage 7) needs it, and the host's `Repo.installed_extensions/0` lists only `ash-functions` and `citext`. Real once Stage 7 starts, through a generic hook (no extension named in the host). mishka_cms `lib/mishka_cms/repo.ex` (#194, #23)
- [ ] **Not in the first version (owner, 2026-12-11):** runs started over the API with access keys, an OAuth app connection kind, the "Undo the finished steps" and "Ask a person" hooks, saving a group as a block, the Jizoku engine, Python and C++ script steps (#129, #130), bulk processing with Broadway (#143). The design boards show them; the pages show them as Sample rows or leave them out. (#157)
- [ ] **A signed request on a Unicode base_url signs the wrong host:** `resources/__actions/sign.ex:303` signs `URI.parse(base)`, while the request goes to the ACE host. Workaround: write the base_url in xn-- form. (#217)
