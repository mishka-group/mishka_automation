# What is still a placeholder or a known gap

The admin pages follow the approved design (`develop/mishka_automation_design/site`). Where Automation does not store the data yet, a page shows a placeholder value. Every placeholder has a `# TODO:` in the code, and a line here. Tick the line when the page reads real data, and delete the placeholder and its `# TODO:` in the same commit.

A known gap (something the builder or a page cannot do yet, written in a doc, the guide or a code comment) has a line here with its GitHub issue, in the Editor section or on its page. Tick the line and delete every mention of the gap, in the same PR that fixes it.

Find the placeholders in code with:

```bash
grep -rn "# TODO" lib
```

## Workflows list

- [ ] **Cost column:** the cost of a run, priced from the live version's steps. Real once runs record what their models and tools cost. `templates/workflow_parts.ex` `cost/1`
- [ ] **Evals button** ("Evals: x of y pass"): counts sample eval cases. Real once eval suites exist. `workflow/sample.ex` `evals/1`; its link goes to the failing workflows until the suites page exists, `live/admin/dashboard/workflows/index.ex` `evals_path`
- [ ] **Change the budget** (selection bar): opens nothing real yet. Needs a form that sets the budget of many workflows, once budgets are stored. `live/admin/dashboard/workflows/index.ex`

## One workflow

### Overview

- [ ] **Step kinds** "AI step", "Coding agent", "Check": stand-ins read from the step's id. Real once those step types exist; then re-seed. `workflow/sample.ex` (stand-in kinds, `kind_does`)
- [ ] **Prompt of an AI step.** Needs AI steps. `workflow/sample.ex` `prompt`
- [ ] **Cost a run** tile and step costs. Needs runs and step runs that record their spend. `workflow/sample.ex` `run_cost`, `step_cost`, `cost_of`
- [ ] **Budget this month** ("$x of $y"). Needs stored budgets and recorded spend. `workflow/sample.ex` `budget`
- [ ] **What it uses:**
  - [ ] **Tools:** the tool each step calls, linked to its Tool page. Stays a sample: no step calls a Library tool yet. None of the 11 step types (`http`, `health_check`, `delay`, `condition`, `approval`, `question`, `fan_out`, `for_each`, `join`, `caught`, `recover`) names an `agent:operations` operation, and no installed extension adds a step type on `automation:step_types`. Real once a tool step records the operation it calls. `workflow/sample.ex` `tools`
  - [ ] **Skills:** linked to the Settings page until a Skill page exists. `workflow/sample.ex` `skills`
  - [ ] **Models:** from the AI step's settings. `workflow/sample.ex` `models`
  - [ ] **Knowledge:** linked to the Projects page until a Knowledge page exists. `workflow/sample.ex` `knowledge`
- [ ] **Proof** (eval cases, checks on steps). Needs eval suites and recorded checks. `workflow/sample.ex` `suite`, `step_checks`

### Trust and budget tab

