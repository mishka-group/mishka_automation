# What is still a placeholder or a known gap

The admin pages follow the approved design (`develop/mishka_automation_design/site`). Where Automation does not store the data yet, a page shows a placeholder value. Every placeholder has a `# TODO:` in the code, and a line here. Delete the line when the page reads real data, with the placeholder and its `# TODO:`, in the same commit.

A known gap (something the builder or a page cannot do yet, written in a doc, the guide or a code comment) has a line here with its GitHub issue, in the Editor section or on its page. Delete the line and every mention of the gap in the same commit that fixes it. Done work is never kept here as a ticked line.

Find the placeholders in code with:

```bash
grep -rn "# TODO" lib
```

## The files for agents

- [ ] The newest shared checks of my-ai-project-setup are not here yet: `recon` (dev and test) and `erlfmt` (dev) as dependencies with the check of
  Erlang files in the commit hook, and its own Credo checks (`test/credo/`). They come in a change of their own.

## Live everywhere (owner, 2026-12-12)

Every block of every dashboard page updates with no reload. Audit of 2026-12-12; each line is a block that still needs a reload.

## A master on All sites

- [ ] **What stands once per site has no list of sites yet** ([#448](https://github.com/mishka-group/mishka_automation/issues/448)):
  the switch of a step type, the hub's registration and long results, what each site offers of a tool group, the memory of the Control
  room, the ways to work of the coding agents and a site's own budget are changed on one site only. They take core's list of sites
  (`SiteRows`) when it is released.

## One workflow

### Overview


### Checks and evals tab


### Versions tab


### Draft checklist


## Editor

- [ ] **The builder has no control of its own for "At the same time":** the engine and the draft know it (ADR 0109), and the
  question at the second arrow, the choice where the ways meet and the limit of ways at once are not drawn yet. ([#453](https://github.com/mishka-group/mishka_automation/issues/453))
- [ ] **A way does not split again:** a split inside a way is refused with a sentence (`ways_inside`), as the made steps of
  two splits inside each other are not worked out. A group set to "Together" inside a way works. `workflow/splits.ex` ([#454](https://github.com/mishka-group/mishka_automation/issues/454))
- [ ] **The assistant takes no picture and no file, and its model is the site's:** the "+" of the design's box and a choice of the model for a message are not built; the box has no "+", and "Advanced settings" lead to Settings. `assistant/ask_field.ex`, `assistant/head.ex` ([#398](https://github.com/mishka-group/mishka_automation/issues/398))
- [ ] **A chat message start reads "By hand"** (the Library tile's tooltip and the trigger card's subtitle): no chat trigger type is registered, so `Design.trigger_text` falls back to "By hand" and no workflow starts from a chat message. The Audit now warns "No installed trigger type runs this start: it will not fire." Real once the channels plugin registers its chat trigger type. `design.ex` `trigger_text/1`, `triggers/words.ex` (#46)
- [ ] **A hand-made event of an extension has no field list or label of its own:** the picker reads every event from the compiled code (`MishkaInstaller.Event.Discovery`) and the core notifier's resource events (`Hooks.ResourceEvents`), so an event fired with a plain map (`blog:post:published`, the File seller's `order:paid`) shows words read from its key and no fields under "Only when" or Publish's `input.*` check, unless its extension describes it on `automation:trigger_events`. Real once the installer's catalog (mishka-group/mishka_installer#130) and the core's declared events (mishka-group/mishka_cms_core#182) ship; then `Hooks.ResourceEvents` goes too, and `Triggers.Taps` moves to the installer's own taps (mishka-group/mishka_installer#131). `triggers/events.ex`, `hooks/resource_events.ex`, `triggers/taps.ex` (#144; the File seller's part mishka-group/mishka_file_seller#83)
- [ ] **A page opened on a draft already ahead of the live version misses the undo back to it:** such a page, while it only watches, has not heard which draft is live, so the pill keeps "v2 draft" after the other page undoes to exactly the live version, until a publish or a reload. Every page open at the publish follows it. Closing it takes a read of the live version for each such page. `builder/document.ex` `drafted/3` ([#378](https://github.com/mishka-group/mishka_automation/issues/378))
- [ ] **A top-bar registry:** the top bar of the builder gets its entries from a registry that an extension can add to. A feature for later, not a fix. ([#378](https://github.com/mishka-group/mishka_automation/issues/378))
- [ ] **History says a new name twice** ("Renamed to Send it back · Send it back"): the builder's `DocumentSession.entry/5` sets `target` to the part's name also for a rename, whose label already is it. Fix in mishka_cms_builder: no `target` for `:rename`.
- [ ] **A try is called "The preview" in one sentence:** "The preview is running. Go back to editing to change it." is the builder's own (`KindHost.frozen_said/1`), and a kind can't replace it. Fix in mishka_cms_builder: words of the kind's `preview`, or neutral ones.
- [ ] **Elixir script step:** a script step in Elixir runs the same interpreter on a restricted node of its own (no database credentials, no secrets, reached with `:erpc`); not built until stage 1 is measured and the owner says the node is wanted. `elixir_script.ex` (#128)
- [ ] **A master's own new post is not asked about** by a workflow that answers "before create": the Blog fires no before event
  for a master ([blog#106](https://github.com/mishka-group/mishka_blog/issues/106)). The trigger's form says so while it is so, read
  from the action (`Events.master_unasked?/1`). After the Blog's release delete that sentence and this line.
- [ ] **The pictures of a style are found with a pattern, not with a parser.** `igniter_css` answers the values of a declaration but not the addresses in its `url(...)`; once it has `extract_urls/2`, `MishkaAutomation.Builder.Pictures` reads them with it.

## Runs list and one run

- [ ] **A Durable piece Jido marks "uncertain" is never deleted:** `DurableCleanup` deletes finished pieces through `Jido.Durable.delete/2`, which refuses an unfinished one, so a run whose piece Jido left uncertain keeps it and logs one warning every 10-minute `:forget_pieces` sweep for good. Needs a way in the public Jido API to settle or drop an uncertain piece (upstream), then a test that such a run is marked after it Issue: [#376](https://github.com/mishka-group/mishka_automation/issues/376).

- [ ] **A model call cut by a stop leaves no usage row:** the provider may charge for what it read and wrote so far, and nothing here counts it. Issue: [#376](https://github.com/mishka-group/mishka_automation/issues/376). `spend/in_flight.ex` `release_run/2`
- [ ] **A tool of an extension says when what it changes is one person's own:** today only the Knowledge tools mark such a card (ADR 0061 point 9). A fact a tool states on `hub:tools` and `agent:actions`, beside `asks_when`, gives every extension the same card. `knowledge/own_call.ex`
- [ ] **A step an extension writes asks the core's notifications by itself:** `notify:notification:read` is refused in a run by the hub's own rule, and the core's notifications know no run. Real once the core's read takes the origin of its caller. `engine/origin.ex`

## Templates

- [ ] **Six templates of the design are not offered**, each waits for a bot or an extension: Support triage and Answer from the docs (#22), Refund helper, Late parcel, Stock sync and Abandoned cart (a shop). `ai/hooks/templates.ex` (#20)
- [ ] **A model added by hand that `llm_db` does not list is taken to read no pictures,** so a step that looks at one does not offer it. Done when a person can say on the Provider page what such a model reads. `ai/provider.ex` `reads_pictures?/2`

## Decisions

- [ ] **Chat** as a place to send and answer cards (rules window, give window's "and in their chat"): not offered. Real once Automation has a chat channel. `decisions/rules_form.ex`, `decisions/give_form.ex` (#46)
- [ ] **A morning digest** ("Each morning: 12 decisions wait for you") in place of single reminders, for a person who wants fewer, needs the core: part 3 of [mishka_cms_core#262](https://github.com/mishka-group/mishka_cms_core/issues/262). A reminder that says the number and goes once its card is answered is here. `decisions/notices.ex`
- [ ] **How many times a card reminds is the site's**, not a workflow's: a workflow has its own "Remind after" and its own end. Add `remind_most` to the workflow when somebody asks for it. An idea for later, no issue yet. `decisions/settings.ex`

## Checks and learning

- [ ] **Where a pack a site makes runs** has one answer, inside the run; the packs "Elixir" and "JS and TypeScript" run on the server runner. Real once a site's own pack can hold checks of code ([#377](https://github.com/mishka-group/mishka_automation/issues/377)). `evals/__page/pack_form.ex` `runners/0`

## Autonomy levels

The page of #168, one page since 2026-12-12: the ladder (levels, moves, share, this month's raises and drops, the site's rule), Requests with where they stand (ready, needs checks, needs runs, closing soon), their moves and their panel beside the list (what was measured, the checklist, Raise, Raise anyway, Refuse, each with Undo), History with the last 30 days, each kind's count, Search, its kind filter and Export, How levels work with this month's calls per kind, Never allowed, and Budgets (#267: This month with the site's spend, cap, projection and daily limit, the budget rows by kind with On track, Near limit and Held, Today, By model with its drawer, New budget and Budget of <name>, opened from Workflows, One workflow and One person too) read real data. Hidden until their parts exist (#168):

- [ ] **Bots on each level** (the tiles' second count): not drawn. Real once Automation has bots ([#59](https://github.com/mishka-group/mishka_automation/issues/59)).
- [ ] **The ready ones first** (Requests' order) counts only the checks put on record, not what the runs measured or a past expiry; the row's status says the rest. Real if the order should read every card's runs ([#378](https://github.com/mishka-group/mishka_automation/issues/378)). `resources/__fragments/level_request_table.ex` `ready_rank`

## Settings

- [ ] **What a connection is for** (the Kind column of the connections list: Model provider, Chat channel, OAuth app, Webhook secret, HTTP key): "Model provider" is real since #255 (the connection is a provider's key); a chat channel or an OAuth app is the connection a platform of an installed plugin names (`Settings.Channels`). Real once every kind says what it is for. `settings/connection_cells.ex` `service/2` (#31)
- [ ] **Revisit, owner's choice for now:** the Limits part keeps two rows the design does not show ("Starts in one workflow", "Count time waiting for a person"), because the engine obeys both.  Decide when the channels plugin and the design's limits are settled. `settings/site_limits.ex` ([#48](https://github.com/mishka-group/mishka_automation/issues/48))

## Bots

- [ ] **Teams of bots** lead from Bots to an empty page (`Components.unbuilt_page/1`), and "Move to another team" on a bot. Real with the teams. Issue: [#58](https://github.com/mishka-group/mishka_automation/issues/58). `live/admin/dashboard/bots/`
- [ ] **Only a person wakes a bot, and it only reads:** a chat, a schedule or a signal does not reach one, and no tool that writes can be given (`Bots.Tools.all/0`). Skills, single memories and rooms are pale on What it may use. Issues: [#59](https://github.com/mishka-group/mishka_automation/issues/59), [#48](https://github.com/mishka-group/mishka_automation/issues/48). `bots/tabs.ex`, `bots/tools.ex`
- [ ] **A usage row names the account of a bot, not the bot:** `Usage.bot_id` stays empty, so a budget for one bot would count nothing. Real with that budget. Issue: [#59](https://github.com/mishka-group/mishka_automation/issues/59). `spend.ex`

## Chats

- [ ] **The Evals pill on Bots is pale**, until a suite can ask a bot. Issue: [#59](https://github.com/mishka-group/mishka_automation/issues/59)
- [ ] **Telegram, Slack, Discord, GitHub and X** are pale cards on Bots that lead to empty pages, for the platform and for connecting it, until their extensions exist. Issues: [#60](https://github.com/mishka-group/mishka_automation/issues/60), [#61](https://github.com/mishka-group/mishka_automation/issues/61). `channels/parts.ex` `planned/0`
- [ ] **The rooms, the people and the log of a chat are pale:** an account is connected, held and ended for real, and the rooms it is seen in are kept, but One chat platform does not draw them yet, a room has no team and no settings, and "Link people with a code" on Connect leads to People, where no code is made yet. Issues: [#48](https://github.com/mishka-group/mishka_automation/issues/48), [#60](https://github.com/mishka-group/mishka_automation/issues/60), [#61](https://github.com/mishka-group/mishka_automation/issues/61). `live/admin/dashboard/channels/`, `channels/connect_parts.ex`
- [ ] **Only the practice chat is here:** Telegram, Slack and Discord are not. Issues: [#47](https://github.com/mishka-group/mishka_automation/issues/47), [#49](https://github.com/mishka-group/mishka_automation/issues/49), [#50](https://github.com/mishka-group/mishka_automation/issues/50). `channels/`
- [ ] **Nothing is sent to a chat:** `Channels.deliver/4` checks the message and answers that the site has no such room. Real with the rooms and their sends. Issue: [#48](https://github.com/mishka-group/mishka_automation/issues/48). `channels.ex`
- [ ] **A chat's writer and room are not counted with the day's limits yet:** they have numbers of their own in the branch of the bots. Done when they ask `Guard.Counts.up/2` with the room and the writer, so one table holds all doors. Issue: [#392](https://github.com/mishka-group/mishka_automation/issues/392). `guard/counts.ex`
- [ ] **E-mail has no door yet,** so nothing counts who writes there. Done when its trigger hands the sender to `Guard.Limits`, known only where the mail's server proved it. Issue: [#392](https://github.com/mishka-group/mishka_automation/issues/392). `guard/limits.ex`
- [ ] **Nobody is the writer of a form that a visitor sends without signing in:** the CMS's event of it names no address, so only the door's numbers hold it. Done when `page:form:submitted` says who sent it. Issue: [#392](https://github.com/mishka-group/mishka_automation/issues/392). `triggers/events.ex`

## Coding agents

- [ ] **Codex has only met a stand-in model in the runner:** OpenCode and Claude Code did real tasks with a real model, Claude Code up to a draft pull request on GitHub. Issue: [#400](https://github.com/mishka-group/mishka_automation/issues/400). `runner/test/mishka_runner/real_agents_test.exs`
- [ ] **The runner reaches a repository over https only:** an ssh key for one repository (a deploy key) cannot be its login. Real once `MishkaRunner.Git` takes ssh with the host's key checked. Issue: [#400](https://github.com/mishka-group/mishka_automation/issues/400). `runner/lib/mishka_runner/git.ex`, `docs/coding.md`
- [ ] **A runner on macOS does no work that needs a host:** its box has no way out there, so checks that list hosts have no result and no agent runs. Issue: [#383](https://github.com/mishka-group/mishka_automation/issues/383). `runner/`, `docs/coding.md`
- [ ] **A step type does not say which fields of its answer are HTML,** so the cleaning of words from outside finds out by itself (`MishkaAutomation.Guard.Clean`, kind `:unknown`). Done when a step type names them, first "HTTP request" by the answer's content type. Issue: [#379](https://github.com/mishka-group/mishka_automation/issues/379).
- [ ] **The sandboxes gVisor and microVM can be picked and wait for a runner that has them,** so work from outside waits until a person gives it to one machine. Issue: [#383](https://github.com/mishka-group/mishka_automation/issues/383). `coding/box/`
- [ ] **GitHub itself has not called a site yet:** the workflows for GitHub were tried with the issue and the pull request of a real repository, in both content types, sent to the webhook's address by us. A call from GitHub needs a site with a public https address. Issue: [#379](https://github.com/mishka-group/mishka_automation/issues/379). `coding/hosts/github/`

## Library

- [ ] **A skill card's bots count** is 0 until bots exist (#58). `library/parts.ex`
- [ ] **The Library shelves are not a gervaz table:** gervaz's rows in groups (`load_more_group`, `on_load_group`) read a group's next page from the resource, start from one flat page rather than a first page per group, cannot page the groups themselves, and say nothing of a manual read's rows over realtime (`in_view?/2` and `rows_in_view/2` answer `:error`), so the shelves slice the registry in a LiveComponent. Waits on [mishka_gervaz#76](https://github.com/mishka-group/mishka_gervaz/issues/76) (per-group first pages, paged groups, manual reads in view). `lib/mishka_automation_web/library/shelves.ex`

## People

The people, their roles, what they made, the runs they started, the cards they answered and the cards waiting for them, their spend this month against their budget (the Spend column, the Spend tile and Usage this month with its days and the steps on their own agent, read from `UsageDay` and `Budget` with the people), their level changes and versions, what they may do, Give access, a role's Edit, a role's Take this role away, Remove from Automation and Give the roles back (each with Undo) read and write real data. So do the paired machines they own, the bots they answer for and the agent keys that act as them. Still open:


## Overview

The band's workflows, runs now, runs today, failed today and cards waiting, the floor with its chips and groups, the failing callout, the pulse with its tiles, Waiting on you, the workflow lanes with what a run costs, the Trust ladder and its notes, the band's Spend this month and Fuel for the month (spent, cap, the day line, the projection and the Models, Tools and Coding agents parts, from `UsageDay` and `Budget`) read real data, each a link to its page filtered. Not there yet:

- [ ] **Bots on duty** (the teams, their role bots, who is awake and what they spent): one pale box that says so and leads to Bots, which exist; the card reads none of them yet. `overview/parts.ex` `bots/1` (#38)

## Control room

The vital signs of runs now (with the site's places for them), runs today and of the last minute, the tool calls a minute (the workflow steps' and the MCP hub's, `Control.Page.tool_calls/2`), the model calls a minute with their tokens, the spend of the month with its line and the cards waiting for you (`MishkaAutomation.Spend.Page`), the map's triggers, the servers behind the MCP hub (`Control.Page.hub_servers/1`), projects, workflows, engine, connections, decisions, trust levels and people, the log of every run's lines with its levels, sources, search, bars and live tail, the map's coding agents (`Control.Machines`), its Budgets, Checks and Evals boxes, and the trace of a run (its steps, tries, waits, held time, connection, model and tool calls, coding agents' sessions, checks, tokens and cost) and the lines outside every run (`Run.SiteLines`) read real data. What is left:

- [ ] **Teams** (the map's Done by column, each with its bots): one pale box that says so, until teams are built. `control/map.ex` `teams/0` (#58)
- [ ] **Channels** (the design's chat channels under Starts from): left out, Automation has no channels yet; the Chat trigger stands for them. `control/map.ex` `triggers/1` ([#48](https://github.com/mishka-group/mishka_automation/issues/48))
- [ ] **The Channels chip** of the log counts nothing until a chat channel writes lines. `run/log.ex` ([#48](https://github.com/mishka-group/mishka_automation/issues/48))
- [ ] **The bell does not tell of a held team of bots**, since no team can be held yet. Issue: [#58](https://github.com/mishka-group/mishka_automation/issues/58).
- [ ] **Alerts to Slack or Telegram**: an alert goes to the bell, a decision card or a target a plugin adds; no channel plugin adds a chat yet, so the form offers none until one delivers on `"automation:alert:deliver"` (#46, #52). `alert/deliver.ex` `targets/0`
- [ ] **The receipt of a blog post opens the posts list until the Blog's and the Document's next releases:** they answer `automation:receipt:links` for a post, a page and a note then. Issue: [#379](https://github.com/mishka-group/mishka_automation/issues/379).

## MCP hub

- [ ] **A leaked key is not revoked by GitHub's secret scanning.** The key shape is ready for it (`\bmhub_[0-9A-Za-z]{60,70}_[0-9A-Za-z]{1,6}\b`, ADR 0034); joining the partner program is the owner's step, and the revoke endpoint it calls is not built. Issue: [#365](https://github.com/mishka-group/mishka_automation/issues/365). `hub/key.ex`
- [ ] **`HubClient` names a token resource only for the sign-out.** rc.22 raises on every sign-out of the host once an authenticated resource has tokens off (`FRICTION.md`, 2026-12-18), so `HubClient` names `MishkaCmsCore.Accounts.Token` with tokens still off (ADR 0034). Done when a release with the fix is in `mix.exs` and the `tokens` section goes. Issue: [#385](https://github.com/mishka-group/mishka_automation/issues/385), waits on [team-alembic/ash_authentication#1282](https://github.com/team-alembic/ash_authentication/pull/1282). `resources/hub_client.ex`
- [ ] **The hub's schema words for guarded_struct ops are a table in `Hub.Limits`.** A derive extension's op (`blog_html`) is read from its name ("only allowed HTML kept"). Done when guarded_struct says each op itself (`describe/1`, a callback on derive extensions) and the table goes (ADR 0038). Issue: [#379](https://github.com/mishka-group/mishka_automation/issues/379). `hub/limits.ex` `said_op/1`
- [ ] **"Long results" cannot have a cheap model sum an answer up** (the design's third choice): the window shows it pale with why. The door answers in one call today and spends nothing; a summary costs a model call inside every long answer, counted in the person's budget, and needs its own evals. Issue: [#369](https://github.com/mishka-group/mishka_automation/issues/369). `hub/__page/long_results_form.ex`
- [ ] **A client has no "Bot account" tab**: a bot has no client of its own until it calls the hub as itself. Issue: [#59](https://github.com/mishka-group/mishka_automation/issues/59). `hooks/hub_page.ex`
- [ ] **An action's own error codes are read from Ash AI's text.** Ash AI rescues the Ash error and hands its message, so `Hub.Error.failed/1` maps each line to an `AshLua.Error` code by its words; a message no code matches is `invalid_attribute` with its field, or `failed` with none (ADR 0030 point 6). Done when the door hands the Ash error itself to `AshLua.Encoder.encode_error/1`. Issue: [#374](https://github.com/mishka-group/mishka_automation/issues/374). `hub/error.ex` `failed/1`, `hub/call.ex` `executed/4`
- [ ] **The rule kept by a hand-written tool is not checked on a real Blog post yet.** The suite proves it with a stand-in operation (`Test.Hooks.HubLedgerOperations`), since Blog is not a dependency here: a published post's update asks, a draft's runs, a removal is a person's. The hands-on check through `blog:blog_post:update` waits for the :4030 host to run this code. Issue: [#186](https://github.com/mishka-group/mishka_automation/issues/186). `hub/catalog.ex` `build/0`
- [ ] **What the blog says of its own live records reaches the hub with its next release:** a rule's `on:` beside `when:` (a comment marked as spam asks, its words then do not; the tags of a published post ask), and a draft's `update` that runs alone. The hub reads both since ADR 0098, and an extension that names no `on:` is asked by its `when:` as before. Issue: [#379](https://github.com/mishka-group/mishka_automation/issues/379). `hub/live_page_rule_test.exs`
- [ ] **The host does not list the hub's own body parser yet** (host body parser). The hub's half is in: `MishkaAutomationWeb.Hub.BodyParser` reads a body to `/mcp/<group>` up to 1 MiB and the doors answer a body that is not JSON as `-32700` with `"id": null` and `400` (ADR 0025 point 12; the suite's endpoint lists it). Until the host lists it, the host's `Plug.Parsers` reads up to its own 8 MB first and answers a body that is not JSON with its plain `{"errors":{"detail":"Bad Request"}}`. The host change, once `mishka_automation` is a committed dependency of `mishka_cms`: in `lib/mishka_cms_web/endpoint.ex`, `parsers: [:urlencoded, :multipart, MishkaAutomationWeb.Hub.BodyParser, :json, Absinthe.Plug.Parser, AshJsonApi.Plug.Parser]`, with the host's `body_reader` as it is. Done when a malformed body to `/mcp/<group>` on :4030 answers `-32700`. Issue: [#223](https://github.com/mishka-group/mishka_automation/issues/223). Host `endpoint.ex`
- [ ] **A bot has no sign-in of its own to a server each person signs in to.** A run nobody starts by hand uses its owner's, and the Audit asks for it where it is missing (`Tools.Rights.gaps/3`); a bot has nobody's. Issue: [#59](https://github.com/mishka-group/mishka_automation/issues/59)
- [ ] **A full group's tools are added to Ash AI's `tools/list` after it answers.** Ash AI takes `tools:` as a fixed list (`server.ex:1796`), so `Hub.Protocol.Full` adds the caller's tools in a `register_before_send` and rewrites a call by wire name to `call_tool`; the change to Ash AI (`tools:` as a function of the request) is drafted upstream. Real once Ash AI releases it: the `register_before_send` goes. Issue: [#374](https://github.com/mishka-group/mishka_automation/issues/374). `hub/protocol/full.ex`
- [ ] **A made MCP is of one site: there is no "Copy to other sites".** An MCP for all sites was dropped from the plan; a master who wants the same MCP on several sites makes it on each. Real once a "Copy to other sites" action makes the same row on the sites a master picks. Issue: [#373](https://github.com/mishka-group/mishka_automation/issues/373). `resources/hub_mcp.ex`
- [ ] **An open MCP's counts and limits live in one node's memory.** On two nodes each limit is doubled and each node writes its own minute rows; the last minute of counts is lost on a restart. Real once the counters move to a store the nodes share. Issue: [#373](https://github.com/mishka-group/mishka_automation/issues/373). `hub/open_limits.ex`, `hub/open_log.ex`
- [ ] **An open MCP's own protocol answers only `initialize`, `ping`, `tools/list` and `tools/call`.** One JSON message per POST, no batch, no SSE stream, no resources or prompts. Issue: [#373](https://github.com/mishka-group/mishka_automation/issues/373). `hub/protocol/open.ex`
- [ ] **The open MCP has not been checked in Chrome or with a real agent.** As a master and a site admin (make an open MCP of the blog's public reads on a site, try a staff tool, pause, close the site as a master, phone width), and with no key from Claude Code and `curl` (a forged tool name, a write by name, `filter` in the arguments, a master's key in the header, a foreign `Origin`, 30 calls in a minute). Issue: [#186](https://github.com/mishka-group/mishka_automation/issues/186). `settings/open_mcps.ex`, `hub/protocol/open.ex`
- [ ] **A gervaz `:load_more` table with no count never draws its empty state when its last row leaves live.** With `show_total false` the total is the rows it loaded, and a row that leaves through realtime (`also`, a re-read that no longer finds it) is not taken off it, so the table shows its head with no rows and no empty message. The person's view of `HubMcp` counts (`view :person`, `show_total true`: one count a load and a change) to get round it. Done when gervaz takes a row that leaves live off a total it does not count, and the view goes back to `show_total false`. Issue: [mishka-group/mishka_gervaz#77](https://github.com/mishka-group/mishka_gervaz/issues/77) (point 3). `resources/__fragments/hub_mcp_admin.ex` `view :person`
- [ ] **"MCPs they may use" has not been checked with a real agent.** The page is checked in the browser; a key made from a person's page has not called its MCP from Claude Code. Issue: [#186](https://github.com/mishka-group/mishka_automation/issues/186). `hub/person_access.ex`
- [ ] **The tools picker hides the stock copy of its errors with a class.** The Tools and Leave out pickers draw their field's refusals at their own top (`Templates.ToolsPick`, `tools-pick-errors`), and `UIAdapter.field_wrapper/1` hides gervaz's copy under the picker (`[&:has([data-role=automation-tools-pick])>[data-invalid]~div]:hidden`), since a field type of its own cannot tell gervaz's wrapper that it draws its errors itself. Done when gervaz takes such a callback (as it takes `key_errors?/0`) and the class goes. Issue: [mishka-group/mishka_gervaz#77](https://github.com/mishka-group/mishka_gervaz/issues/77) (point 4, in a comment). `templates/tools_pick.ex`, `ui_adapter.ex`

## The model call

- [ ] **Anthropic's server-side fallback on a stream:** text and typed output send `fallbacks: "default"` (`ai/call/wire.ex`); a stream and an agent's turn fall back on the job's fallback only, until ReqLLM can send the field and keeps `usage.iterations` and the `fallback` block of a stream. No recorded Opus answer yet, on purpose (no real call). Issue: [#384](https://github.com/mishka-group/mishka_automation/issues/384).

- [ ] **A model server inside the site's own network answers 8 calls of a server at a time,** whatever "Model calls at once" says: ReqLLM's pool for such a host is fixed at 8. Issue: [#429](https://github.com/mishka-group/mishka_automation/issues/429). `ai/call/net.ex`
- [ ] **The cost of one connection a call is not measured.** A public provider's call opens its own, with its TLS handshake; the measurement of 500 calls at once (#417) ran without TLS. `ai/call/net.ex`

- [ ] **A deploy with many calls out is measured in one VM only** (#417): after the cut of 200 agents most began again 9 seconds late, and the cause is not known. Measure one cut where the new server is a new VM. `engine/door.ex`, `engine/restart.ex`
- [ ] **A job over its site's "Steps at once" looks again after 5 seconds, always** (#417), also when a place is free after one. With slow steps a site's runs wait longer than they need. Look again after 1, 2 and then 5 seconds, and measure it with slow steps. Issue: [#415](https://github.com/mishka-group/mishka_automation/issues/415). `engine/limits.ex`

## The AI steps

- [ ] **Four forms still ask "Discard your changes?" after only their opening choice,** with every mishka_gervaz: the same form also edits what is kept, where that choice is a change, and `marks_dirty` is one value for both. "Add a server" `kind`, `auth`; "Connect" (a connection) `kind`; a trigger `kind`, `how_often`; a workflow's example `typed`. Done when gervaz takes `marks_dirty` apart for a new and a saved record. `resources/__fragments/{hub_server,connection}_admin.ex`, `triggers/trigger_form.ex`, `evals/__page/workflow_case_form.ex`
- [ ] **A file the browser's own check refused still makes leaving Knowledge ask,** such as one that is too large, and Capture works out by itself what its form holds after a refused save (`knowledge/__page/capture_submit.ex`, `settled/1`). With the mishka_gervaz after 0.0.17 neither is needed: raise its floor, take `settled/1` out and test both. Taking the refused file off stays Capture's own: another form may keep it for a second try. PR: [mishka_gervaz#102](https://github.com/mishka-group/mishka_gervaz/pull/102).
- [ ] **A saved cap out of its bounds is said by the Prompt form's own hook.** gervaz's `put_values/2` checks no `min` or `max` of the value it puts, so the form that opens on one said nothing. Once it does: `on_validate &Typed.changed/2` again. Issue: [mishka-group/mishka_gervaz#101](https://github.com/mishka-group/mishka_gervaz/issues/101). `ai/builder/prompt_setup.ex` `changed/2`
- [ ] **A row removed from the fields of a list** ("What one item holds" in the inputs and in a question's form) is kept by an events module of ours, since mishka_gervaz tells `on_validate` of the outer rows only. After [mishka_gervaz#85](https://github.com/mishka-group/mishka_gervaz/issues/85) is released: drop `ItemFields.handle/3` and the two `events ItemFields` lines. `builder/item_fields.ex`

## Knowledge

The ground work is done (#229: the tables' shape, pgvector through the host's repo), and so are the rows (#230: memories, notes, versions and who reads each), the index (#231: items, pieces, the parsers, chunkers and enrichers, with no model), search (#232: one door, full text, filtered before it ranks, with its logs; its speed bars held with a margin since #245), the Knowledge page (#233: memories, notes, scopes, the trail and Find by meaning), one note's page (#234), embeddings (#236: the `req_llm` embedder, spaces, the embed job, the `meaning` arm and a model change with no gap) the hub and Lua (#240: `knowledge.search`, `.ask` and `.save` in the `knowledge` group, and a script step's `knowledge.search` and `knowledge.save`) and workflows (#241: Search Knowledge and Keep a note, the memories a workflow and a step read and write, one reader per job), sharing wider (#235: the share request and its card, Approve, Keep narrow, Take it back and Undo, the look-again trigger) and capture (#237: a link, a text, a file or a chat message in five steps, and where it belongs) and evals (#242: the suite "Knowledge search", its cases, runs and page, and the gate before a new space goes live), rerankers and memory systems (#243), and the SDK (#244: `docs/knowledge-plugins.md`, the "Knowledge SDK" docs group, and `OutsideNotes`, an extension proved with the kit alone), and scale (#245: a million pieces measured, the meaning arm's two paths, plans for their values, the search log purge, the `:scale` test), and the close-out (#246: the security review, the board check, the measured comparison with the boards and the first-day guide `docs/artifacts/guides/13-knowledge/`). The plan is [#228](https://github.com/mishka-group/mishka_automation/issues/228) (`docs/knowledge.md`, ADR 0037); each line goes when its stage merges.

- [ ] **The memory form's "A smaller one" model and "Bots of the project" writers** are left out: its "Model for embeddings" names the site's model (set in Settings, Knowledge) and cannot be changed, as a space is one site's, so a model per memory needs a space per memory; there are no bots yet. Issue: [#236](https://github.com/mishka-group/mishka_automation/issues/236). `lib/mishka_automation/resources/__fragments/knowledge_memory_admin.ex`
- [ ] **The hub's Knowledge tools checked from Claude Code itself:** checked over plain MCP HTTP with a site admin's key; Claude Code with a key made in the admin searching and saving a note that waits waits for a signed-in Claude Code (`docs/handoffs/2026-12-20-knowledge-hub.md`). Issue: [#186](https://github.com/mishka-group/mishka_automation/issues/186). `lib/mishka_automation/hooks/hub_tools.ex`
- [ ] **A chat room as a source that captures by itself:** "Add a source" offers a chat room only once a channel plugin registers a source with `entries/2` for its rooms; none does yet. Issue: [#46](https://github.com/mishka-group/mishka_automation/issues/46). `lib/mishka_automation/knowledge/source_form.ex`
- [ ] **Pale on the Evals page, with its reason:** in "New suite" a bot ([#59](https://github.com/mishka-group/mishka_automation/issues/59)). `lib/mishka_automation_web/evals/parts.ex`, `lib/mishka_automation/evals/__page/suite_form.ex`
- [ ] **A PDF has one reader** (the core `pdftotext`, and a failure ends the capture). Optional reader plugins, each in its own package (paper_forge, pdf_elixide, ex_pdfium, kreuzberg for OCR, extractous_ex), tried in a site-set order with a fallback. Issue: [#254](https://github.com/mishka-group/mishka_automation/issues/254). `lib/mishka_automation/knowledge/parser.ex` (`for_media_type/1`)
- [ ] **A store a plugin adds keeps its own vectors:** Knowledge hands it the question's vector, but does not embed a store's pieces, and the built-in drawer's numbers count Postgres only. Issue: [#249](https://github.com/mishka-group/mishka_automation/issues/249). `lib/mishka_automation/knowledge/system.ex`
- [ ] **For a later version: a line of context for each piece, and a `Jido.Memory.Provider`** once `jido_memory` runs on Jido 3. Issue: [#372](https://github.com/mishka-group/mishka_automation/issues/372).
- [ ] **A recording is checked by hand with a real provider**, with its minutes and cost in the handoff: it needs a provider that writes out speech (an OpenAI or Groq key, or an own Whisper server). Issue: [#316](https://github.com/mishka-group/mishka_automation/issues/316). `lib/mishka_automation/ai/parser/recording.ex`

## Later version

- [ ] **`ash_jido` stands on one commit of its Jido 3 branch, which was merged into its `main`.** Move `mix.exs` to a newer commit of `main` after the owner's test of the first version, and look then whether the override of `jido` can go.
- [ ] **The full sample seed of a development site takes three to seven minutes.** Every sample run goes through the engine: 613 runs in 168 s on a quiet computer, about 200 queries a run. No single part stands out: Oban's rows of the jobs take 60 s of the 112 s in the database (16,400 of those queries ask a queue that is empty, `Test.Engine.drain/1` reading each queue again after every round), and dating the runs back 16 s. Faster is one drain for many runs in place of one a run. `Dev.Samples.settled/3`, `Dev.Samples.move/3`
- [ ] **Two partitions on each test machine, after Automation is finished (owner, 2026-12-25).** Move the tag `ci-v1` to a commit that holds [mishka_cms#135](https://github.com/mishka-group/mishka_cms/pull/135), then add `partitions-per-machine: 2` to `.github/workflows/ci.yml`; its `touch` of `mix.exs` can go then. Measured: the longest of the four machines took 12.9 minutes instead of 22.6.
- [ ] **A run on a server that was killed waits about 31 minutes.** Nothing is lost or done twice, but only Oban's Lifeline (`rescue_after`, 30 minutes in the host) gives its job back, since Oban Basic keeps no sign of which server lives. A deploy is not this case (ADR 0085). A shorter `rescue_after` needs a job time limit that is shorter still.
- [ ] **Not in the first version (owner, 2026-12-11):** runs started over the API with access keys, an OAuth app connection kind, the "Undo the finished steps" and "Ask a person" hooks, saving a group as a block, the Jizoku engine, Python and C++ script steps (#129, #130). The design boards show them; the pages show them as Sample rows or leave them out. (#157)
- [ ] **A copied theme has no page in the admin.** The five `themes.*` tools and their cards are all there is; no board draws a page for imports. `MishkaAutomation.Theme`. Issue: [#364](https://github.com/mishka-group/mishka_automation/issues/364)
- [ ] **The undo of a theme does not see a page made later that calls one of its components by name.** Core keeps no list of who calls a component, so such a component is removed and the page shows its place empty. `Theme.Write`. Issue: [#364](https://github.com/mishka-group/mishka_automation/issues/364)
