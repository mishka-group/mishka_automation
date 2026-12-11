# What is still a placeholder or a known gap

The admin pages follow the approved design (`develop/mishka_automation_design/site`). Where Automation does not store the data yet, a page shows a placeholder value. Every placeholder has a `# TODO:` in the code, and a line here. Delete the line when the page reads real data, with the placeholder and its `# TODO:`, in the same commit.

A known gap (something the builder or a page cannot do yet, written in a doc, the guide or a code comment) has a line here with its GitHub issue, in the Editor section or on its page. Delete the line and every mention of the gap in the same commit that fixes it. Done work is never kept here as a ticked line.

Find the placeholders in code with:

```bash
grep -rn "# TODO" lib
```

## Workflows list

- [ ] **Cost column:** the cost of a run, priced from the live version's steps. Real once runs record what their models and tools cost. `templates/workflow_parts.ex` `cost/1`
- [ ] **Evals button** ("Evals: x of y pass"): counts sample eval cases. Real once eval suites exist. `workflow/sample.ex` `evals/1`; its link goes to the failing workflows until the suites page exists, `live/admin/dashboard/workflows/index.ex` `evals_path`
- [ ] **Change the budget** (selection bar): opens nothing real yet. Needs a form that sets the budget of many workflows, once budgets are stored. `live/admin/dashboard/workflows/index.ex`

## One workflow