- [ ] **Budget rows** and its **Change** button. Needs stored budgets and their form. `workflow/sample.ex` `budget_rows`, `budget_path`
- [x] **Evidence for the next level** (runs at this level, failed checks in the last 7 days). Needs recorded level changes and checks. `workflow/sample.ex` `evidence`
- [x] **Ask to go up:** only shows the evidence in a toast. Needs level requests sent to a person who may raise it. `live/admin/dashboard/workflows/show.ex`
- [x] **Level history** "Approved by … after N clean runs". Needs a raise-the-level action. `workflow/tabs/trust.ex`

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
- [ ] **The CMS event picker offers four hardcoded events, and only those start workflows:** "Which event" lists `@core` (Blog post published and comment created, Document version published, Media uploaded) on every site, whether the extension is installed or not; listeners are compiled for those four only, so an event an extension adds on `automation:trigger_events` is shown but never fires. Blog "published" hears the Publish button only (not a create or update saved as published, nor the scheduled worker: `blog:post:published`); no File seller event is offered; a nested record in a plain-map payload (`%{order: %Order{}}`) arrives as nil; a plain-map event has no `event_id`, so no dedupe; the picker has no field list for "Only when" and `input.*`; `:listening` queues a job when the site switch is off or the workflow is paused. Real once the installer's event catalog (extensions declare their events at compile time, `Catalog.all/0`) and taps (a runtime subscription for each event an active trigger listens to, kept by `SyncTriggers`) ship, with the listened-sites set in memory; then `@core` and `Triggers.Listeners` go. The installer's `Event.Discovery` (mishka-group/mishka_installer#132) now lists the events found in the compiled code; Automation uses it only in `plugin_points_test.exs` until the core gives its generated `<app>:<resource>:after_<action>` names through it (mishka-group/mishka_cms_core#182), after which Publish can warn on a trigger event nothing fires. A second trigger mode, "Answer the caller" (a `:sync` tap with a timeout and fallback, in-memory workflows only), is its own issue. `triggers/events.ex` `@core`, `triggers/listeners.ex`, `resources/trigger.ex` `:listening` (#144 and #146; the File seller's part mishka-group/mishka_file_seller#83)
- [ ] **A workflow's `inputs` have no form:** the shape of a run's start values is set only in the Code view or by a template; the sandbox dialog and Run now show one field named `input` when it has none. Needs a form on the Workflow tab. `builder/preview.ex` `defaults/1`, `workflow/draft.ex` (#132)
- [ ] **Fan out, For each and Join overlap the group options** (Together, For each item, Done when) in the Library: the same compiled steps, with nothing saying which to use. Needs the owner's decision (#133)
- [ ] **A sandbox try answers a person's step itself** with its first outcome (an approval is always approved) unless the step has "Answer with my outcome". Needs the owner's decision. `engine/sandbox.ex` (#134)
- [ ] **The canvas flows top to bottom:** Tidy up and the pipe routes assume it. Left to right needs the owner's decision. `builder/workflow_kind.ex` `direction(:down)` (#135)
- [ ] **A "joins here" chip cannot jump to its start:** the builder's mark chip is words only. Needs a target on a mark in the builder; Automation then passes it. `builder/document.ex` `marks/2` (mishka_cms_builder#72)
- [ ] **Webhook Verify in the builder's Inspector shows `hmac_sha256`, `address` and `none`:** the Triggers page shows words for the same choices. `workflow/trigger.ex` `Webhook`, `triggers/trigger_form.ex` `verify_options/1` (#136)
- [ ] **Run page names of steps a group made** ("Check twice: start together", "Check twice: A Lua expression", a loop's "Score again"): compiled names the builder never shows; only the kind column reads in words now. `workflow/parts.ex` `made_step/4` (#137)
- [ ] **Guide screenshots:** the Lua autocomplete popup, the result of Tidy up and Hide the latest run are not photographed. `docs/artifacts/workflow-builder-guide/index.html` (#138)

## Runs list and one run

- [ ] **Cost** of a run and of each step. Needs recorded spend. `workflow/sample.ex` `run_cost`, `step_costs`
- [ ] **Cost tab** of a step: model calls, tokens, tool calls, spend. `workflow/sample.ex` `spent`
- [ ] **Budget for this run** in Facts. Needs a per-run cap and recorded spend. `workflow/sample.ex` `run_budget`
- [ ] **What it read** link: goes to the Projects page until knowledge exists. `live/admin/dashboard/runs/show.ex` `read_link`

## Templates

- [ ] **Usual cost** of a template. Needs recorded run costs of the workflows made from it. `workflow/sample.ex` `usual_cost`
- [ ] **Describe what you want:** opens Start empty until the assistant exists. `hooks/templates_page.ex`

## Decisions

- [ ] **Card words** (title, subject, body, chips, "Look at it" text or code, proof): the sample runs carry them in their input under `"card"`. Real once AI steps write them as their output. `decisions/card.ex` `from_input/1`
- [x] **Card kind** (Outside action, Public change, Risky action): read from what the steps after the card do, their step types' effect and risk class made stricter by the step itself (`trust/gate.ex` `facts/2`); the samples' stand-in conditions say it as the step's own `effect` (`dev/sample_workflows.ex` `noted/2`). `decisions/card.ex`
- [ ] **Open the coding job:** drawn only when a card keeps a `job_path`, and no card does. Real once Automation has coding agents and their jobs. `decisions/parts.ex` `coding_job_path/1`
- [x] **Who answers what:** opens People, where each person's roles and "May answer decision cards of this project" say who gets which card. `routes.ex` `people_path/1`
- [ ] **Keep this as a lesson** (reject and changes windows): kept as `"lesson"` on the answer, and the answered sentence says so. Real once Checks and learning proposes lessons from it. `decisions/reject_form.ex`, `decisions/changes_form.ex`, `resources/__changes/keep_answer.ex` `then_text/2`
- [x] **"Tired of this card?"** names 20 runs in a row. Real once a workflow asks for a higher level by its record. `live/admin/dashboard/decisions/index.ex` `trust_streak/0`
- [ ] **Chat** as a place to send and answer cards (rules window, give window's "and in their chat"): not offered. Real once Automation has a chat channel. `decisions/rules_form.ex`, `decisions/give_form.ex`

## Trust and budgets

The ladder's workflow counts, the requests to go up with their gate, Raise, Refuse (each with Undo) and the ledger read real data. The rest of the page is drawn from samples, each block marked with the "Sample" chip and its days counted from today:

- [ ] **Bots on each level** (the ladder's second count): sample counts. Real once Automation has bots. `trust/sample.ex` `bots/0`
- [x] **What each level may do** (the kinds of step by level, their calls this month and their drawers): the engine's level gate rule (`trust/gate.ex` `cells/1`), the installed step types and tools of each kind, and this month's step runs the gate met, in one aggregate (`trust/rules.ex` `kinds/2`). The row after a failed check stays a sample until checks record their verdicts. `trust/rules.ex`
- [x] **Risk classes** (the chips under the matrix, their drawers, "asked N times"): the classes the plugins bring (`risk_class.ex`, event `automation:risk_classes`; a tool's class through `automation:tool_risks`), each with this month's cards that asked about a step of it, counted from the card's own `risk_class` in one aggregate (`trust/rules.ex` `risks/2`). `trust/rules.ex`
- [x] **Never allowed** (the blocked rules, their refusals and last hits): the site's blocklist (`resources/block_rule.ex`, a gervaz form for a site admin and a master), checked by the engine before every step (`engine/walk.ex`, refusals kept on the step run), counted and listed on the page (`trust/rules.ex` `blocked/2`, `last_hits/1`). `trust/rules.ex`
- [ ] **Never allowed's refusals in the samples**: the sample site's four rules (`deploy.*`, `billing.refund`, `users.delete`, `shell.*`, `dev/sample_workflows.ex` `block_rules/0`) name step types and tools no installed extension has, so they show "no refusals yet". A refusal appears once a step type or tool with one of those keys exists and a sample workflow uses it. `dev/samples.ex`
- [ ] **This month** (the site's spend, cap, forecast and the 30 days): sample numbers. Real once the AI steps plugin keeps usage rows and the site budget lives in its settings. `trust/sample.ex` `month/0`
- [ ] **Budgets** (the rows per workflow, person, team and model, and their drawers): sample rows. Real once budgets are stored and checked before every model call. `trust/sample.ex` `budgets/0`
- [ ] **Today** (spend by the hour and who spent it): sample numbers. Real with the usage rows. `trust/sample.ex` `today/0`
- [ ] **By model** (spend by model and its drawer): sample numbers. Real with the usage rows and the providers' prices. `trust/sample.ex` `models/0`
- [ ] **New budget**: a toast that opens the site's limits. Real once the budget form exists. `live/admin/dashboard/trust/index.ex` `handle_event("budget", ...)`
- [x] **Export the ledger**: a CSV file of the ledger as filtered (kind, words, alone, period), made as a runs export is made, with its link in the bell; All sites adds a Site column. The foot says "Older ones are in the export." `resources/ledger_export.ex`, `trust/ledger_file.ex`
- [ ] **Coding agents** (the link under By model): opens Settings, Models and providers. Real once Automation has a Coding agents page. `trust/parts.ex`
- [ ] **The raise's confirm** leaves out the design's "It also drops by itself when a check fails three times in a row.": checks run on the AI side and are not recorded, so nothing drops a level for them yet. Say it once failed checks are recorded and drop the level. `live/admin/dashboard/trust/index.ex` `handle_event("raise", ...)`

## Settings

- [ ] **Model providers and their models** (Models and providers part, the Provider page, Add a provider): four sample providers with their models, addresses and keys. Real once the AI plugin offers its providers on an `automation:models` event. `settings/sample.ex` `providers/0`
- [ ] **Which model does which job** (model, effort, fallback, calls today): sample jobs, saved per site as a stand-in. Real once the AI plugin reads a step's job from them. `settings/sample.ex` `jobs/0`, `settings/stand_ins.ex` `jobs/1`, `save_jobs/3`
- [ ] **Model facts** (conformance test, prompt cache hits, refusals this week) and the Provider page's spend, calls, refusals and cache tiles and its Jobs that use it: sample numbers, each marked with the "Sample" chip. Real once the AI plugin keeps usage rows. `settings/sample.ex` `model_facts/0`
- [ ] **Coding agent machines** ("1 machine is connected, 1 is idle"): a sample count. Real once the coding agents plugin pairs machines. `settings/sample.ex` `machines/0`
- [ ] **A chat message** (the Triggers part's sixth kind and its drawer): a stand-in card with 0 workflows. Real once the channels plugin registers its chat trigger type (#46). `triggers/words.ex` `kinds/0`
- [ ] **Chat channels** (the part, its menu count): sample platforms. Real once the channels plugin offers them on an `automation:channels` event. `settings/sample.ex` `channels/0`
- [x] **Plugins** (the part, the Plugin page, versions, on and off per site): the installed packages that register on an `automation:` event are listed from `MishkaInstaller.Event.Event` with their real version and hooks. Off on a site, the engine skips their hooks there and their step types are off; a plugin the installer stopped shows off with no switch. `settings/installed.ex`, `settings/pipeline.ex` `chain/2`, `step_type.ex` `off_keys/1`
- [ ] **Plugins still to come** (the rows with the Sample chip: AI, checks, channels and the rest): samples a site can switch, so the switch is ready when the package ships. Drop each one once its package registers on an automation event. `settings/sample.ex` `plugins/0`
- [x] **A plugin's workflows** (Used by tab): the workflows whose draft or live version holds one of the plugin's step types or trigger types (every workflow for the engine and a plugin whose hooks run on every run), each with how many of its steps are the plugin's, archived ones and template tries left out, searched by name and 20 to a page, in two queries (`Workflow :holding_plugin`); a master on All sites sees every site's, each named with its site. A package no longer installed that the site's workflows still name shows as "Not installed", with the step types it would bring and those workflows. The event words are read from the event names in `MishkaAutomation.Events` and `MishkaAutomation.Plugins`. A plugin still to come stays a Sample with no workflow. `settings/installed.ex` `used_by/3`, `missing/2`, `live/admin/dashboard/settings/plugin.ex`
- [x] **The step pipeline**: the engine's own acts stay locked; the installed plugins' hooks are read from the installer, and the site's order and switches are what the engine calls (stop, go on or change the step's settings and output), with `[:mishka_cms, :automation_step_hook, :ran]` telemetry. `settings/pipeline.ex`, `engine/hooks.ex` `call/3`
- [ ] **Hooks still to come** (pipeline rows with the Sample chip): the level gate is the engine's own act now (`automation.level_gate`, `engine/hooks.ex`). Left: the AI plugin's (budget gate, prompt, cost, fallback model) and the knowledge plugin's (notes, memory) come with the AI steps; running the checks, telling a channel, undoing the finished steps and asking a person when a step fails are not AI, but each needs a plugin the design does not spell out yet (check verdicts, a channel's sending, a way back for every step, the card a failure opens). Drop each one once its plugin registers on the step events. `settings/sample.ex` `hooks/0`
- [x] **Who may use it**: what each project role may do (see, run, answer, edit, publish) is saved per site and read by the policies (`ProjectRole`), the decision deck and the roster; the permission cards show the people who hold each CMS permission, and "Change who has it" opens the CMS Users page (the CMS has no roles to pick). `settings/roles.ex`, `resources/__checks/project_role.ex`
- [ ] **Owners, access keys and bots** (Who may use it counts): one owner, sample key and bot counts. Real once core says who owns a site and Automation issues keys and keeps bots. `settings/roles.ex`
- [x] **A connection's use** (Used by column, calls, refusals, the 24-hour bars, the latest calls, the workflows that use it): read from the calls each HTTP step and Test it keep (`MishkaAutomation.ConnectionCall`) and the workflows whose steps name the connection. `connection/calls.ex`, `resources/__calculations/used_by.ex`
- [ ] **What a connection is for** (the Kind column of the connections list: Model provider, Chat channel, OAuth app, Webhook secret, HTTP key): read from the sample providers and channels by the connection's name. Real once the AI and channels plugins say which connections they sign in with. `settings/connection_cells.ex` `service/1`
- [ ] **Test it** (Provider page): says what a test would do. Real once the AI plugin can test a provider. The Connection page's Test it is real: it asks the connection's address and keeps the result as a call. `live/admin/dashboard/settings/provider.ex`
- [x] **Remind me** (a connection that ends soon): a reminder kept on the connection, sent in the bell by the `:remind` trigger, with Undo and "Cancel it"; the page says "Reminder set for <date>". `resources/__changes/connection_remind.ex`
- [ ] **Add a model** (Provider page): a toast only. Real once the AI plugin adds a model after its conformance test. `live/admin/dashboard/settings/provider.ex`
- [ ] **A model switched off, and what a model can do** (Provider page, Models tab and its drawer): the switch is saved per site as a stand-in no step reads yet; the "What it can do" chips are fixed words. Real once the AI plugin skips a model that is off and lists each model's abilities. `settings/stand_ins.ex` `set_model/5`, `live/admin/dashboard/settings/provider.ex` `model_can/0`
- [ ] **Use it for a job** (Provider page, a model's row and drawer): opens the Models and providers part, where the job table changes a job's model. The design's own window (pick a job as cards, then its effort) comes with the AI plugin's jobs. `live/admin/dashboard/settings/provider.ex`
- [ ] **A provider's limits and a plugin's own settings**: saved per site as stand-ins nothing reads yet. Real once the AI plugin and each plugin read them. `settings/stand_ins.ex` `save_provider_limits/4`, `save_plugin_settings/4`
- [ ] **Revisit, owner's choice for now:** the Limits part keeps two rows the design does not show ("Starts in one workflow", "Count time waiting for a person"), because the engine obeys both; and "A chat message" stays among the trigger kinds while the `:chat` feature is off, as the design shows it, although Settings hides a part that is off. Decide both when the channels plugin and the design's limits are settled. `settings/site_limits.ex`, `triggers/words.ex` `kinds/0`
- [ ] **Limit rows with no reader yet** (rounds in an agent step, fix rounds, eval results and removed cases, hub calls a minute): saved and checked, not yet obeyed. Real once the AI plugin, the checks plugin and the MCP hub read them. `settings/site_limits.ex`
- [x] **Runs at once**: a site's runs over the limit wait as held with the reason "the site runs its most at once" on the Runs and Run pages, and start in turn as runs end or the limit rises. `resources/__actions/fire.ex` `hold/1`, `resources/__actions/release_held.ex`

## Library

- [ ] **How one step is put together** (the AI step and its five parts): a sample step. Real once AI steps exist and the Library draws one of the site's. `library/sample.ex` `anatomy/0`, `library/parts.ex` `anatomy/1`
- [ ] **Skills** (the cards, their categories, loads and New skill): eleven sample skills; New skill and a card say so in a toast. Real once the skills plugin lists the site's skill folders and how often each loads. `library/sample.ex` `skills/0`, `categories/0`, `live/admin/dashboard/library/index.ex`
- [ ] **Evals button** ("Evals: x of y pass"): a sample count; pressing it says so. Real once eval suites exist. `library/sample.ex` `evals/0`, `live/admin/dashboard/library/index.ex`
- [ ] **How much a tool is used** (Used by and Calls today columns, the tool page's four numbers, its 24-hour bars, Calls and Used by tabs): sample numbers by the tool's name, each block marked with the "Sample" chip. They follow the tool's default (Never: no calls, the old ones counted as refused) and a site with no workflow reads zeros. Real once AI steps, bots and the MCP hub call tools and keep a call log. `library/sample.ex` `tool_use/3`, `tool_calls/3`, `tool_used_by/3`
- [ ] **One thing, used three ways** (the tool page's hub group): a sample group by its name. Real once the MCP hub groups the tools. Its third row's Open the hub is a toast until the hub has a page. `library/sample.ex` `hub_group/1`, `live/admin/dashboard/library/tool.ex` `handle_event("hub", ...)`
- [ ] **What a tool may do alone, and a tool turned off**: kept per site (or as every site's default) as stand-ins nothing obeys yet. Real once the AI steps, the bots and the MCP hub read them before they call a tool. `settings/stand_ins.ex` `tool_policies/1`, `tools_off/1`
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
- [x] **May raise a workflow up to** (the design's role window): a publisher's ceiling in their project, given by the owner or a master, with Undo. Raise and the level card obey it; a request to go up goes only to people who may raise it that far. `people/access_form.ex`, `resources/__changes/raise_ceiling.ex`, `workflow/trust.ex`

## Overview

The band's workflows, runs now, runs today, failed today and cards waiting, the floor with its chips and groups, the failing callout, the pulse with its tiles, Waiting on you, the workflow lanes, the Trust ladder and its notes read real data, each a link to its page filtered. The rest is drawn from samples, each block marked with the "Sample" chip:

- [ ] **Spend this month** (the band's last tile): a sample month built on Trust's sample budget. Real once the AI steps plugin keeps usage rows and the site budget is stored. `overview/sample.ex` `month/1`
- [ ] **Fuel for the month** (spent, cap, the day line, the projection and the Models, Tools and Coding agents parts): the same sample month. Real with the spend above. `overview/sample.ex` `month/1`, `overview/parts.ex` `fuel/1`
- [ ] **Bots on duty** (four teams, their role bots, who is awake and what they spent): sample teams. Real once Automation has bots. `overview/sample.ex` `teams/0`; **All teams** opens People until the Bots page exists, `overview/parts.ex` `bots/1`
- [ ] **Cost a run** (the lanes' cost column): the Workflows list's priced stand-in, `templates/workflow_parts.ex` `cost/1`, real with the Workflows list's cost column above.
- [x] **Control room** (page head): opens the Control room, which has its `automation.control_room` entry under the Overview. `live/admin/dashboard/home/index.html.heex`, `sidebar_menu.ex`
- [ ] **Dropped after failed checks** (the Trust ladder's note): says only the drops of today when a raise ended, the drops Trust records now. Real wording of the design once checks can drop a level. `overview/parts.ex` `ladder/1`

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
- [x] **Export the log** (#79): the design's gervaz form (which events: what the filters show with its count, the last hour or 24 hours; JSON lines, CSV or OpenTelemetry with trace and span ids; levels, at least one; leave out prompt text and answers, on), refused with a sentence when it holds no line; its AshOban job writes the file as its maker, the window shows how far it got, then "The file is ready: automation-events.<format> with <n> events." and the download; its link in the bell for 7 days, only for its maker (`MishkaAutomation.LogExport`, `run/log_file.ex`, `control/export.ex`).
- [x] **New alert** and the alerts under the log: the alert (`resources/alert.ex`, #122) made in its gervaz form, a chip under the log for each with its count now, red over its line, and its drawer with Mute, Snooze, Show these events and Delete with Undo; every alert counted in one aggregate (`control/page.ex` `alerts/2`). `control/alerts.ex`
- [ ] **Alerts to Slack, Telegram or a decision card**: an alert tells its people only in their bell. More channels once Automation has its channels (a plugin point for where an alert goes). `alert/watch.ex` `tell/3`
- [x] **Every map box opens its page**: teams the projects, machines and the checks Settings, providers Settings' Models, servers, skills and knowledge the Library. `control/map.ex`
- [x] **Phone**: below 1100px the map is the stage list and the log rows are the phone's; a box opens its bottom sheet (Focus on it, Open its page), a trace is a bottom sheet with Close and Open the run, every tap target is 40px or more. `control/parts.ex`
- [x] **The thumb bar** on every Automation page on a phone: Overview, Workflows, Decisions with the waiting count, More with the other pages the reader may open. `thumb_bar.ex`
- [x] **The log's search and selects** are gervaz filters of `MishkaAutomation.RunEvent`'s table, drawn by gervaz's `FilterBar` in the look of `MishkaAutomationWeb.Templates.EventLog`; the page keeps its own stream (keyed by `seq`), keyset paging and pause.

## Everywhere

- [x] **Person names** are the account's own name when it has one (core's `User` `name`), else read from the email address. `people.ex` `display`
- [x] **A person's page:** a name opens the person's page on People. `routes.ex` `person_path/2`