- [ ] **Skip runs while a connection fails** (the failing banner's "the next one is skipped until the connection works"): the banner names the refused connection, but no start is skipped yet. Waits for the design to say how many refused calls make a connection failing, what makes it work again, and whether a skipped start is kept as a run (FRICTION 2026-12-11). `workflow/page.ex` `failing_text/1`

### Overview

- [ ] **Step kinds** "AI step", "Coding agent", "Check": stand-ins read from the step's id. Real once those step types exist; then re-seed. `workflow/sample.ex` (stand-in kinds, `kind_does`)
- [ ] **Prompt of an AI step.** Needs AI steps. `workflow/sample.ex` `prompt`
- [ ] **Cost a run** tile and step costs. Needs runs and step runs that record their spend. `workflow/sample.ex` `run_cost`, `step_cost`, `cost_of`
- [ ] **Budget this month** ("$x of $y"). Needs stored budgets and recorded spend. `workflow/sample.ex` `budget`
- [ ] **What it uses:**
  - [ ] **Skills:** linked to the Settings page until a Skill page exists. `workflow/sample.ex` `skills`
  - [ ] **Models:** from the AI step's settings. `workflow/sample.ex` `models`
  - [ ] **Knowledge:** linked to the Projects page until a Knowledge page exists. `workflow/sample.ex` `knowledge`
- [ ] **Proof** (eval cases, checks on steps). Needs eval suites and recorded checks. `workflow/sample.ex` `suite`, `step_checks`

### Trust and budget tab

- [ ] **Budget rows** and its **Change** button. Needs stored budgets and their form. `workflow/sample.ex` `budget_rows`, `budget_path`

### Checks and evals tab

- [ ] **Checks on each step**, what happens when one fails, and the pass rate. Needs recorded checks. `workflow/sample.ex` `step_checks`
- [ ] **Eval suite**, its last result, **Run it now** and **Open the suite**. Needs eval suites and their page. `workflow/sample.ex` `suite`, `suite_path`; `workflow/tabs/checks.ex`

### Versions tab

- [ ] **Evals pill** on each version. Needs eval results kept per version. `workflow/sample.ex` `version_evals`

### Draft checklist

- [ ] **Budget, eval cases and checks** items of a draft with an AI step. Needs budgets, eval suites and checks. Move them into `MishkaAutomation.Workflow.ToDo` then. `workflow/sample.ex` `draft_items`

## Editor

- [ ] **Assistant tab, "Find one among the extensions":** hidden for now. The builder draws the link only when it is given an `install_path`, and nothing gives one yet. Real once an AI assistant extension and a page to pick one exist: pass that page and the permission that shows it. mishka_cms_builder `live/kind_assistant.ex` `empty/1`, `live/kind_chrome.ex` (#92 m9) Shown to users as "No assistant is connected" (the guide says so in section 9). Issue #19.
- [ ] **A chat message start reads "By hand"** (the Library tile's tooltip and the trigger card's subtitle): no chat trigger type is registered, so `Design.trigger_text` falls back to "By hand" and no workflow starts from a chat message. The Audit now warns "No installed trigger type runs this start: it will not fire." Real once the channels plugin registers its chat trigger type (the same work as "A chat message" under Settings). `design.ex` `trigger_text/1`, `triggers/words.ex` (#46)
- [ ] **A hand-made event of an extension has no field list or label of its own:** the picker reads every event from the compiled code (`MishkaInstaller.Event.Discovery`) and the core notifier's resource events (`Hooks.ResourceEvents`), so an event fired with a plain map (`blog:post:published`, the File seller's `order:paid`) shows words read from its key and no fields under "Only when" or Publish's `input.*` check, unless its extension describes it on `automation:trigger_events`. Real once the installer's catalog (mishka-group/mishka_installer#130) and the core's declared events (mishka-group/mishka_cms_core#182) ship; then `Hooks.ResourceEvents` goes too, and `Triggers.Taps` moves to the installer's own taps (mishka-group/mishka_installer#131). `triggers/events.ex`, `hooks/resource_events.ex`, `triggers/taps.ex` (#144; the File seller's part mishka-group/mishka_file_seller#83)
- [ ] **A CMS event trigger cannot answer the code that fired it:** every event trigger runs in the background, and a `before_*` event is not offered at all. "Answer the caller" (a `delivery` option, a sync tap with a timeout and a fallback, an "Answer" step) runs only an in-memory workflow, and no in-memory run mode exists yet. Real once in-memory runs ship (#142). `triggers/events.ex` `options/2`, `triggers/taps.ex` (#146)
- [ ] **A call to the site's own address starts a new chain:** a run's origin does not cross HTTP, so a "Call a web address" step that calls the site's own webhook or API starts a new chain at depth 0 and the loop guard does not stop it (the per-minute limit slows it). Needs a signed origin header for the webhook trigger, and an Audit warning when a "Call a web address" step's address is the site's own host. `engine/origin.ex`, `step_type/http.ex`, `workflow/definition.ex` `trigger_loops/1` (#147)
- [ ] **A hop refused for depth is not on the Triggers page:** the tap refuses it before any trigger is read (no query), so no skipped signal is stored; the `loop_stopped` telemetry event and a warning line say it. Needs a cheap way to name the listening triggers in the tap, or a site-level line on the Triggers page. `triggers/taps.ex` `deep_enough/4` (#147)
- [ ] **A "joins here" chip cannot jump to its start:** the builder's mark chip is words only. Needs a target on a mark in the builder; Automation then passes it. `builder/document.ex` `marks/2` (mishka_cms_builder#72)
- [ ] **Guide screenshots:** the Lua autocomplete popup, the result of Tidy up and Hide the latest run are not photographed. `docs/artifacts/workflow-builder-guide/index.html` (#138)
- [ ] **Guide screenshots after script languages:** `group-done-when-lua.webp` and `dialog-loop-lua.webp` still show the old words "A Lua expression" and "this Lua expression is true", and no picture shows the Written in select of a site with Elixir on. `docs/artifacts/workflow-builder-guide/index.html` (#127)
- [ ] **Guide screenshots of three step types:** Change the data, Send an email and Use a CMS tool have text and no picture. `docs/artifacts/workflow-builder-guide/index.html` (#156)
- [ ] **Code box per script language:** the code box of a condition, a loop and a Done when highlights and completes Lua whatever its Written in says (`extra %{code: "lua"}` is fixed when the form compiles), and its help lists Lua's names. `builder/add_pipe.ex`, `builder/pipe_setup.ex`, `builder/group_setup.ex` (#127)
- [ ] **A step that starts another workflow (`flow.subflow`):** not built. It needs a parent link on the run (a new attribute, made with `mix ash.codegen`), a wake of the parent's step when the child run ends (the timer wait cannot carry the child's id), the chain depth (`Engine.Origin`) and a link both ways on the run pages. Until then a "Send a signal" step starts another workflow without waiting for it. `step_type/`, `engine/walk.ex`, `resources/run.ex` (#12, #156)
- [ ] **Elixir script step:** a script step in Elixir runs the same interpreter on a restricted node of its own (no database credentials, no secrets, reached with `:erpc`); not built until stage 1 is measured and the owner says the node is wanted. `elixir_script.ex` (#128)

## Runs list and one run

- [ ] **Cost** of a run and of each step. Needs recorded spend. `workflow/sample.ex` `run_cost`, `step_costs`
- [ ] **Cost tab** of a step: model calls, tokens, tool calls, spend. `workflow/sample.ex` `spent`
- [ ] **Budget for this run** in Facts. Needs a per-run cap and recorded spend. `workflow/sample.ex` `run_budget`
- [ ] **What it read** link: goes to the Projects page until knowledge exists. `live/admin/dashboard/runs/show.ex` `read_link`

## Templates

- [ ] **Usual cost** of a template. Needs recorded run costs of the workflows made from it. `workflow/sample.ex` `usual_cost`
- [ ] **Daily digest reads a tool no extension declares:** its default tool `blog:blog_post:read` is a missing tool (Blog declares writes only on `agent:operations`), so the person names one under "More options" until an extension declares a read. `template/daily_digest.ex` (#156)
- [ ] **Describe what you want:** opens Start empty until the assistant exists. `hooks/templates_page.ex`

## Decisions

- [ ] **Card chips, evidence and risk**: the sample runs carry them in their input under `"card"` (with the title, subject, body and "Look at it" their steps leave empty; an Approval or Question step says those in its Setup, filled from the run). Real once AI steps write them as their output. `decisions/card.ex` `from_input/1`
- [ ] **Open the coding job:** drawn only when a card keeps a `job_path`, and no card does. Real once Automation has coding agents and their jobs. `decisions/parts.ex` `coding_job_path/1`
- [ ] **Keep this as a lesson** (reject and changes windows): kept as `"lesson"` on the answer, and the answered sentence says so. Real once Checks and learning proposes lessons from it. `decisions/reject_form.ex`, `decisions/changes_form.ex`, `resources/__changes/keep_answer.ex` `then_text/2`
- [ ] **Chat** as a place to send and answer cards (rules window, give window's "and in their chat"): not offered. Real once Automation has a chat channel. `decisions/rules_form.ex`, `decisions/give_form.ex`

## Trust and budgets

The ladder's workflow counts, the requests to go up with their gate, Raise, Refuse (each with Undo) and the ledger read real data. The rest of the page is drawn from samples, each block marked with the "Sample" chip and its days counted from today:

- [ ] **Bots on each level** (the ladder's second count): sample counts. Real once Automation has bots. `trust/sample.ex` `bots/0`
- [ ] **The row after a failed check** (What each level may do): a sample that counts and holds nothing. Real once checks record their verdicts. `trust/rules.ex` `failed/0`
- [ ] **Never allowed's refusals in the samples**: the sample site's four rules (`deploy.*`, `billing.refund`, `users.delete`, `shell.*`, `dev/sample_workflows.ex` `block_rules/0`) name step types and tools no installed extension has, so they show "no refusals yet". A refusal appears once a step type or tool with one of those keys exists and a sample workflow uses it. `dev/samples.ex`
- [ ] **This month** (the site's spend, cap, forecast and the 30 days): sample numbers. Real once the AI steps plugin keeps usage rows and the site budget lives in its settings. `trust/sample.ex` `month/0`
- [ ] **Budgets** (the rows per workflow, person, team and model, and their drawers): sample rows. Real once budgets are stored and checked before every model call. `trust/sample.ex` `budgets/0`
- [ ] **Today** (spend by the hour and who spent it): sample numbers. Real with the usage rows. `trust/sample.ex` `today/0`
- [ ] **By model** (spend by model and its drawer): sample numbers. Real with the usage rows and the providers' prices. `trust/sample.ex` `models/0`
- [ ] **New budget**: a toast that opens the site's limits. Real once the budget form exists. `live/admin/dashboard/trust/index.ex` `handle_event("budget", ...)`
- [ ] **Coding agents** (the link under By model): opens Settings, Models and providers. Real once Automation has a Coding agents page. `trust/parts.ex`
- [ ] **The raise's confirm** leaves out the design's "It also drops by itself when a check fails three times in a row.": checks run on the AI side and are not recorded, so nothing drops a level for them yet. Say it once failed checks are recorded and drop the level. `live/admin/dashboard/trust/index.ex` `handle_event("raise", ...)`

## Settings

- [ ] **Model providers and their models** (Models and providers part, the Provider page, Add a provider): four sample providers with their models, addresses and keys. Real once the AI plugin offers its providers on an `automation:models` event. `settings/sample.ex` `providers/0`
- [ ] **Which model does which job** (model, effort, fallback, calls today): sample jobs, saved per site as a stand-in. Real once the AI plugin reads a step's job from them. `settings/sample.ex` `jobs/0`, `settings/stand_ins.ex` `jobs/1`, `save_jobs/3`
- [ ] **Model facts** (conformance test, prompt cache hits, refusals this week) and the Provider page's spend, calls, refusals and cache tiles and its Jobs that use it: sample numbers, each marked with the "Sample" chip. Real once the AI plugin keeps usage rows. `settings/sample.ex` `model_facts/0`
- [ ] **Coding agent machines** ("1 machine is connected, 1 is idle"): a sample count. Real once the coding agents plugin pairs machines. `settings/sample.ex` `machines/0`
- [ ] **A chat message** (the Triggers part's sixth kind and its drawer): a stand-in card with 0 workflows. Real once the channels plugin registers its chat trigger type (#46). `triggers/words.ex` `kinds/0`
- [ ] **Chat channels** (the part, its menu count): sample platforms. Real once the channels plugin offers them on an `automation:channels` event. `settings/sample.ex` `channels/0`
- [ ] **Plugins still to come** (the rows with the Sample chip: AI, checks, channels and the rest): samples a site can switch, so the switch is ready when the package ships. Drop each one once its package registers on an automation event. `settings/sample.ex` `plugins/0`
- [ ] **Hooks still to come** (pipeline rows with the Sample chip): the level gate is the engine's own act now (`automation.level_gate`, `engine/hooks.ex`). Left: the AI plugin's (budget gate, prompt, cost, fallback model) and the knowledge plugin's (notes, memory) come with the AI steps; running the checks, telling a channel, undoing the finished steps and asking a person when a step fails are not AI, but each needs a plugin the design does not spell out yet (check verdicts, a channel's sending, a way back for every step, the card a failure opens). Drop each one once its plugin registers on the step events. `settings/sample.ex` `hooks/0`
- [ ] **Owners, access keys and bots** (Who may use it counts): one owner, sample key and bot counts. Real once core says who owns a site and Automation issues keys and keeps bots. `settings/roles.ex`
- [ ] **What a connection is for** (the Kind column of the connections list: Model provider, Chat channel, OAuth app, Webhook secret, HTTP key): read from the sample providers and channels by the connection's name. Real once the AI and channels plugins say which connections they sign in with. `settings/connection_cells.ex` `service/1`
- [ ] **Test it** (Provider page): says what a test would do. Real once the AI plugin can test a provider. The Connection page's Test it is real: it asks the connection's address and keeps the result as a call. `live/admin/dashboard/settings/provider.ex`
- [ ] **Add a model** (Provider page): a toast only. Real once the AI plugin adds a model after its conformance test. `live/admin/dashboard/settings/provider.ex`
- [ ] **A model switched off, and what a model can do** (Provider page, Models tab and its drawer): the switch is saved per site as a stand-in no step reads yet; the "What it can do" chips are fixed words. Real once the AI plugin skips a model that is off and lists each model's abilities. `settings/stand_ins.ex` `set_model/5`, `live/admin/dashboard/settings/provider.ex` `model_can/0`
- [ ] **Use it for a job** (Provider page, a model's row and drawer): opens the Models and providers part, where the job table changes a job's model. The design's own window (pick a job as cards, then its effort) comes with the AI plugin's jobs. `live/admin/dashboard/settings/provider.ex`
- [ ] **A provider's limits and a plugin's own settings**: saved per site as stand-ins nothing reads yet, except the Autonomy levels plugin's (runs, runs in a row and drop), which `Workflow.Trust.rule/1` reads. Real once the AI plugin and each other plugin read theirs. `settings/stand_ins.ex` `save_provider_limits/4`, `save_plugin_settings/4`
- [ ] **Revisit, owner's choice for now:** the Limits part keeps two rows the design does not show ("Starts in one workflow", "Count time waiting for a person"), because the engine obeys both; and "A chat message" stays among the trigger kinds while the `:chat` feature is off, as the design shows it, although Settings hides a part that is off. Decide both when the channels plugin and the design's limits are settled. `settings/site_limits.ex`, `triggers/words.ex` `kinds/0`
- [ ] **Limit rows with no reader yet** (rounds in an agent step, fix rounds, eval results and removed cases, hub calls a minute): saved and checked, not yet obeyed. Real once the AI plugin, the checks plugin and the MCP hub read them. `settings/site_limits.ex`

## Library

- [ ] **How one step is put together** (the AI step and its five parts): a sample step. Real once AI steps exist and the Library draws one of the site's. `library/sample.ex` `anatomy/0`, `library/parts.ex` `anatomy/1`
- [ ] **Skills** (the cards, their categories, loads and New skill): eleven sample skills; New skill and a card say so in a toast. Real once the skills plugin lists the site's skill folders and how often each loads. `library/sample.ex` `skills/0`, `categories/0`, `live/admin/dashboard/library/index.ex`
- [ ] **Evals button** ("Evals: x of y pass"): a sample count; pressing it says so. Real once eval suites exist. `library/sample.ex` `evals/0`, `live/admin/dashboard/library/index.ex`
- [ ] **How much a tool is used** (Used by and Calls today columns, the tool page's four numbers, its 24-hour bars, Calls and Used by tabs): sample numbers by the tool's name, each block marked with the "Sample" chip. They follow the tool's default (Never: no calls, the old ones counted as refused) and a site with no workflow reads zeros. Real once AI steps, bots, the MCP hub and the "Use a CMS tool" step (`cms.tool_call`, which calls tools today) keep a call log. `library/sample.ex` `tool_use/3`, `tool_calls/3`, `tool_used_by/3`
- [ ] **One thing, used three ways** (the tool page's hub group): a sample group by its name. Real once the MCP hub groups the tools. Its third row's Open the hub is a toast until the hub has a page. `library/sample.ex` `hub_group/1`, `live/admin/dashboard/library/tool.ex` `handle_event("hub", ...)`
- [ ] **Kept safe by the hub** (tool page, Policy tab): titled "Kept safe" and lists only what holds today (the permission a caller needs, the change kept as a setting, whether the tool is locked). Real once the MCP hub enforces the rest: it asks why when a default is loosened, writes each change to the activity log, lets a master lock a tool for all sites in Settings and gives each call an idempotency key. Then the panel takes the design's title and rows. `live/admin/dashboard/library/tool.ex` `policy/1`
- [ ] **Try it** (tool page): a toast only. Real once the MCP hub can call a tool once, as a dry run or for real. `live/admin/dashboard/library/tool.ex`
- [ ] **Connect a tool server**: a toast only. Real once the MCP hub connects outside servers. `live/admin/dashboard/library/index.ex`

## People

The people, their roles, what they made, the runs they started, the cards they answered and the cards waiting for them, their level changes and versions, what they may do, Give access, a role's Edit, Remove from Automation and Give the roles back (each with Undo) read and write real data. The rest is drawn from samples, each block marked with the "Sample" chip:

- [ ] **Spend and budgets** (the Spend column, the person's Spend tile and Usage this month with its days, the steps on their own agent): sample numbers made from the person's id and their real runs. Real once the AI steps plugin keeps usage rows and budgets are stored per person. `people/sample.ex` `spend/1`, `usage/1`
- [ ] **Change the budget**: a toast that opens the site's limits. Real once the budget form exists. `live/admin/dashboard/people/show.ex` `handle_event("budget", ...)`
- [ ] **Bots as accounts** (the top number, "Bots act as accounts", "Bots they answer for"): sample bots whose owners are the table's people in turn. Real once Automation has bots with an owner. `people/sample.ex` `bot_count/0`, `bots/1`, `bots_of/2`
- [ ] **Own agent**: a sample paired machine. Real once the coding agents plugin pairs machines with a person. `people/sample.ex` `agent/1`
- [ ] **Bots and notes in Made**: the Made column and the Made by them tab list workflows only; the design's bot and note chips wait for bots and notes. `people/parts.ex` `made_chips/1`

## Overview

The band's workflows, runs now, runs today, failed today and cards waiting, the floor with its chips and groups, the failing callout, the pulse with its tiles, Waiting on you, the workflow lanes, the Trust ladder and its notes read real data, each a link to its page filtered. The rest is drawn from samples, each block marked with the "Sample" chip:

- [ ] **Spend this month** (the band's last tile): a sample month built on Trust's sample budget. Real once the AI steps plugin keeps usage rows and the site budget is stored. `overview/sample.ex` `month/1`
- [ ] **Fuel for the month** (spent, cap, the day line, the projection and the Models, Tools and Coding agents parts): the same sample month. Real with the spend above. `overview/sample.ex` `month/1`, `overview/parts.ex` `fuel/1`
- [ ] **Bots on duty** (four teams, their role bots, who is awake and what they spent): sample teams. Real once Automation has bots. `overview/sample.ex` `teams/0`; **All teams** opens People until the Bots page exists, `overview/parts.ex` `bots/1`
- [ ] **Cost a run** (the lanes' cost column): the Workflows list's priced stand-in, `templates/workflow_parts.ex` `cost/1`, real with the Workflows list's cost column above.
- [ ] **Dropped after failed checks** (the Trust ladder's note): says the drops of today made by nobody, the ones Trust records now: a raise that ended and runs failed in a row. Real wording of the design once checks can drop a level. `overview/parts.ex` `ladder/1`

## Control room

The vital signs of runs now (with the site's places for them), runs today and of the last minute, and the cards waiting for you, the map's triggers, projects, workflows, engine, connections, decisions, trust levels and people, the log of every run's lines with its levels, sources, search, bars and live tail, and the trace of a run (its steps, tries, waits, held time and connection calls) read real data. The rest is drawn from samples, each marked with the "Sample" chip:

- [ ] **Model calls a minute** and **Tool calls a minute** (two vital signs, their tokens and slow calls): samples. Real once the AI steps plugin keeps usage rows and the MCP hub records its calls. `control/sample.ex` `model_calls/0`, `tool_calls/0`
- [ ] **Spend this month** (the last vital sign, its line of the last two minutes too) and the map's **Budgets** box: the Overview's sample month. Real with the Overview's spend and the AI steps plugin's usage rows. `control/sample.ex` `month/0`
- [ ] **Teams** and **Coding agents** (the map's Done by column, their bots and machines): samples. Real once Automation has bots and coding agents. `control/sample.ex` `done_by/0`
- [ ] **Models**, **MCP hub**, **Skills** and **Knowledge** (the map's Uses column): samples. Real once the AI plugins add them. `control/sample.ex` `uses/0`
- [ ] **Checks** and **Evals** (the map's Guarded by column): samples. Real once the checks plugin records them. `control/sample.ex` `guards/0`
- [ ] **Channels** (the design's chat channels under Starts from): left out, Automation has no channels yet; the Chat trigger stands for them. `control/map.ex` `triggers/1`
- [ ] **The Models, Tools, Checks, Channels and Coding agents chips** of the log count nothing until a plugin writes those kinds of line. `run/log.ex`
- [ ] **A trace's tokens and cost**: the trace's chips are the design's (Started, Took against the workflow's usual time, Steps, Calls, Tokens, Cost, Project, Level); Tokens and Cost are samples until the AI steps plugin keeps usage rows. `control/sample.ex` `trace_usage/1`
- [ ] **Alerts to Slack, Telegram or a decision card**: an alert tells its people only in their bell. More channels once Automation has its channels (a plugin point for where an alert goes); the alert form leaves out the design's "Slack #ops", "Telegram" and "A decision card". `alert/watch.ex` `tell/3`, `resources/alert.ex`


## Later version

- [ ] **Not in the first version (owner, 2026-12-11):** runs started over the API with access keys, an OAuth app connection kind, the "Undo the finished steps" and "Ask a person" hooks, saving a group as a block, a master lock of a tool for all sites, the Jizoku engine, Python and C++ script steps (#129, #130), bulk processing with Broadway (#143). The design boards show them; the pages show them as Sample rows or leave them out. (#157)
