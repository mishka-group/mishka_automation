# Mishka Automation

Workflows, durable runs, human decisions and AI agents for a Mishka CMS site. The tenant words are
the host's own (`mishka_cms` `GLOSSARY.md` and `AGENTS.md`); they are repeated here so no one guesses.

## Tenants

**Site**:
One tenant, served on its own host; every tenant resource here carries `site_id`.
_Avoid_: tenant (in UI text), workspace, account, organization

**Master user**:
A user with no `site_id` (`MishkaCmsCore.Accounts.Helper.master_user?/1`); it reaches every site,
limited by its permissions, and signs in at `/auth?master_user=true`.
_Avoid_: admin, superuser, root, global user

**Site user**:
A user with a `site_id`; it reads and writes only its own site, whatever it holds.
_Avoid_: tenant user, local user, customer

**Global record**:
A row with no `site_id` on a resource that allows it, seen by every site next to its own rows
(`Preparations.SiteWithGlobals`) and written only by a master user.
_Avoid_: shared record, default record, system record

**Extension**:
A package the host installs and wires through Mishka Installer; Mishka Automation is one.
_Avoid_: module, app, add-on

**Plugin**:
A module of one of the 11 kinds `MishkaAutomation.Plugins` lists (a step type, a group mode, a
join rule, a failure rule, a fallback, a step family, a card class, a connection kind, a trigger
type, a template, a pipe kind): it uses the kind's contract and is handed back on the kind's event.
_Avoid_: hook (for a plugin), add-on, integration

**Template**:
A ready workflow a person starts from on the Templates page. Every one comes through the event
`automation:templates`: a module of the `:templates` kind, or a data entry a plugin adds for the
site and the person, such as a template saved from a workflow (`MishkaAutomation.Hooks.SavedTemplates`,
ADR 0009).
_Avoid_: blueprint, recipe, preset (a step preset is another thing)

**Need** (of a template):
What a site must have before a template's steps can run: a connection, an extension, or a set up,
which a module answers for (`MishkaAutomation.Template.Need`), such as a model key. A missing
extension refuses the making; the other two only warn.
_Avoid_: requirement, dependency

**Second brain**:
The category of the three templates over Knowledge (#317): "Save an article to the second brain",
"Keep meeting notes" and "Ask your notes".
_Avoid_: notebook (that is a person's own memory)

**Hook**:
A `use MishkaInstaller.Event.Hook` module: it registers on a Mishka Installer event and adds or
changes behaviour (a page's parts, a setting, a seed, a builder entry) without touching the code
that fires the event. Automation's own live in `lib/mishka_automation/hooks/`; the event names are
in `MishkaAutomation.Events`.
_Avoid_: plugin (for a hook), callback, listener (unless it is a trigger's)

**Site clock**:
The time zone of a site, one for its schedules, its days and the times on its pages
(`MishkaAutomation.SiteClock`); the Global one for a master on All sites. A schedule on "Same as
the site" follows it, one that names a zone does not.
_Avoid_: server time, UTC day, trigger time zone

## Building

**Workflow**:
A versioned graph stored as data: steps, branches, capped loops, waits, fan-out and human steps.
_Avoid_: flow, pipeline, automation, scenario

**Archived workflow**:
One put away for good: it starts nothing, and its runs that have not ended are stopped a minute later
with the archive's reason, their cards with them (`MishkaAutomation.Workflow.Archived`, ADR 0058).
_Avoid_: paused, off, deleted

**Outside wait**:
The wait of a step for work done outside the run, by a coding agent or a service that calls back. It
always has an end (`MishkaAutomation.Engine.Outside`, ADR 0063).
_Avoid_: callback, polling, pending

**Delete wait**:
The days an archived workflow with runs waits before a site's admin may delete it for good, its
site's "Days an archived workflow with runs waits before it can be deleted" (90 by default,
`MishkaAutomation.Resources.Validations.MayDelete`). One that never ran is deleted at once; a
master deletes an archived one at once, and its runs go with it.
_Avoid_: retention, grace period, cooling-off

**Workflow input**:
A named value a run starts with ("What a run starts with" on the builder's Workflow tab: name,
label, type, required, default), kept in the draft's `inputs` and checked when a run starts
(`MishkaAutomation.Schema`); a step reads it as `input.<name>`.
_Avoid_: parameter, argument, payload

**Step**:
One node of a workflow; its type is a Jido Action with a schema, registered on `automation:steps`.
_Avoid_: node, task, action (when meaning the node)

**Step family** (a **shelf** on the Library page, a section of the builder's Steps tab):
A plugin of the `:step_families` kind that names a set of step types through its `member?/1`. The
core's six are Triggers, AI, Logic, Actions, Messages and People and checks; a step type sits in
the family it names (`family:`), else the first family, asked from the end of the list, that
claims it, else on **Other steps** (`StepFamily.claim/2`). The steps a group's rules make
(`caught`, `recover`) are the **Engine** shelf, never offered in the builder.
_Avoid_: category, group (a group is part of a workflow)

**CMS action**:
An action an extension declares once with the Ash AI `tools` DSL; it is a step, an agent tool and an
MCP tool at once.
_Avoid_: CMS tool, command

**Trigger**:
What starts a run: schedule, webhook, CMS event, chat message, button or MCP client, turned into one
signal shape. A workflow keeps a list of them (`triggers`); the first is its main start, and each
other one names the group it starts in.
_Avoid_: hook, starter, event (when meaning the trigger)

**Answer the caller**:
What a run tells whoever started it, a webhook's caller, an extension or an agent: the values its
first finished step "Answer the caller" (`flow.answer`) hands out, and one word for how the run
stands (`MishkaAutomation.Run.Answer`, ADR 0048). Asked for later at a signed address, or by the
run's id. An action that fires an event before it does something waits for it: yes, no with a
sentence, or a value (`MishkaAutomation.Triggers.Answer`, ADR 0080).
_Avoid_: result, output (a step's), response, reply

**Origin**:
Where a write came from: the workflow and run that made it and its depth in a chain
(`MishkaAutomation.Engine.Origin`), carried in the write's Ash context and handed on in an event's
`meta.origin`. A person's own edit has none. A call to the site's own address carries it in a
signed **origin header** (`x-mishka-origin`), which the site's webhook, hub and API trust, and only
when its signature checks out.
_Avoid_: source (a signal's `source` is the trigger kind), cause, parent

**Chain depth**:
A run's place in a chain of workflows that start each other, by CMS events their runs caused and
by signals and by "Run another workflow" steps alike (`signal_depth`): 0 for a run a person, a
schedule or an outside call started (a call from one of the site's own runs to its webhook goes
on with that run's chain).
A chain stops at the site's `runs.event_depth` (events) and `runs.signal_depth` (signals).
_Avoid_: hop count, recursion level, signal depth (when meaning both)

**Skipped run**:
A start a trigger made while its workflow skips its runs because a connection is refused (ADR 0020):
kept as a run in the state `skipped`, already ended, whose error names the connection; it calls
nothing and can be run again from its page.
_Avoid_: cancelled run, dropped start

**Permission to start** (a workflow's, "Who starts it also needs"):
One more CMS permission, beside the project role, for everyone and everything that starts the
workflow (`MishkaAutomation.Workflow.StarterPermission`, `starter_permission`): a person by hand or
through an agent, the owner for a schedule or an event, the person a parent's run acts as. None
unless set; a try in the sandbox that runs nothing for real does not ask it.
_Avoid_: guard, start role

**Refused streak**:
How many times in a row one connection was refused to one workflow's runs (401 or 403, or "Who may
use it", `MishkaAutomation.RefusedStreak`). At the workflow's "Refused calls before its runs are
skipped" (else the site's, 3) the workflow skips its runs; a test, a new secret, a call the other
side takes or the trial every 15 minutes clears it. A 429, a 5xx or no answer neither adds to it
nor clears it: it says nothing about the secret.
_Avoid_: failure count, error streak

**Changed answer**:
The answer of an outside service that is not like the good ones a step remembered: a field is gone, of
another kind or newly empty (`MishkaAutomation.AnswerChange`, ADR 0070). One card asks for all the runs of
the workflow that need the answer, and they wait meanwhile. A yes lets that change through for those that
waited, no other change and no later start.
_Avoid_: schema drift, contract break

**Deep stops**:
How often today a CMS event tap refused a hop of a chain for its depth, kept on each event trigger
that listens on that event (`deep_stops`, `MishkaAutomation.Triggers.DeepStops`): "Stopped 3 times
today" on the Triggers tab.
_Avoid_: loop errors, refused signals (a refused hop stores no signal)

**CMS event**:
A name the core or an extension fires through the installer (`Hook.call("shop:order:paid", data)`),
read from the compiled code (`MishkaInstaller.Event.Discovery`) and offered to the "A CMS event"
trigger when it reads `app:thing:what`; a `before_*` one asks "may this happen?" and is not offered
to a trigger that runs in the background.
_Avoid_: hook (the plugin that answers one), signal (a name Automation's own `signal/4` sends)

**Any-way choice**:
A CMS event choice that covers every action of one kind on a resource, "Media: created (any way)"
(`cms_core:media:any_create`), beside the one-action choices ("Media: after form_upload
(one action)", which stands for a site admin's action and a master's, `master_form_upload`, alike). It is no event of its own: its trigger taps each `after_<action>` event of that kind
(`MishkaAutomation.Triggers.Events.covers/1`), and a write starts it once.
_Avoid_: wildcard, catch-all, generic event

**Tap**:
The installer plugin Automation makes at run time on a CMS event while at least one active trigger
of any site names it (`MishkaAutomation.Triggers.Taps`), and drops when the last one goes. It looks
the site up in the listened set in memory and queues the run; it never answers the caller. It is
an ephemeral installer plugin (see Ephemeral plugin).
_Avoid_: listener, subscription, watcher (a watcher is the builder's)

**Ephemeral plugin**:
An installer plugin registered with `ephemeral: true`, whose module lives only in its node's memory
(`MishkaInstaller.Event.Event.ephemeral?/1`). A node that boots without its module drops it with a
debug line, not the "no longer has this module" warning; a node that still holds it registers it
again.
_Avoid_: temporary plugin, run-time plugin, released tap

**Listened set**:
The CMS events each site's active triggers name, kept in memory on every node (the taps' table) and
put again on every trigger and workflow change; a site missing from it costs a fired event no read.
_Avoid_: subscriptions, listening table

**Start**:
One trigger of a workflow with the top-level group it starts in; the first is the main start
(`trigger`), each other one has its own `key`. A run keeps the start it came in by (`start_key`).
_Avoid_: entry, entry point, second trigger

**Line**:
The groups a start reaches along its pipes, leaving out pipes that join another line. Each start
has its own line, and a step after lines meet reads only what every line that comes in passed.
_Avoid_: branch (a branch is one group's way out), path, lane

**Lines meet**:
A pipe of the `meet` kind from the last group of one line into a group of another; the run goes on
there without waiting for the other line. A line meets another at most once. Its badge names the group it enters ("Joins Check the request").
_Avoid_: join (a join waits for branches), merge, link

**Pipe kind**:
What a pipe means (`MishkaAutomation.PipeKind`: always, condition, success, failure, loop,
script_loop (a loop that goes round while a Lua expression says true), meet,
or one an extension adds); its tone is the line's default colour and its outcomes say which way
out of a group it takes. A pipe's kind changes in its **line menu** ("Pipe kind", each in its
tone's colour) or in the Pipe tab. Its meaning is its kind's, never its colour (ADR 0081).
_Avoid_: edge type, link type, line type, connector

**Path**:
A line out of a group that a run may take. The lines out of one group on one outcome of its last
step are its paths: condition lines tried in order, the first that holds taken, then its
Otherwise line. A run takes one path out of a group; several at once is a together group.
_Avoid_: branch (a Branch is the engine's row of a together or for-each group), route, fork

**Condition path**:
A path with a condition (kind `condition`), numbered on its badge ("2. Rejected") when its group
has more than one, the number being the order a run tries it in. Move earlier and Move later in
the Pipe tab change the order.
_Avoid_: if-line, rule line

**Otherwise**:
A group's one path with no condition (kind `always`): taken when none of the condition paths
beside it holds, and always when there is none. Its badge reads "Otherwise" beside condition
paths.
_Avoid_: else, default path, fallback (a fallback is a step's)

**Pipe colour**:
The colour a person gives a line (`MishkaAutomation.PipeColour`, the `:pipe_colours` plugin kind):
one of the palette (Grey, Green, Red, Blue, Purple, Teal, Pink) or a colour of its own as
`#rrggbb`, stored as the pipe's `tone` only when it is not its kind's. Amber stays the loop's.
_Avoid_: tone (that is the stored name), line type

**Line menu**:
The menu of one pipe on the canvas (`MishkaAutomation.Hooks.PipeMenu` and the builder's own
items): it opens on a press on the line or its badge, a right press, Enter or Space on the
focused line, a long press on a tablet, and by itself once a line is drawn by hand, the focus in
"What is this path?" (its name with the quick picks Success, Reject and Otherwise, its colour
dots and a colour of its own).
_Avoid_: context menu (that is every part's right-press menu), edge menu

**Script writer**:
A person who holds the Lua permission (`ScriptWriter.writer?/2`); only they may add a Lua step or
change its code. Anyone who may edit the workflow still edits the rest, and sees the code read-only.
Another script language has its own permission, and its writer holds that one
(`ScriptWriter.writer?/3`).
_Avoid_: Lua admin, developer, coder

**Uncounted work**:
What a script API function does for a script with the script's memory limit set aside
(`Script.uncounted/1`), such as Knowledge's search: the limit counts what the script holds, the
answer it is handed, never the vectors and rows of the work. No Lua runs meanwhile; the time limit
still holds.
_Avoid_: raising the limit, a bigger heap

**Value chip**:
An earlier step's value on a step's Setup, under "+ Value from a step": a press puts `{{path}}` at
the caret of the text setting last typed in (the builder's `PbSeoFields` hook). The window "+ Value
from a step" writes at the end of the setting it names.
_Avoid_: variable chip (that is the page SEO form's), tag

**Script language**:
A language a workflow's code is written in (`MishkaAutomation.ScriptLanguage`, the
`:script_languages` plugin kind): Lua, the core's and on everywhere, or one an extension adds, off
for a site until a master names the site (`automation.scripts.<key>.sites`). Its key is kept next
to the code as `language`; none is Lua. A form shows "Written in" only when a person is offered
more than one.
_Avoid_: runtime, engine, interpreter (an interpreter is how one language runs)

**Interpreter step**:
One node of an Elixir expression's syntax tree walked, or one call of a function the expression
made (`MishkaAutomation.ElixirScript.Interpreter`); an expression may take 1,000. Lua counts
instructions instead.
_Avoid_: reduction (the VM's own count), instruction (Lua's)

**Watcher**:
A person with a workflow's builder open while someone else holds the edit; they see who is editing
and their own changes are refused with that sentence until the edit is free.
_Avoid_: viewer, read-only user, observer

**Counted for-each**:
A For each group that runs a fixed number of times with no list (`rules.times`, "How many times"):
each run is on its own and reads `item` (1 up to the count) and `index`, and the join hands every
answer on at `steps.<group>__join.output`. The tool for independent runs.
_Avoid_: repeat group, loop (a loop's rounds build on each other)

**Loop cap**:
The most times a loop's group runs, the first run counted ("At most this many runs"): a cap of 4
runs the group 4 times, so a run goes back 3 times. The engine's edge keeps one fewer.
_Avoid_: max visits (the engine's word), retries

**Kept rounds**:
Every round of a step a loop runs again, kept when the loop pipe has "Keep every round"
(`keep_rounds`): `steps.<id>.rounds`, one entry per round with `round`, `outcome` and `output`.
The tool for runs that build on each other and are all read afterwards.
_Avoid_: history, attempts (a step's tries are another thing)

**Round**:
What a step reads as `round`: how many times it has run in this run, 1 the first time. A Lua
loop's expression reads its own `round`, the rounds already gone (0 the first time).
_Avoid_: visit, iteration

**Who may use it** (of a connection):
Which of the site's workflows may use a connection: everyone on the site (the default), the
workflows of some projects, or only the person who added it; and whether runs that start by
themselves may. It narrows a connection; it still belongs to the site.
_Avoid_: owner, visibility, sharing

**Health** (of a connection):
What is known of its secret: not tested yet, healthy (a test or a step's call was taken), test failed
(with its reason), refused, ends soon, ended or paused.
_Avoid_: status, valid

**Platform** (chat platform):
A chat service a site connects its own account on, a plugin (`MishkaAutomation.Channels.Platform`).
_Avoid_: provider (that is a model's), integration

**Account** (of a platform):
A site's own bot account on a platform. A site may have several on one.
_Avoid_: connection (that is a step's sign-in), user (that is a person of the site)

**Room**:
One place an account is in and can write to: a direct talk, a group or a channel of the platform.

**Delivery** (to a room):
One message of the site in the queue of a room (`MishkaAutomation.ChannelDelivery`), with how it ended:
sent, not delivered, or may have arrived.
_Avoid_: message (that is what a chat holds), outbox (that is the module)

**Answer to the chat that asked**:
What a run or a bot says in the same room and thread as the message that started it
(`MishkaAutomation.Channels.Reply`). It may go out by itself; every other message waits for a person.
_Avoid_: post (nobody asked for that), notification

**Asker** (of a run):
Whoever wrote the chat message that started a run, and so for whom it reads (`MishkaAutomation.Channels.Asker`): a
guest or a linked person. The run still acts as its workflow's owner.
_Avoid_: starter, user

**Practice chat**:
The chat platform of a development site (`MishkaAutomation.Channels.Practice`): it lives in this
server's memory, meets the same address and checks as any platform, and is not in a production build.
_Avoid_: mock, fake, sandbox

**Heard**:
One thing a platform told a site, in shared words (`MishkaAutomation.Channels.Heard`). Whoever takes it
says so; nobody else acts on it.

**Guest**:
A person in a chat whose account is linked to nobody of the site. A guest may ask, never order.

**Linked person**:
A person in a chat who sent a link code and is somebody of the site there (`MishkaAutomation.ChannelIdentity`).
They may do in the chat what they may do in the admin, and no more.

**Link code**:
What links one person once (`MishkaAutomation.ChannelLinkCode`). It ends by itself, and is burned in a group.
_Avoid_: invite, token
_Avoid_: anonymous, visitor (that is who reads the site)

**Coding agent**:
A program that writes code, such as Claude Code, Codex or OpenCode, a plugin
(`MishkaAutomation.Coding.Agent`). It works on a machine, never in the CMS.
_Avoid_: AI agent (that is an agent step of a workflow), bot, own agent (that is anybody's, on the hub)

**Machine**:
A computer paired with a site, where coding agents work.
_Avoid_: runner (that is the program on it), node (that is of the CMS)

**Pairing code**:
Six letters and digits, shown once, that make a computer one of a site's machines.
_Avoid_: token, password, key (that is what a paired machine holds)

**Runner**:
The small program on a machine that starts a coding agent in a box and calls the site.

**Box** (sandbox):
What a runner puts one piece of work in: a container, gVisor or a microVM
(`MishkaAutomation.Coding.Box`).

**Task** (of a coding agent):
One piece of coding work: in one repository, on a branch it keeps for good, or with no repository.
_Avoid_: job (that is a queue's), run (that is a workflow's), decision

**Round** (of checks):
One time the server runner checks what an agent handed in (`MishkaAutomation.CodingSubmit`).
_Avoid_: fix round (that is one more try of the agent, after a round that failed), attempt (that is a claim)

**Claim** (a task):
To take a ready task, so nobody else does. It ends after thirty minutes with no call.

**Bot**:
A worker of a site with one narrow job, its own account, tools, level and caps, and an owner who answers for
it (`MishkaAutomation.Bot`). It runs as a workflow nobody opens.
_Avoid_: agent (that is a step, or an outside client of the hub), assistant (the builder's)

**Item** (of a bot's mailbox):
One thing that reached a bot, a question, work or a rule, with its answer once there is one
(`MishkaAutomation.BotItem`).
_Avoid_: message (that is what a chat holds), task, card (that is a decision)

**Wake**:
One run of a bot for one item, under the bot's own account, with its reason. A bot is **awake** while it
works on an item and **asleep** while it does not.
_Avoid_: session, turn (that is one question to the model)

**Team** (of bots):
A few bots with one job, one mailbox, one budget and a **lead** that gets what is written to it
(`MishkaAutomation.BotTeam`).
_Avoid_: group (that is steps on the canvas), swarm, crew

**Hold** (on a team):
One person's stop of a team, with why (`MishkaAutomation.BotHold`). A spent budget holds it too. A held team
starts nothing and keeps its mail.
_Avoid_: pause (that is one bot or a workflow), freeze

**Talk** (of a bot):
What one writer and one bot say to each other. A person can **take it over**: the bot is silent in it until it is
given back (`MishkaAutomation.BotTalk`).
_Avoid_: thread, session, conversation

**Rule** (a bot keeps):
A sentence a person gave a bot or a team that every later wake is told before its message
(`MishkaAutomation.BotRule`).
_Avoid_: instruction (that is the bot's job and words), note (that is Knowledge), memory

**Policy** (of a bot's tool):
What one bot does with one tool: runs alone, asks first, or never (`MishkaAutomation.BotTool`). It only tightens the
site's rule of the tool and the bot's level.
_Avoid_: permission (that is what an account holds)

**Handoff** (of a bot):
A **part** of an item that one bot of a team gives to another and gets back (`MishkaAutomation.Bots.Handoffs`). The
item it is of waits for it.
_Avoid_: sub-task, child, delegation

**Quiet hours** (of a team):
When a schedule or a signal does not wake its bots. A person still does (`MishkaAutomation.Bots.Quiet`).
_Avoid_: maintenance, freeze

**Reply ready**:
An answer of a bot that waits for a person to send it, change it or drop it.
_Avoid_: draft (that is a workflow or a post)

**Channel** (a channel of your own, Custom):
A chat channel a site admin makes without code (`MishkaAutomation.Channel`): a connection of the
site, a path under its address and a JSON body with `{{text}}`, `{{to}}` and `{{subject}}`. A
Send a message step names it by its key, `custom.<slug>`. A workflow **hears for** a channel when
its webhook trigger names it: the trigger holds the address and the secret, the channel's window
lists them. A **chat platform** is a plugin's (Telegram, Slack, Discord), with its own sign-in and steps;
both are listed under Settings, Chat channels.
_Avoid_: integration, webhook (an incoming address is a trigger), bot

**Kept connection** (of a chat account):
A connection this site opens to a chat platform and holds, for what the platform tells no other way: a mention or a
direct message on Discord (`MishkaAutomation.Channels.Sockets`). The leading node holds it, and its state is on the
platform's page.
_Avoid_: connection alone (that is a saved access to an outside service), socket or gateway on a page

**Uses and gives**:
A step's two chips on its Setup: "Uses from earlier steps", the paths it reads (each `{{path}}`
in its settings, a rule's path, a for-each list), and "Gives to later steps", the paths of what
it hands on (`steps.<id>.output.<field>`). "+ Value from a step" picks one of the earlier steps'
values and writes it as `{{path}}`.
_Avoid_: inputs/outputs (a workflow's inputs are another thing), variables, bindings

## Running

**Run**:
One execution of one workflow version; every step run is a row written before and after the step.
_Avoid_: execution, job, instance

**Late answer**:
What a step brings back after its run was stopped, or its group ended without it (ADR 0047): kept on
its step run and told in its log, and followed by nothing.
_Avoid_: ignored result, orphan step, zombie

**Run mode**:
How a workflow's live version runs, chosen in its Settings only and frozen in the version
(`limits.run_mode`): `durable` (every step a row, waits and retries survive a restart) or `memory`
(ADR 0017).
_Avoid_: execution mode, engine, speed

**Memory run**:
A run of a memory workflow: one temporary task that walks the version's plan and answers at once,
with no row, job or journal; lost if its node stops. Only some are kept as sampled `Run` rows.
_Avoid_: fast run, in-process run, ephemeral run, lightweight run

**Memory state**:
A site's (a setting) or a workflow's (`memory_state`) say over its memory runs: `on`, `paused`
(new starts refused, a webhook answers 503) or `durable` (new starts run durable); the strictest
holds, and runs in flight finish.
_Avoid_: memory mode (that is the run mode), memory switch

**Gate row**:
What a node keeps of a site for its memory starts, built once and kept 30 seconds
(`Memory.Gate`): whether memory runs are on and the site's memory state, its caps, its blocked step
types. The node's own gate is closed while it drains.
_Avoid_: site cache, limits row

**Job owner**:
Who runs a background job: the extension whose OTP app holds its worker module, Automation for
every `MishkaAutomation` worker, or the CMS for the core's, the host's and a library's
(`MishkaCmsCore.Activity.Sources.Oban.owners/0`). The bell lists failed jobs under their owner's
group ("Automation") and the activity log's Jobs of filter (`?activity_filter_owner=mishka_automation`)
reads one owner's jobs. Automation gets its group by registering on `installer:extension:install`;
it declares nothing more.
_Avoid_: job group, plugin jobs, failed runs (a run is not a job)

**Run watcher**:
The process that monitors a partition's memory runs and gives back a run's place when it ends,
however it ends, counting how (`Memory.Watcher`); a run never cleans up after itself. Not a
**Watcher**, which is a person.
_Avoid_: watcher (alone), reaper, sweeper, janitor

**Spill**:
A memory start that runs as a durable run instead: always in the durable memory state or on a
site taken off the memory sites, and when a limit is full or the node drains while its workflow
says `on_full: "spill"`. Counted as spilled, never as refused.
_Avoid_: fallback run, overflow, queueing

**Memory limits (a workflow's)**:
A memory workflow's own `limits.memory`: when it is full (`on_full`, refuse or run durable), the
failures each server keeps and whether with their input, and one run in how many written down as a
sampled run. Set on "How it runs" into the draft, so they hold from its next publish; a builder
save keeps them unless the person changed them in its Code view.
_Avoid_: memory settings, memory options, run limits (those are the durable ones)

**How it ran (filter)**:
The Runs page's filter on a run's `mode`: `durable`, or `memory` for the memory runs kept as
samples.
_Avoid_: run mode filter, memory filter

**Last minute (memory runs)**:
What the Control room and "How it runs" count: the counts since the node's last flush plus the
minute before, weighed by how much of it is still in the last 60 seconds, so the numbers slide
instead of falling to zero each minute. p50 and p99 come from run time buckets counted with them.
_Avoid_: this minute, per-minute window

**Bulk work**:
One action of a person over more workflows than a page changes at once (50), done in the background
as that person: its rows end done or left as they were, each with its reason; one stopped goes on
with the rows it had not reached (`MishkaAutomation.BulkWork`). Not the bulk processing of a run's items (#143).
_Avoid_: batch, mass action, bulk job

**Server cap (memory runs)**:
The most memory runs one server holds in flight, every site together: a master's setting in
Settings, Memory runs, never above the app's ceiling (`MishkaAutomation.Memory.NodeCap`).
_Avoid_: node limit, global cap, cluster cap

**A server's part of a cap (memory runs)**:
A workflow's cap, a site's and its starts a second are one number for all servers together. Each
server owns a part of it and the parts add up to it; a server whose part is full borrows a free
place of another's until the run ends (`MishkaAutomation.Memory.Cluster`, ADR 0049).
_Avoid_: quota, shard, cap of each server

**Servers tab (memory runs)**:
The master's tab of the Control room's Memory runs part: each node heard in the last 5 seconds, its
in flight, cap, starts a second and refused, and Stop taking memory runs, Take them again and
Cancel everything in flight. A closed node is not saved and opens again on restart.
_Avoid_: nodes tab, cluster tab, drain

**Drain**:
What a node does as it stops for a deploy: it closes its gate to new memory starts and waits up to
`drain_ms` for those in flight to end.
_Avoid_: graceful shutdown (it is one part of it), flush

**Subflow**:
A run that a "Run another workflow" step (`flow.subflow`) started and waits for: the child, whose
`parent_run_id` names the parent run. Its end answers the parent's wait (kind `:subflow`), and the
parent's step goes on with how it ended (ADR 0018).
_Avoid_: sub-run, nested workflow, child workflow (the workflow is not a child; its run is)

**Called workflow**:
The workflow a "Run another workflow" step runs (`MishkaAutomation.Workflow.Called`), as the live workflow with
that step is its **caller**. While it is archived, paused, never published or gone, its caller waits for it
(the wait reason `workflow`), and a new caller is not published, unless it is only paused.
_Avoid_: child workflow, sub-workflow

**Held run**:
A run (fired by a trigger or started by hand) while its workflow already ran `max_parallel_runs` at once; it waits, oldest first, and starts by itself when a run ends.
_Avoid_: skipped run, already running, queued run (queued is the state of a run waiting for the engine)

**Need** (of a workflow):
What every way from a start surely reaches and cannot run without, such as the tool of a "Use a CMS tool"
step (`MishkaAutomation.Engine.Needs`). While one is missing the start waits; a step that alone needs it
waits when the run reaches it. What may be missing is a **wait reason**, a plugin.
_Avoid_: dependency, requirement, blocker

**Engine queues**:
The four Oban queues Automation runs on: `automation` (the engine's clock: ticks, expiries,
alerts, exports, signal delivery, every scheduler job), `automation_runs` (a run's steps),
`automation_branches` (a group's branches) and `automation_calls` (the **call lane**).
_Avoid_: the queue (say which), worker pool

**Lane** (of a step):
Where a step runs: the **work lane** for one that does something here, the **call lane** for one that waits
for an answer from the network, as an agent for its model. Its type says which. A run hops between them.
_Avoid_: queue (a lane is what the step needs, the queue is where its job stands), pool

**Steps at once**:
How many steps of the work lane of one site's runs and branches run at the same time (`automation.runs.steps_at_once`,
4); a job that finds its site at it snoozes a few seconds and spends no attempt.
_Avoid_: concurrency, parallel steps, runs at once (that is how many runs, not steps)

**Model calls at once**:
The same for the call lane (`automation.ai.calls_at_once`, 20): how many agents and AI steps of one site wait for a
model at the same time. Each still counts as a run. A master sets the same for a whole server, of every site
together ("Model calls at once on each server", `automation.calls.node_at_once`, 50).
_Avoid_: agents at once (a bot's own limit), parallel calls

**Effect**:
What a step changes outside its run, as its step type declares it (`effect:`): **none** (it only
reads), **undoable** (a change the site can take back, such as a notification), **outside** (a
change in another system, such as a call to a web address) or **permanent**. The autonomy level
reads it, and a step with an effect also says what a repeat of it does.
_Avoid_: side effect (say which of the four), action (a Jido Action is the code a step runs)

**Repeat**:
What running a step a second time does, after a crash, a kill or a timeout, as its step type
declares it (`repeat:`): **harmless** (it changes nothing outside the run; the engine keeps no
Durable record for it), **ours** (its effect is a row the engine writes once by key), **keyed** (it
sends the step's key and needs the receiver to honour it) or **unsafe** (a repeat may do its
effect twice).
_Avoid_: idempotent (say which of the four), retry-safe, durable: false

**Outbox**:
The effects of a step whose repeat is **ours** (Notify people, Send a signal, Send an email), kept as rows
(`MishkaAutomation.Effect`): the step only answers them, the engine writes each once by the step's
key with the step's settle, and a job delivers each once.
_Avoid_: queue (the engine queues are Oban's), side effect table, event log

**Made line**:
One short sentence a step with an outside effect hands on in its output under `"made"` ("An
email was sent to ana@example.org"), with an optional detail and a link that must be a path of the
site (`MishkaAutomation.StepType.Made`). A finished run lists every made line under "What it
produced"; a run with none says the last step handed on its result.
_Avoid_: result, receipt (a receipt is the Library's proof a tool's call landed), artifact

**Tool step**:
A "Use a CMS tool" step (`cms.tool_call`): it calls one Library tool, the Ash action an extension
declares on `agent:operations`, or through the MCP hub's door a tool of an outside server or of the
hub's own (`knowledge.save`), as the run's person on the run's site, and obeys the site's tool
policy (Without asking, Ask first, Never) and its "Turn it off" each time it runs.
_Avoid_: action step, operation step (an operation is what the extension declares; the step calls it)

**Tool call**:
One visit of a tool step to its tool, or one call an AI agent step, a script, an agent or a page
makes through the hub's door, counted once (`MishkaAutomation.Tools.Use`). For a tool step the step run
keeps the tool it calls (`tool`), and a call that waited for a person or was tried again goes on
in a later row of the same piece, which alone counts (`superseded?`). It is answered (it
succeeded), asked (a person is deciding), or refused (blocked, off, Never, turned down or failed).
A tool's calls, its numbers and its Used by are read from them.
_Avoid_: invocation, tool run (a run is the workflow's)

**Human step**:
A step that waits for a person on a decision card (approve, answer, fill in); nothing runs while it waits.
_Avoid_: approval step, manual step

**Decision card**:
What a person sees and answers for a human step; it survives restarts and can expire.
_Avoid_: task card, approval request, ticket

**Urgent card**:
A decision card whose step has the setting "Urgent" (`MishkaAutomation.StepType.Human`). In the deck it stands after what
is yours to answer already and before the others you may answer, and the card, the list, the bell and the email's
subject say "Urgent". Only who builds the workflow sets it, never what a run or a model says.
_Avoid_: high priority, important, emergency

**Arrival**:
One thing somebody outside sent to a door of a workflow, such as an issue on GitHub, as the day's limits count it: the
door, the place, the writer's name there, the number and the day, and no word of it (`MishkaAutomation.Arrivals`). It is
checked, held over a limit for a person's one answer, let go, or left alone.
_Avoid_: request, submission, ticket

**Covered write**:
A change an approval's card says under "This yes also lets through": its yes counts for the tool's own
"Ask first" too, for those values, that record and that run (`MishkaAutomation.Engine.CoveredWrites`,
ADR 0061 point 6). Another word than the level gate's `:covered`, which lets a step past its level only.
_Avoid_: pre-approved, auto-approved

**Audience**:
The people a decision card waits for, by the one rule of who may answer
(`MishkaAutomation.Decisions.Audience`): a sandbox card its tester alone; a level card the readers
of every card or a publisher whose raise reaches it; any other card a master, a holder of all of
Automation on the card's site, the person it names, a holder of a permission covering one it
asks, or a member of the run's project whose role answers for one it asks. The deck, the answer,
the People counts and the card's notices all ask it in the database, card first (`waits_for/3`:
for each card, does it wait for this person) or person first (`waited_by/2`: from what each
person holds, which cards wait for them), two forms of the one rule a property test holds equal.
_Avoid_: assignees, approvers list, recipients (a mail's are the notices')

**Veiled card**:
A card as someone reads it who may not read what it is about. An MCP hub call's says which agent
asks, for whom, with which tool, about what kind of record and who answers it, and none of the
record's words (`MishkaAutomation.Resources.Preparations.Veiled`, ADR 0061 point 7). Who may open it is
decided by the rights its person had when it asked (point 8), and a note in that person's own notebook is
read by nobody else (point 9). A card that asks to share a note says that
a note asks and where to (ADR 0099).
_Avoid_: hidden card, redacted card, locked card (that is who may answer it, `hub_lock`)

**Held spell**:
The stretch from a workflow's first held run until none of its runs is held; its owner hears once
per spell, not once per held run.
_Avoid_: backlog, queue (the engine's queue is another thing)

**Waiting start**:
A held run a trigger started: it waits for the workflow's starts a minute, or for a slot, and begins
in the order it came. How many may wait and how long are the site's limits, a workflow's own under
them (`MishkaAutomation.Triggers.Waiting`, ADR 0050).
_Avoid_: queued event, backlog, pending start

**Turned away**:
An event or a call that came while as many starts waited as may: no run and no signal, one more in a
count (`MishkaAutomation.StartCount`), and a webhook's caller hears 429 and may try again. A start
that waited too long is not turned away: it is a cancelled run, with its input, and counted beside.
_Avoid_: dropped, lost, rejected, refused (a call nobody signed is refused)

**Gathered run**:
One run over many events: its trigger wrote each event down and started the run with a list of them, under
`input.items` (`MishkaAutomation.Triggers.Gather`, ADR 0052). "Gather events" is the trigger's option.
_Avoid_: batch, bulk run, digest

**Event that waits to be gathered**:
A row of a trigger's inbox (`MishkaAutomation.GatheredEvent`): heard, and in no run yet. It is no waiting
start, which is a run already.
_Avoid_: buffered event, queued event, message

**Approved branch**:
A branch of a group that finished and was not refused (`JoinRule.approved/1`: finished well minus
refused); join rules that count approvals count only these.
_Avoid_: successful branch, passed branch

**Refused branch**:
A branch whose person's step ended in a rejection, or whose card ended with no answer. It counts as
finished, never as approved.
_Avoid_: failed branch (a failed branch is an error), skipped branch

**Card ended with no answer**:
A decision card whose wait ran out (`expire`); its step then does what it is set to do for no answer
(`on_expire`), and a group counts its branch as refused.
_Avoid_: timed out, expired approval, auto-rejected

**Sandbox try**:
A run of a draft with `sandbox: true`, started from the builder's "Try in the sandbox" or a run
page: every outside action is only written down. A step that asks a person is answered by the
sandbox with its first outcome, or, when the try was started with "Answer people's steps: Ask me",
by a card only the person who started it sees and answers (`sandbox_for`).
_Avoid_: test run, dry run, preview run

**Stand-in answer**:
The outcome and output a sandbox try's step gives in place of running: the step's own "Answer with
my outcome", or the run's `stand_ins`; the step's own answer wins over "Ask me".
_Avoid_: mock, fake output

## Pages

**Paused page**:
A page whose Live button was pressed: it keeps every change it hears, counts them in a band, and
applies them at once on Resume. It is for this page and this visit only; runs go on.
_Avoid_: frozen page, offline, stopped

**Reconnecting**:
What the Live button says while the page's socket is lost; the page keeps what it shows and reads
everything again once the socket is back.
_Avoid_: offline, disconnected (in UI text)

**Newer rows**:
Rows that arrived while a table shows page 2 or later; they wait behind the line "3 newer runs" and
Go to the top, so nothing moves under the reader.
_Avoid_: new items, unread rows

**Script languages (Settings part)**:
The part of Automation's Settings page that says which languages workflow code may be written in
on the site in view, and where a master picks, by name, the sites that may write a language that
is not on by default, such as Elixir (`MishkaAutomationWeb.Settings.Scripts`).
_Avoid_: Elixir sites setting, site id list

## Trust

**Block rule**:
A site's "Never allowed" line (`MishkaAutomation.BlockRule`): a pattern that names a step type
(`http`), or a tool a run may call (`installer:library:uninstall`), or many with `*`
(`blog:*:destroy`). It holds for every name of the act it names (`MishkaAutomation.Hub.Rules.Names`):
one on `runs.start` also stops `automation:run:start` and `flow.subflow`. A step it names is refused before it runs and its run stops; a tool call of an
agent step or a script is refused and the run goes on without it. A sandbox run writes such a step
down as any other, and refuses it only where it would run for real.
_Avoid_: deny rule, ban

**Plain words**:
What a page says for a name the code uses (`MishkaAutomation.PlainWords`): a step type, a tool, a rule's pattern, a
CMS permission, a plugin's package. The code stands small beside the words or in a hint, never as the title.
_Avoid_: display name, human name

**Tool change**:
A tool's default policy set, or the tool turned off or on, on a site or on All sites
(`MishkaAutomation.ToolChange`): one line of the activity log with who and why. A change that
gives the tool more freedom (a looser policy, or turning it on) needs a why.

**Alert target**:
Where an alert of the Control room goes when it tells (`MishkaAutomation.Alert.Deliver`, its
`deliver` list): `bell` (its people's bell), `card` (a decision card on Decisions that an answer
closes) or a target a plugin adds on `"automation:alert:deliver"`. The form offers only these,
at most five before "+N more"; a stored target whose plugin is gone is named "Needs a plugin" in
the drawer and skipped with one log line.
_Avoid_: policy audit, tool log

**Quiet window**:
When an alert keeps what it finds instead of telling (`quiet` on): from `quiet_from` to
`quiet_to` in the site's zone (22:00 to 07:00 by default), on the days of `quiet_days`, until
`quiet_until`. A window whose end is earlier than its start runs into the next morning and
belongs to the day it starts on; a start equal to its end is the whole day. What it kept goes
out as one message after it (`MishkaAutomation.Alert.Watch`).
_Avoid_: quiet hours setting, do-not-disturb

**Autonomy level**:
A level from 1 to 4 on a workflow or bot that decides which steps wait for a person. A run keeps the
level it began at (`level_at_start`; a held run, the level of the moment it is let go) and goes by its
workflow's level of now when that is lower: a lowered level holds for runs already started, a raised one
only for the next ones.
_Avoid_: trust level, mode; "evidence" in a text a person reads (say its runs, its rule, or the checks a
person writes down)

**Look at a step**:
A step's Guard "When a person looks at this step" (`review`): by the level (none), `before` it
runs, its `result` before the run goes on, or on `error` after its tries; each a Decisions card
of its own wait purpose (`:review`, a **look's card**), whatever the workflow's level. Refusing
Before or After stops the run; refusing If it fails lets the failure go on.
_Avoid_: review step, manual check, checkpoint (a checkpoint is a step's own `continue`)

**Words from outside**:
Text that nobody of the site wrote: a form, a comment, a chat message, an e-mail, an issue, a fetched
page. Reading them lowers what a run may do (ADR 0100), whatever they say.
_Avoid_: untrusted input, tainted data, malicious text

**Door**:
Where words from outside come in: a start or a step whose type says so, such as "webhook" or "Call a
web address".
_Avoid_: source (a source is a plugin's start), channel, entry point

**Writer**:
Who wrote words from outside, as their door names them: a login, an address, a chat's name. A door
may know none.
_Avoid_: sender, author (an author is a workflow's or a post's), user

**Mark**:
What the engine keeps beside words from outside: their door, their writer and the step that brought
them. It follows the words into all that is made of them.
_Avoid_: taint, flag, label (a label is a typed answer)

**Typed answer**:
A value the engine checked against what its step says it may be: a label out of a list, a yes or no, a
number, a date. The one thing that carries no mark on.
_Avoid_: structured output, safe value

**Reader**:
A step that reads words from outside with no tool at all and answers in typed answers. A short text
beside them keeps the mark.
_Avoid_: sanitizer, classifier, guard model

**Floor**:
The least a person is asked once a step holds words from outside: nothing lifts it but a vouch, and a
rule or a level can only add to it.
_Avoid_: outside level, block

**Known writer**:
A writer somebody of the site said they know. It raises their limits and leaves the mark.
_Avoid_: trusted user, allow list

**Vouch**:
A person's "I read it, go on" on a card: the words read so far lower nothing more in that one run.
_Avoid_: trust, approve (approving a card lets one step run), whitelist

**Trusted source**:
A connection or a webhook whose words somebody of the site said count as the site's own. Their mark stays and
names it, and a step that cannot be taken back asks all the same. A webhook can be one only while it checks a
signature.
_Avoid_: safe source, allow list, known writer (that is a person outside)

**People of this site**:
Who signs in to the site and works on it. Words from outside that go only to them go by the level, and the
message says which part came from outside.
_Avoid_: internal users, staff list

**Group level**:
A group's own autonomy level ("Level for this group"), the workflow's or lower; its steps and the
steps of the groups inside it take the lower of it and the run's level.
_Avoid_: group trust, sub-level

**Budget for the group**:
What the steps of a group, and of the groups inside it, may cost in one run, in US dollars: empty is no
limit, 0 lets nothing that costs run. It is a limit of the run, as a budget's "At most, for one run" is,
and the budgets of the workflow, the project and the site still count everything the group spends.
_Avoid_: group limit, stage budget

**Runs on**:
Who does the work of the steps of a group that do not say so themselves: the server (a model of the site),
the server agent, or one machine. A step's own "Who does the work" wins over it, and the nearest group over
the one around it.
_Avoid_: group runner, target, executor

**Drop after failures**:
A workflow's level going down one by itself after its site's count of runs in a row ended failed
at it (3 unless the Autonomy levels plugin says another); a cancelled run counts for neither side,
and the ledger keeps it as a drop made by nobody.
_Avoid_: breaks, demotion, auto-lower

**Level request**:
A workflow's open ask to go up one level: a Decisions card of purpose `:level`, listed on the
Autonomy levels page's Requests (#168) and its workflow's Trust tab, answered by Raise or Refuse,
closed when the workflow is archived, paused or moves, and expired when nobody answers it in the
site's `request_days`.
_Avoid_: promotion request, trust request

**Raise anyway**:
A raise of one level before its rule is met, with a reason the History keeps beside the missing
lines and a day it ends: of a level request, or straight from the workflow's Trust tab while no request is
open. Only a master or the site's owner may (`MishkaAutomation.Workflow.Trust.raiser?/1`, `raise_check/3`),
and nobody while the workflow is failing.
_Avoid_: force raise, override

**Level history**:
Every raise, drop, refusal, Undo, closed and expired request, and every change of an own rule or of the site's rule, of a site, as `MishkaAutomation.LevelChange`
keeps them; the History tab of Autonomy levels and of a workflow's Trust tab.
_Avoid_: trust log, audit (the ledger is the entity's older name in code)

**Trust rule**:
What a workflow must show to ask for the next level (runs at its level, the last ones in a row
finished well, where a run that finished with a warning breaks the row, no failed run in 7 days) and
when it drops one, as its site sets them ("Change the rule" on Autonomy levels, `MishkaAutomation.Workflow.Trust.rule/1`),
with the workflow's own rule over it when it has one (`rule_of/1`).
_Avoid_: thresholds, promotion rule

**Own rule**:
The four numbers of the trust rule one workflow sets itself (`MishkaAutomation.Workflow.TrustRule`): runs, runs in a
row, failed runs and held runs that drop it. They win over the site's. A number easier than the site's takes who may
raise anyway, a reason, and a workflow that is not failing; the Level history keeps each change as `rule`.
_Avoid_: override, custom threshold

**Permanent change** (a tool's risk class):
A tool that changes something no declared operation takes back (`MishkaAutomation.Tools`, risk
`:permanent`): its page says "Can be undone: No", it asks first by default and Trust counts it
with the permanent steps. A change one operation undoes stays "Change it can undo". A workflow's
level holds a tool by this class, so levels 2 and 3 ask before a permanent tool even when the site
lets it run alone (`MishkaAutomation.Trust.Gate.of_tool/1`).
_Avoid_: irreversible tool, one-way change

**Receipt**:
What the CMS itself verified of one change an operation made, stage by stage (the action committed,
the row read back, the broadcast sent), saved from the core (`MishkaAutomation.Receipt`). It is
beside the answer of the tool and may disagree with it: a step is green and its receipt failed.
A failed one can tell a person (an alert on receipts), start a workflow (the event
`mishka_automation:receipt:finished`) and fail an example (the check `cms.receipt`). After its days
it keeps its summary and loses its evidence, and it is counted by the hour for a year
(`MishkaAutomation.ReceiptCount`).
_Avoid_: proof, confirmation, audit log

**Usage row**:
One model, Knowledge (an embed or a rerank), tool or agent call that spent, kept once by its key (`MishkaAutomation.Usage`,
`Spend.record/1`): its tokens, its cost in US dollars and where the cost came from. Its **day
line** (`MishkaAutomation.UsageDay`) adds it up for the site's day, kind, workflow, project,
person, team, provider and model.
_Avoid_: cost log, billing row, ledger (the ledger is the receipts')

**Budget**:
A cap on what a site, a project, a workflow, a team or a person spends in a month or a day
(`MishkaAutomation.Budget`): On track under its warning line, Near limit from it, Held at the cap
(`Spend.state/2`). Raised only by the owner of the level above; its own owner may lower it.
_Avoid_: quota, limit (a limit is a run's or the site's, in Settings)

**Budget wait**:
A run's step that waits for room in a budget, or under a provider's cap that asks with a card
(`MishkaAutomation.Wait` of purpose `:budget`, ADR 0045). Its run keeps its place and goes on when the
cap is raised or the period ends, the oldest first; the pages say "Held by a budget".
_Avoid_: held run (a run `:held` waits its turn for a free slot), paused run

## The MCP hub

**Rules** (of a tool):
The sentences `describe_tool` adds beside a tool's arguments for what its input schema cannot
say: a validation's message or a database check over two fields or the clock, named by the field
(`Hub.Hints`, ADR 0038).
_Avoid_: constraints, notes

**Drift** (guarded_struct and Ash):
A field whose guarded_struct line and Ash attribute state a different length, other choices or a
different required-ness (`Hub.Limits.drift/1`). A suite fails on it.
_Avoid_: mismatch, conflict

**Open to agents**:
A document whose agent switch is on (`MishkaCmsBuilder.AgentAccess`): a page, a layout, an error
page, a component or a workflow an agent may read and change through its editor's session. The
hub's "Open to agents" section, which the builder adds (ADR 0031 amendment), lists them, turns one
on and turns one off.
_Avoid_: shared with agents, agent-enabled

**Connect an agent** (the dialog):
The editor's guided setup of an agent for the open document (ADR 0031 amendment): turn on, pick
the agent, sign in through the browser or make a key in place, copy the setup and test it. The
builder draws it and Automation answers its five `"builder:agent:*"` events.
_Avoid_: wizard, onboarding

**A card's sentence**:
The plain words a hub card leads with, written when the card opens (`Hub.Asked`): who, the verb
of the tool and the record's title ("Claude Code wants to change the page “Home”"). The builder
says "this page" or "this draft" instead of the title. The raw arguments sit under Details.
_Avoid_: card summary, prompt text

**The agent's app**:
What an agent said it is when it connected (MCP `clientInfo`), kept on the key or sign-in as
`HubClient.app` ("Claude Code"). Shown first, the key's name after it.
_Avoid_: user agent, client name

**Acts as** (a hub card):
The person an MCP hub call runs as, kept on its card (`decision.acts_as`). Someone else answers
the card only when they reach that person's site and hold at least their permissions: a master's
card is a master's, never a site admin's, who reads it with "Only a master can answer this one."
_Avoid_: owner of the card, caller (the `Hub.Caller` is the whole request)

**A document's cards**:
The open MCP hub cards an agent's calls raised on one document (`Wait :document_cards`, by the
call's `decision.about.id`), answered in that editor's Assistant tab by a person who may answer
them, as on Decisions.
_Avoid_: inline decisions, editor approvals

**Hub tool**:
A tool an outside agent may find and call through the MCP hub (`MishkaAutomation.Hub.Tool`): a
Library tool, or one a `"hub:tools"` plugin declares as a plain map, with the group it belongs
to and whether it is open to staff or to every signed-in user of a site.
_Avoid_: MCP tool (the hub's fixed tools are the MCP tools), endpoint

**Derived tool**:
A hub tool built from one map of the core's `"agent:actions"` (`MishkaCmsCore.Agent.Actions`,
ADR 0026), one per action of an extension's Ash resources, with no tool written by hand: it needs
no permission of its own (the action's policies decide; staff whom they certainly refuse do not
find it, ADR 0030), carries its extension's `rule` as a default the site may only make stricter,
and gives way to a hand-written tool of the same name.
_Avoid_: generated tool, auto tool

**Rule about input** (`when`, an extension's `rule_when`):
A rule that holds only for a call whose input has one of the named values
(`{:ask, when: [status: ["published"]]}`): left out of a tool's verdict, added by the door,
and by a workflow's tool step, when the call matches, an input the call leaves out read as the
value the action gives it (ADR 0030 point 3): a new page is active unless the call says otherwise. An extension's rule also holds for the record a call
changes, when that has one of its `on` values now (`rule_on`, else its `rule_when`): a published
post's words ask, a draft's run alone.
_Avoid_: conditional policy, rule filter

**Changes live alone** (`HubClient.live_alone`, `:trust_live`, ADR 0098):
A key or sign-in that staff of its site let change what is live there without asking first: off on a
new key, turned on with why, a badge beside its name and an amber line in Activity. It lifts only the
ask the record brings; what a call makes live, a person's tools, a site's own rules and permissions
stay.
_Avoid_: trusted key, admin key

**The hub's defaults** (`MishkaAutomation.Hooks.HubDefaultRules`):
The hub's own `"hub:rules"` plugin: what an agent is kept from on a fresh site that set no rule
(Never: passwords, tokens, second factors, API keys; a person's: payments, publishing a workflow,
removing a site or a user; Ask first: permissions, extensions, a tool's policy). Drawn on the hub
page's Rules with "An extension" as their source, locked (ADR 0030 point 2).
_Avoid_: built-in rules, system rules

**Certainly refused** (`MishkaAutomation.Hub.Reach`):
What the catalogue knows from an action's policies with no query: a policy that certainly
applies certainly forbids the caller, and no bypass before it may pass. Such a derived tool is
left out of what the caller finds; anything the plan cannot tell is left to the policy when the
call runs (ADR 0030 point 4).
_Avoid_: forbidden tool, permission filter

**Precheck** (`"agent:prechecks"`, `MishkaCmsCore.Agent.Prechecks`):
What an action certainly refuses an agent, asked before a person is asked to approve the call:
a settings save or reset of a secret or of a key that is no setting, a download from a private
address; and, the door's own, a site user's change by `id` of a record that is not on its site.
The door asks it only for a call that would ask first; a refusal it gives is a `check`, and no
decision card opens (ADR 0030, amendments of 2026-12-14).
_Avoid_: pre-validation, dry check

**Error table**:
The one shape of a call the door did not run, `{"class", "errors": [{"code", "fields",
"message"}]}` (`MishkaAutomation.Hub.Error`, as `ash_lua` shapes an Ash error): the text and
`structuredContent` of an MCP result with `isError: true`, and the second value of a script's
`hub.call` (ADR 0029 point 3, ADR 0030 point 6).
_Avoid_: error JSON, refusal text

**A person's** (count):
The tools only a person may run here, counted apart from Never and from off on the server rows,
the client tabs and the Library ("A person's" filter): a tool whose class is a person's, or whose
rules cap it at a person (ADR 0030 point 8).
_Avoid_: locked count, blocked

**Hub coverage**:
What `MishkaAutomation.Hub.Coverage.by_app/0` counts for each application whose domains the node
loads: every Ash action is run by a hub tool, skipped with its plugin's reason, or undeclared.
`coverage_test.exs` fails on an undeclared one and prints the table, so the numbers in the docs
are counted (#205). Its security sweep is `security_review_test.exs`
(`docs/hub-security-review.md`): a site read that bypasses its tenant must have a reviewed fence.
_Avoid_: reach, tool count

**Master twin**:
The `master_` action beside a site action (`master_read`, `master_create`…), held to a master by
the core's `TenantContext` and run with no tenant: the action a master's hub call runs
(`master_action` of a `Hub.Tool`, ADR 0027). A tool with no twin, or whose twin has no `master_`
read to find its record with, runs for a master as the master acting in the call's site
(`AdminSite.acting/2`).
_Avoid_: admin action, master tool

**Site option** (`site`):
The option a master adds to a hub call, beside `limit` and `offset`, to act on another site than
the address's: the site's lower-case id or its host (ADR 0027). Anyone else who sends it is
refused by name (`reason: site`).
_Avoid_: tenant argument, site_id (the field a twin create takes, which the door fills)

**Tool group**:
A set of hub tools with its own address, `/mcp/<group>` (`MishkaAutomation.Hub.Group`): a key or
a sign-in is given one group, so it sees only what its work needs.
_Avoid_: scope (an OAuth word), toolset, namespace

**Strict door**:
What the MCP hub takes from outside, checked before anything reads it (`MishkaAutomation.Hub.Message`,
`Hub.DoorInput`, `Hub.Tool.Options`, `Hub.OAuth.Request`, `Hub.Servers.Definition`): a key a
closed shape does not name is refused with one sentence that names it, and an object the spec
leaves open passes within a size and a depth. One warning per refusal, no query added. A refused
input of a tool is a tool error (`isError: true`, the sentence its only text) and one **refused
input** row of the call log (reason `invalid`, the sentence kept with its kind: an unknown key, a
wrong value or one too long); a refused message is a JSON-RPC error and leaves no row, a body that
is not JSON the Parse error `-32700` (`MishkaAutomationWeb.Hub.BodyParser`, ADR 0025).
_Avoid_: sanitising, filtering (nothing is dropped without a word)

**Built-in MCP turned off**:
A tool group declared in code (`all`, `read`, `content`, `dev`, `account`) that a site, or a
master for All sites, has turned off (`automation.hub.group_off.<key>`,
`Hub.Settings.group_off?/2`, ToolChange `:hub_group`, ADR 0028): its address answers 404 and its
card stays, muted, marked Off, with Turn on. It is never deleted, since code declares it again;
its keys wait, live, until it is turned on. The site's default key group cannot be turned off.
_Avoid_: deleted, disabled, removed (a made MCP is deleted; a built-in one only turned off)

**Held-back tool**:
A tool of a server that the site does not offer (`MishkaAutomation.Hub.Page.Facts.servers/2`,
`off_tools`): turned off on the site, or Never there; on All sites, offered by no active site. A
server row counts them ("2 turned off") and names each with why. A tool kept for a person is not
one: it counts apart.
_Avoid_: disabled, hidden

**Made MCP**:
A tool group an admin makes on one site (`MishkaAutomation.HubMcp`, #188): its own address
`/mcp/<key>` and scope `mcp:<key>`, the tools picked by name and its whole sections, read only or
not, and who may use it. The catalogue serves it as a `Hub.Group` with `holds: :picked`, or
`holds: :sections` once it holds a section (`Hooks.HubMadeGroups`); a key's tools are its tools ∩
what the key's person may use now.
_Avoid_: custom MCP, virtual server, toolset

**Whole extension, whole group, whole outside server** (an MCP's sections):
What a made MCP holds besides its picks (ADR 0035): every tool of an extension (`apps`, by the
tool's `app`), of a group tag (`tool_groups`) or of one of its site's outside servers (`servers`,
by the tool's `server_id`), now and later, less its **leave-outs**
(`excludes`, a name or a pattern such as `runtime:*`). A master's tool joins through a section
only with **Include master-only tools** (`master_tools`), which only a master sets.
_Avoid_: scope, module, bundle

**How tools are sent**:
Search (the eight-tool search kit, the real tools found by words) or Full list (every tool at once),
what an agent on an MCP gets now and what its card says. A key may pick Always search or Always
the full list for itself (`HubClient`'s `list_mode`; empty, as its MCP says). A built-in MCP is one or
the other by its kind (`Group`'s `mode`), a full one only while its list fits; one this site made picks Auto,
Always search or Always the full list (`list_mode`); Auto sends the full list when the tools fit the site's **tool
list budget** (`automation.hub.full_budget`, Settings, Limits; 0 is no limit), else the host's
`:hub_full_budget` (`Hub.Protocol.Full.as_listed/3`).
_Avoid_: token bar, context share, limit (the budget limits nothing a person does)

**MCP page**:
One MCP's admin page (`/admin/dashboard/automation/hub/mcps/:key`,
`MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Mcp`): its tools and what a chosen person gets of
them, its people, its keys and sign-ins, its calls and how to connect; tabs and head buttons are
parts of `automation.hub.mcp`. A built-in tool group opens it read only.
_Avoid_: MCP settings, MCP detail

**Agent setup** (Connect):
The exact lines one agent needs for one address, for a browser sign-in or for a key
(`MishkaAutomation.Hub.Connect`): Claude Code, Codex, OpenCode, Cursor and Any client are
Automation's own on `"hub:connect"`, and an extension adds its agent there. A key's lines name
the variable `MISHKA_MCP_KEY`; only the shown-once drawer writes the key itself.
_Avoid_: snippet, install command, config

**MCP access** (a made MCP's `access`):
Who may use a made MCP: `staff` (a master, or anyone who holds something under
`admin:dashboard`), `people` (a master, and the people on its list, `MishkaAutomation.HubMcpPerson`)
or `everyone` (any signed-in person of the site). A person who is not staff stays under the site
user rules: only while the site lets its users in, only the tools open to them, never a change.
_Avoid_: visibility, sharing, audience

**Open MCP** (a made MCP's `access: :open`):
A made MCP that needs no sign-in (#188 stage 7, ADR 0024, ADR 0032): any agent calls it with no
key, on any site a master did not close, made by a site admin or a master, only the tools
declared `open_to: :anyone`, always read only, within its calls a minute. It takes no key and no people; its answers hold only each tool's `open_fields`.
_Avoid_: public MCP (a page is public, the MCP is open), anonymous MCP, guest MCP

**Listed, waits** (a person's row of "MCPs they may use"):
They are on the list of an MCP of listed people, but may not use it yet: a site user while the
site keeps its users out, or a person who is not staff on an MCP only staff may use. The row says
why, with the key form's sentence (`Validations.HubGroup.refused/3`).
_Avoid_: pending, blocked

**Nobody** (a caller):
The hub caller of an open MCP (`MishkaAutomation.Hub.Caller` with `open: true` and no user): it
runs a tool with `actor: nil`, as a visitor's page does, and any verdict that would ask a person
is Never for it.
_Avoid_: guest (a signed-in reader may be a guest of a site), anonymous user, visitor (a person on a page)

**Open to anyone** (a tool's `open_to: :anyone`):
A hub tool an open MCP may hold: a read of what the site's public pages show, with the fields a
stranger may read (`open_fields`) and the inputs they may send (`open_args`). The catalogue drops
one that is not such a read (`MishkaAutomation.Hub.Tool.open_problem/1`).
_Avoid_: public tool, unauthenticated tool

**Hub caller**:
One user on one site as one request to the hub names them (`MishkaAutomation.Hub.Caller`): never
more than the user's own permissions, on that site only.
_Avoid_: client (the client is the key or sign-in row), agent

**Catalogue**:
What one caller may find in one group, read again on every call (`MishkaAutomation.Hub.Catalog`):
a convenience, never the wall; the action's own policy is.
_Avoid_: registry, tool list

**Fixed inputs**:
Inputs a hub tool always sends and a caller cannot change (`MishkaAutomation.Hub.Tool`'s `fixed`):
left out of what `describe_tool` shows, put over what the caller sent. `workflows.dry_run` is
`Run :start` with `sandbox` and `draft` fixed.
_Avoid_: defaults (a caller can change a default), presets

**Reads-only group**:
A tool group that offers only the tools that read, whatever its tools say
(`MishkaAutomation.Hub.Group`'s `reads_only`): the `account` group of site users, so a buyer's key
never changes anything.
_Avoid_: safe group, read-only key (the key is the client's own switch)

**Hub client**:
One thing that may connect to the hub (`MishkaAutomation.HubClient`): an access key or an
agent's sign-in. It is one user on one site, for one tool group, read only unless a master or
staff of the site made it otherwise (never a site user's), and it ends.
_Avoid_: token (the key is the secret, the client is the row), app, integration

**Door**:
The one path every hub tool call passes (`MishkaAutomation.Hub.Call`): its limit, the catalogue,
the hub's verdict (the Library's choice and every hub rule), the checks, Ask first, the action as
the caller's person, and one log row (`MishkaAutomation.HubCall`).
_Avoid_: gateway, proxy, dispatcher

**Claim**:
The door's note of a hub call that has a key and changes something (`MishkaAutomation.HubClaim`),
written before the tool runs and finished with its answer. A second call under the key gets that
answer, or is refused as **uncertain** when the first one's end is not known.
_Avoid_: lock, idempotency record

**Hub rule**:
One cap on what an agent may do with the tools it covers (`MishkaAutomation.Hub.Rule`): a tool, a
prefix or every tool, a cap and, for a person, a line. It comes from an extension (`"hub:rules"`),
All sites, the site, an MCP, a key or an Ash action (`MishkaAutomation.Hub.AgentRules`); the
strictest of all of them holds (`MishkaAutomation.Hub.Rules.verdict/4`, ADR 0023).
_Avoid_: permission (a person's), policy (the Library's choice is the base, not a rule), priority

**Kept rule**:
A hub rule a person keeps for one site, for All sites, for one MCP the site made or for one key
or sign-in: one row of `MishkaAutomation.HubRule` (an MCP's or a key's with its `mcp_id` or
`client_id`), written only through `MishkaAutomation.ToolChange :rule` and read through
`MishkaAutomation.Hub.Rules.Kept`'s memory. Taken away, it is archived: it waits under Archived,
where it is restored or deleted permanently (a site's admin on their own site, a master on any).
_Avoid_: saved rule, stored rule, setting (it is no longer a setting)

**Locked rule**:
A hub rule shown in a place's rules table that the place cannot change: an extension's, or All
sites' on a site, or the site's on an MCP or a key. The table folds them under one "Show the N
locked rules" row (`MishkaAutomation.Hub.RuleRows`), with the lock drawn once in Where from.
_Avoid_: inherited rule, read-only rule (Read only is a cap)

**Cap**:
What a hub rule does: Asks first, Read only, Only a person or Never. There is no cap that allows;
the loosest a tool can be is its base, the Library's choice for the site.
_Avoid_: level (an autonomy level is a workflow's), limit (calls a minute)

**Master lock**:
A hub rule a master keeps on All sites: it holds on every site, is shown locked there with "All
sites", and only a master takes it away.
_Avoid_: global rule, override

**Only a person**:
The cap that takes a tool from agents and says what a person does instead (its line): the hub card
lists the line, the tool leaves every list, and an agent that calls it is told the line so it can
prepare the work and ask. A key that may not see the tool still gets `not_found`.
_Avoid_: blocked, human only, manual

**Hub page**:
The MCP hub's admin page (`/admin/dashboard/automation/hub`, `MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Index`):
its address card, Clients, MCPs (built in and made here), servers, workflow tools, the live call log and Try it,
each a `:panel` part of `automation.hub` that a plugin adds to, hides or moves.
_Avoid_: MCP settings, hub dashboard

**Section**:
One `:panel` part of a hub page on `"dashboard:page_parts"`, the hub's own and an extension's
alike; `"hub:sections"` decides which are drawn and in what order.
_Avoid_: widget, card (a card is how a section may look)

**Try it**:
The hub page's Find, describe, call (`MishkaAutomationWeb.Hub.Tryout`): the three fixed tools run
as the person on the page, read only, logged like an agent's call under the client "Try it".
_Avoid_: playground, sandbox (a sandbox is a run's dry run)

**Fixed tools**:
The eight MCP tools an agent sees at `/mcp/<group>` in search mode (`MishkaAutomation.HubDoor`):
`find_tools`, `describe_tool`, `call_tool`, `decision_status`, `decision_add_line`,
`decision_take_back`, `lua_docs`, `lua_eval` (the last two only on a site with Lua on).
_Avoid_: meta-tools, built-ins

**Full mode**:
A tool group whose list holds every tool its caller may use beside the fixed tools
(`MishkaAutomation.Hub.Protocol.Full`): `content`, `dev` and `read`. A tool is named there by its
wire name, `:` written as `__` and `.` as `-` (`blog__blog_post__read`), and called by it.
_Avoid_: full list mode, eager mode; **Search mode** is the other: only the fixed tools.

**Code mode**:
One Lua script an agent sends with `lua_eval` instead of many calls (`MishkaAutomation.Hub.Lua`):
it runs in the Automation script sandbox, and its one way to a tool is `hub.call(name,
arguments)`, which passes the door like `call_tool`, or the same call by the tool's **namespace**.
A tool that asks first stops the script.
_Avoid_: Lua tool, eval, scripting API

**Namespace**:
Where code mode puts a tool: `cms` and its name split at each `:` and `.`
(`cms.blog.blog_post.read` for `blog:blog_post:read`), a function that is `hub.call` with that
name; a namespace is also each table on the way (`cms.blog`). Only the tools the caller may call
without asking have one (`MishkaAutomation.Hub.Lua.Docs`, ADR 0029).
_Avoid_: module, global, path (a path is a field's place in a step's input)

**Error table**:
What a call that did not run answers in code mode beside `nil` (`MishkaAutomation.Hub.Error`):
`class` and `errors`, each with a stable `code`, its `fields` and a `message`, as ash_lua shapes
an Ash error.
_Avoid_: error map, reason (the call log's word for one refusal)

**Outside server**:
An MCP server or an API elsewhere on the internet that a site connects to its hub
(`MishkaAutomation.HubServer`): its tools are hub tools named `outside:<prefix>:<tool>`, run
through the door as the caller, and their answers reach a model as data.
_Avoid_: remote tool, connector, integration

**Read claim** (`MishkaAutomation.Hub.Servers.ReadClaim`, ADR 0046):
What an outside server says of its own tool (`readOnlyHint`). The tool is a change until a person of
the site confirms that it only reads, and again once the server changes it. A site's "On its own" for the tool
stands on the same mark: once the server changes it, the tool asks first until a person chooses again.
_Avoid_: trusted tool, safe tool

**Server kind**:
What an outside server speaks, a plugin on `"hub:server_kinds"` (`MishkaAutomation.Hub.ServerKind`):
`mcp`, `openapi` (an API as tools) and `bridge` (a local program).
_Avoid_: transport (the kind chooses its own), driver

**API as tools** (`MishkaAutomation.Hub.Servers.OpenApi`, ADR 0083):
An outside server that is a service with an OpenAPI description. Each operation (one method at one
path) that can be a tool is one, and a call of it is one request to the address a person gave.
_Avoid_: wrapped server, REST connector, endpoint tool

**Description** (of an API):
The OpenAPI text a service publishes about itself, at the server's `spec`. The pages call it its
OpenAPI file. Its words are the service's own: data, never an instruction.
_Avoid_: schema (one part of it), contract

**Server sign-in**:
How the hub signs in at an outside server (`MishkaAutomation.Hub.ServerAuth`): `none`, one shared
`key` sealed on the site, or `oauth`, where each person signs in with their own account
(`MishkaAutomation.HubSignIn`) and sees its tools only then.
_Avoid_: credential (the key is sealed, never shown), connection (a workflow's secret)

**Circuit breaker**:
An outside server's own state that stops calls after `stop_after` failures in a row
(`unreachable`) and lets them again after `try_again_after` or at the first answer; the row is
the state, no process holds it.
_Avoid_: retry loop, health check (the check is what closes it)

**Access key**:
A hub client's secret in AshAuthentication's API key shape, `mhub_<base62>_<checksum>`: shown once
when it is made or rotated, kept only as the SHA-256 in its own `MishkaAutomation.HubKey` row and
the client's first 12 letters. A rotate may keep the old key working for the site's minutes
(ADR 0034).
_Avoid_: password, token (an agent's OAuth sign-in has tokens; a key is not one)

**Agent in the builder**:
An agent changing a workflow's draft in the builder a person has open (#204, ADR 0031): only while
a person has turned agents on in the workflow's Assistant tab, through the builder's own session,
so everyone with it open sees the change land as one undo step whose History row names the agent.
Its tools are `workflows.read_graph`, `workflows.apply` (workflow ops, each checked by the canvas
form a person uses, with a dry run), `workflows.undo`, `workflows.check` and `workflows.draft` (a
whole draft over the `stamp` it read). It never raises a level or a limit, and never publishes.
_Avoid_: AI editing, copilot

**Workflow op**:
One change `workflows.apply` takes (`MishkaAutomation.Builder.AgentOp`): `add_step`,
`set_up_step`, `rename_step`, `move_step`, `remove_step`, `add_group`, `set_up_group`,
`rename_group`, `remove_group`, `add_pipe`, `set_up_pipe`, `remove_pipe`, `set_trigger`,
`set_inputs`. It names steps, groups and pipes by their ids and becomes the builder's graph ops.
_Avoid_: graph op (that is the builder's own, `MishkaCmsBuilder.Graph.Op`), command

**Agent sign-in**:
A hub client of kind `agent`, made when a person signs an agent in through the browser with OAuth
(`MishkaAutomation.Hub.OAuth`, #175): one site, one tool group (the scope `mcp:<group>`), the
person's own permissions, read only unless they picked "Also change things" on the consent page, at
most 90 days; its tokens are the agent's, its row is the person's to revoke. The agent may end it
too (`claude mcp logout`): the row then reads "Signed out by the agent".
_Avoid_: OAuth client (that is the agent's registration, `MishkaAutomation.HubOAuthClient`), session

**Key acting as a site user**:
An access key a manager of the hub makes on the dashboard with "It acts as" naming a person who
holds no admin permission, a store's buyer among them (`MishkaAutomation.HubClient :issue`,
`user_id`, #176): read only, and it works only while the site lets its users in, in the groups it
opens (`MishkaAutomation.Hub.Settings`). No person makes a key for themselves on a site page
(owner, 2026-12-13).
_Avoid_: own key, user token, personal access token

**Maker**:
The person who made a hub client (`made_by_id`). A key made to act as another person signs in
only while its maker is still a person of the site, may still manage hub clients and holds every
permission the acting person holds (`MishkaAutomation.Hub.Auth`); a maker who is gone or lost
those ends the key's use at its next call.
_Avoid_: owner (the acting person owns the calls), issuer (the OAuth server's word)

**Sealed pending call**:
The arguments of an Ask first call while its card waits (`MishkaAutomation.HubCall`'s `pending`),
sealed with the site's secret (`MishkaCmsCore.Settings.seal/2`), so the row never holds them in
the clear. Approved, the call passes the site's Never policy and the checks again before it runs.
_Avoid_: queued call, draft call

**Kept where it was given**:
An outside server's sealed key and each person's sign-in go only to the address (scheme, host and
port) and key header they were given for: an Edit that changes either asks for a new key
(`HubServerSetup`), and a sign-in is used only for its own server (`Servers.OAuthSignIn`).
_Avoid_: pinning (no certificate is pinned)

**Agent access tab**:
The tab of one person of People (`automation.person.agent_access`,
`MishkaAutomationWeb.Hub.PersonAccess`, for the hub's manage area): first "MCPs they may use" (the
built-in MCPs their permissions give, then the MCPs of their site they may use or whose list
waits for them, each with how, keys and calls, with Add to an MCP, New key, New MCP for them and
Take off, ADR 0033), then the keys and agents that act as the person, with Revoke, and their
sign-ins at outside servers. Every key of every person is made and managed on the dashboard;
there is no site page for it (owner, 2026-12-13).
_Avoid_: Agent access page (the visitor page `/account/agent-access`, removed 2026-12-13), account settings

**A master's tool** (`Catalog.master_only/0`, `Catalog.seen_by/2`):
A hub tool with `open_to: :master` (a resource with no tenant, or with only a master's twin).
Automation's settings forms with no table carry a tenant (`strategy :context`, `global? true`,
`MishkaAutomation.Helpers.FormSite`), so a site admin's agent saves its own site's settings as
the page does; only the servers' own numbers (`MemoryNode`) stay a master's.
Only a master is offered it: the tools picker, the hub's and an MCP's counts, the Library and
`Catalog.site_tools/2` leave it out for anyone else, and a save of an MCP that names one is
refused with "Only a master may pick …" (`Validations.HubMcpTools`).
_Avoid_: hidden tool, admin tool

**The call drawer** (`MishkaAutomationWeb.Hub.Calls`):
The one drawer a call log line opens, on the hub page, One client and an MCP's Calls tab: the
tool, how it ended, how long it took, when, who it acted as, which key (with a link to its page),
the site on All sites, the rule's word, the run and the card it raised. `Calls.read_one/2` reads
the call (a master on All sites through `:master_get`); only a call the reader may not see or
that is gone says "This call could not be read."; any other failure is logged.
_Avoid_: call details, log popup

**Closed reason** (`Hub.Auth.closed_reason/1`):
Why a site has no hub: `:not_installed` (Automation is not set up there), `:off` (Automation is
off) or `:switched_off` (its MCP hub switch is off); `nil` when the hub is open. The hub page
says it in a notice with a link to Overview and offers no New key or New MCP.
_Avoid_: hub disabled, hub status

**Every site's numbers** (`Hub.Numbers.scope/2`):
What the hub counts for a master on All sites: every site's calls, keys and people at once,
through the master-only `:master_numbers` read of `HubCall` and `HubClient` (global, refused to
anyone but a master), one query per count as on one site. A site admin's scope is their site;
anyone else with no site counts nothing. The tool count on All sites is the tools at least one
active site offers.
_Avoid_: global totals, all-sites stats

## Knowledge

Words of #228 (`docs/knowledge.md`, ADR 0037); each is checked against the code's names when its
stage lands. Checked so far: Memory, Note, Note version, Scope, Site memory, Notebook and Held note
(stage 1, #230); Item, Piece, Heading path, Parser, Chunker, Enricher and Held back (stage 2,
#231); Reader, Arm, Hit, Citation and Looked in (stage 3, #232); Knowledge step and Run reader (#241);
Capturing source, Capture and Place (#237); Eval suite, Eval case and Eval run (#242, #328); Source
that captures by itself, Source entry and Day's cap (#238); Reranker, Memory system and Store
filter (#243); Knowledge SDK and Outside extension (#244); Meaning
path (#245); Strength, Background and Score (#236, ranking).

**Eval suite**:
The examples that measure one thing a site relies on (`EvalSuite`, its `subject`); Knowledge's is
"Knowledge search", one per site (#242, #328). It passes when its bar (a share of examples)
passes, and says what a failure stops (a new space, a model going live). Its `kind` says where it
comes from: a part's own, a workflow's (one for each workflow with an AI step) or one a person made
with "New suite" (#329). One a person made may be about one thing (`tests`): a tool, a skill or a step's prompt.
_Avoid_: test suite, benchmark

**Reference**:
The outcome a shipped example would have if all went well (`Evals.Example`, `reference`). It must pass every
check of the example before a run asks a model (`Evals.Baseline`, ADR 0071).
_Avoid_: golden answer, expected output

**Quiet example**:
A shipped example in which nothing should happen (`quiet: true`), so an empty outcome may pass it. Any other
example that an empty outcome passes makes its suite broken.
_Avoid_: negative case, no-op

**Full run**:
"Run every suite" and the night (`EvalFullRun`, #329): the suites of a site that have an example and
can be checked, one after the other. Its numbers are the sums of its runs, never kept twice.
_Avoid_: batch, global run

**Not checked**:
What the page says of a suite whose examples cannot run now, with why ("no model"), and of a run
with no result at all. A suite whose newest run could not run is not checked either, whatever the run
before it gave. Never a pass, never a failure, and left out of every share.
_Avoid_: skipped, error, passed

**Eval case**, in code **Example**:
One example of a suite, its `input` and the checks its outcome must pass (`EvalCase`, `expect`);
added by a person or shipped by a plugin (`origin`), and held back rather than edited when shipped. A rule
"The case may pass without it" is told beside the ones that must pass (`must`) and never fails the case.
_Avoid_: test, sample question

**Held-back example**:
An eval case that runs and counts, and is never shown to a lesson or a proposal (`held`). In a run that
tries something before it is used they are told as one count, never by name (`Evals.Sealed`), and after ten
such decisions (`decisions`) their suite asks for new ones.
_Avoid_: hidden test, sealed set

**Shadow**:
A draft's prompt asked the same as the live one after each run of it, compared by the step's own checks
(`PromptShadow`, ADR 0075). The run never sees the other answer, and nothing goes live by it.
_Avoid_: canary, A/B test (a share of the runs, which gets the answer), dark launch

**Share of the runs**:
How many of a hundred new runs a version answers for real beside the live one (`VersionShare`, ADR 0076), picked by
the run's own id. It is taken back by itself when it does harm, and goes live only by a publish.
_Avoid_: canary, rollout, traffic split

**Eval run**:
One run of a suite (`EvalRun`): how many examples pass, are unsteady or have no result, what
changed since the run it is compared with (`against`), its reports and what its gates said.
_Avoid_: eval job, benchmark run

**Subject**, **Outcome** and **Try**:
A subject is what a suite tests (`Evals.Subject`): an example in, an outcome out. A try is one
time it was asked; a subject whose answers vary is tried several times for each example.
_Avoid_: target, system under test

**Check** (in code a **Grader**) and **Verdict**:
A check reads one outcome (`Evals.Grader`) and answers one verdict (`Evals.Verdict`): pass, fail,
no result or skipped, with a sentence and what it found. **No result** means it could not be
judged (a provider was away), is shown apart, and is never a failure.
_Avoid_: scorer, assertion, error (for no result)

**Check on a step**:
The same check read on a live run (#336, ADR 0066, `MishkaAutomation.Engine.StepChecks`): right after
the step made its output, before anything reads it. When it fails it holds the step (a model's step is
asked to fix it, a **fix round**, then a person decides), asks a person at once, or only writes down
what it found. Each answer is a `MishkaAutomation.StepCheck`.

**Check pack**:
A name a step uses a few checks by (#337, ADR 0069, `MishkaAutomation.Evals.Pack`), brought by a plugin or
made on a site (`MishkaAutomation.CheckPack`). A step keeps the pack and a **profile** (Light, Standard,
Strict), which says how much of it is on; the engine opens the pack when the step runs, so a check that
joins it is on everywhere at once.
_Avoid_: check set, bundle, preset

**Gate** (of a pack):
One reading of a step's work by a pack: passed, failed or unknown (`MishkaAutomation.Evals.PackGates`).
On a page it is a **result** ("Last 24 results").

**Finding**, **New**, **Known** and **Fixed**:
One thing a check found on a live step (`MishkaAutomation.Finding`). A new one keeps its run from going
on; a known one, which was there before its check or which a person marked with a reason, stops nothing
until it gets worse. A fixed one was repaired before its run went on. New and Known count what stands: one that
was fixed, let through or stopped with its run is history. One of a security check is marked by two people.
_Avoid_: issue, violation, baseline, suppression

**Repaired** (of a check):
It said no in one round and yes in a later round of the same series: the same run, step and check, in one try
at the step (`MishkaAutomation.Evals.Repairs`). A loop that comes back, and each item of a For each group, is a
try of its own.
_Avoid_: healed, retried

**Needs a look** (of a check):
It stood out in the last 30 days (`MishkaAutomation.Evals.CheckHealth`, ADR 0103): unsteady, gives no answer,
overruled often, slow or costly, or never fails. Checks and learning says why and offers what settles it; nothing
changes by itself.

**Set** (of a check):
What a site made of one check of a pack (`overrides` of `MishkaAutomation.CheckPack`): on from a later profile, or only
written down, with why, who and when. Of a security check two people set it, as two
switch off a pack that holds one.
_Avoid_: override on screen, exception

**Proofreader**:
Who reads a text of one language for the check "Grammar and spelling"
(`MishkaAutomation.Evals.Proofreader`, plugin kind `:proofreaders`). English ships with Automation; a
text of a language nobody reads is skipped, never passed.

**Judged rule**:
A rule in a person's words, such as "It says nothing the page does not say", that a judge reads an
answer against (#333, ADR 0078, the check `judge.written`): yes, no or cannot tell, with a sentence and
the words it points at. The judge is another model than the writer and is never told who wrote it.
_Avoid_: AI check, LLM rubric

**Marked answer**:
An answer a person called good or not good, with why (#331). The marked answers of a site are the test
of its judge.

**Record** (of a judge):
What a judge said of the marked answers for one rule, as four counts: the good ones and how many it
accepted, the bad ones and how many it caught (`MishkaAutomation.Evals.Record`). Until the low end of
both shares is at the site's line, 80 in 100 or more, the judge **only warns**. Another model or another
wording of the rule has no record yet.
_Avoid_: accuracy, score, trust level

**Unsteady**:
An example that passes on some of its tries and fails on others (`EvalResult.state`).
_Avoid_: flaky

**Got worse**, **Got better**:
What changed for an example against the run compared with (`EvalResult.change`), beside how it did
now. Only examples measured in the same way in both runs are compared: the same input, checks and
number of tries. "Unlikely to be luck" is said when the exact McNemar test proves it
(`Evals.Numbers.proven?/2`).
_Avoid_: regression, significance

**Gate** (of an eval run):
What a run means for a change that waits for it (`Evals.Gate`): open, stop, or not checked. A run
that was stopped or ended early is never open.
_Avoid_: approval gate (a decision card's)

**Knowledge SDK**:
What an extension outside Automation may name to add to Knowledge: the modules of the ExDoc group
"Knowledge SDK" in `mix.exs` (the contracts, `Question`, `Reader`, `Tokens`, `Capture`, `Eval`
and the `Test.Knowledge*` kit), the events of `Events` and `Test.Case`; every other module is
internal (`docs/knowledge-plugins.md`).
_Avoid_: public API (alone), Knowledge internals

**Outside extension**:
`OutsideNotes` in the test support: an extension written only against the Knowledge SDK, with one
plugin of each kind but a store, whose tests use only the kit (`sdk_boundary_test.exs` keeps it so).
`OutsideShop` is the same for the evals.
_Avoid_: dummy extension, sample app

**Reranker**:
A model that orders a search's best 30 verified hits (`Knowledge.Reranker`, on
`"knowledge:rerankers"`), picked per site in Settings, Knowledge and off by default; a failed call
keeps the fused order.
_Avoid_: re-ranker, cross-encoder (in the UI)

**Model for voice notes**:
The model a site picks in Settings, Knowledge to write recordings out (`Knowledge.VoiceModel`); with
none, a recording is refused. The step then reads "Written out, 12 minutes".
_Avoid_: transcription model, speech-to-text, transcriber (in the UI)

**Memory system**:
Where a memory's pieces are kept and searched (`Knowledge.System`, on `"automation:memory"`):
built in, Postgres with pgvector; a plugin adds a store such as a vector database. A linked system
(#239) is the read-only kind whose pages stay where they are.
_Avoid_: vector store, backend, provider, source

**Store filter**:
The reader's filter handed to a memory system as data (`Knowledge.System.Filter`): memories,
reach, scope and the run's ladder. The store must apply it before it ranks; Knowledge checks it
again on every piece answered.
_Avoid_: ACL, permission filter

**Knowledge step**:
A step of the Knowledge shelf (#241): Search Knowledge (`knowledge.search`), which reads as the
run's step, and Keep a note (`knowledge.save`), which keeps a note as the run's person, once by
the step's key. The memories it reads and writes are the workflow's (`Definition.Knowledge`),
narrowed by the step (`Knowledge.StepMemories`). Read a file (`knowledge.read_file`, #317) stands
beside them: it hands on the text of one media file and keeps nothing.
_Avoid_: memory step, RAG step, knowledge tool (that is the hub's)

**Run reader**:
The reader a run's job searches as, made once per job and kept until it ends
(`Knowledge.RunReaders`): the run's person with the run's project, workflow and run, reading the
site's memories and its own project's only.
_Avoid_: run memory, cached reader

**Memory (of Knowledge)**:
A shelf of notes with its own readers and writers: shared with the site, of one project, or one
person's (`KnowledgeMemory`, `kind`: `shared`, `project`, `personal`). Always "a memory" or
"memories"; the run mode is a memory run.
_Avoid_: knowledge base, collection, namespace, store

**Site memory**:
The shared memory every site has, made once when Automation is set up there
(`KnowledgeMemory`, `origin: :site`). A project's memory is made with the project
(`origin: :project`); an admin makes more (`origin: :made`).
_Avoid_: default memory, global memory

**Notebook**:
A person's own memory, made the first time they keep a note of their own (`origin: :person`);
read by them alone, a master included.
_Avoid_: private memory, my memory

**Note**:
One kept thing a person, a capturing source or an agent saved, with a summary, tags, a scope and
versions (`KnowledgeNote`); an edit adds a version and marks the older one old.
_Avoid_: document, entry, record, memory (for one note)

**Share request**:
A note's ask to reach wider than it is (`KnowledgeShareRequest`): made by a person, or by the note
itself when it was kept narrow, held, or moved to a wider memory. A person who may share approves
it up to the place asked, never wider, or keeps it narrow; its card is a `Wait` of purpose `:share`,
on which they read the note until they have decided. A note of one person's own asks by that person's
own hand alone (`owner_asked`, ADR 0099).
_Avoid_: share, approval, publish request

**Note version**:
One version of a note's text, numbered from 1 (`KnowledgeNoteVersion`); `old` once a newer one is
kept, and still readable.
_Avoid_: revision, history row, snapshot

**Scope (of a note)**:
Who a note is for inside its memory: the site, a project, a repository (a lesson alone), a workflow, a run, a step or one person
(`KnowledgeNote.scope`, `MishkaAutomation.Knowledge.NoteScope`). Not a hub key's scope.
_Avoid_: visibility, audience, reach (that is a piece's tags)

**Held note**:
A note kept but waiting for a person (`needs_approval`), with the sentence why: an agent wrote it
where the memory says so, its captured text looks private, or a plugin on
`"knowledge:note:before_save"` held it. It has an open Share request, which a person who shares
approves; a personal one has none, and its owner lets it go with "Only me" or asks to share it.
_Avoid_: pending note, draft, quarantined note

**Source (of Knowledge)**:
What brings text in. A capturing source makes notes and the note is then the truth; a linked
source indexes an extension's own records where they are, read only, and makes no note.
_Avoid_: connector, loader, importer, memory system (that is the store)

**Linked source**:
An extension's records searched where they are (`Knowledge.Source`, `mode: :linked`), a plain map
or a module on `"knowledge:sources"`: indexed through its own read action as the system, followed
by its save events and a sweep, and read again as the reader before a hit is answered. A memory
of one is read only.
_Avoid_: external memory, mirror, synced source

**Capturing source**:
A source that keeps once what it fetches as a note (`Knowledge.Source`, `mode: :capture`, a
module with `fetch/2`): `text`, `link`, `file`, `chat_message`, or an extension's own. A later
change of the page or the message does not change the note.
_Avoid_: importer, scraper

**Capture**:
One person's keeping of a link, a text, a file or a chat message (`KnowledgeCapture`,
`Knowledge.Capture.start/4`), walked in five steps (Fetch or Read, Summarize, Tag, Embed, Ask
where it belongs) and done once its note has its place: this workflow, the project, only them,
or the whole site, which keeps it theirs until a share request is answered.
_Avoid_: import, upload, clip

**Place (of a captured note)**:
Where a captured note goes from the person's notebook (`KnowledgeNote :place`): a project's
memory, as the project's or one workflow's note, and never wider than the project; wider is a
share request.
_Avoid_: move (that is from one memory to another, `:move`), share

**Source that captures by itself**:
A `KnowledgeSource`: a site to crawl, a feed, a folder of the media library or a room of a chat that brings notes
into one memory on its schedule, as the person who added it, each through the capture's steps
(`Knowledge.Sources`, a source module with `entries/2`). A changed page becomes a new version of
its note; a page gone keeps its note.
_Avoid_: crawler job, importer, sync, connector

**Source entry**:
What a source that captures by itself remembers of one thing it found (`KnowledgeSourceEntry`):
its key (an address, a feed id, a file), the hash of its text, and whether it was kept, waits for
the next day or is gone.
_Avoid_: page record, crawl log

**Day's cap (of a source)**:
At most how many notes a source keeps in one day of the site's time zone (`cap`, 1 to 500); the
rest waits and is kept from the next day's start.
_Avoid_: rate limit, quota

**Lock reach**:
The reach tags of a CMS lock (`reach: {:locks, field}`, `Source.lock_reach/1`): one
`permission:<name>` for every name a reader may hold that opens the lock, wildcards included.
A record its source gives no tag at all carries `nobody`, a tag no reader holds.
_Avoid_: permission tags, ACL

**Item**:
One indexed thing: a note (its current version) or one record of a linked source, with its hash,
reach and state (`fresh`, `stale`, `indexing`, `failed`, `gone`, `skipped`)
(`KnowledgeItem`). Only a fresh item has pieces; a note that is old, archived or held makes its
item `gone`.
_Avoid_: document, entry

**Heading path**:
The headings above a piece, outer first ("Billing > Refunds"); searched above the piece's text
and shown with a hit (`KnowledgePiece.heading_path`).
_Avoid_: breadcrumb, section path

**Parser**, **Chunker**, **Enricher**:
The three plugin kinds of the index job (`MishkaAutomation.Knowledge.Parser`, `.Chunker`,
`.Enricher`): what reads a media type into blocks, what cuts blocks into pieces, and what adds
facts (summary, language, tags, private shapes). "Cut" in UI text, never "chunk". The AI part's
enricher asks the site's model for a captured note's summary and tags ("Summary by the model");
without an answer the note has its first lines ("First lines kept").
_Avoid_: loader, splitter, extractor

**Cleaner**, **Left out**:
The plugin kind that takes what says nothing out of a captured text before it is kept (`MishkaAutomation.Knowledge.Cleaner`), and
what it took, each block with its reason, kept with the note's version so a person can bring it back. "Left out" in UI text, never
"removed" or "deleted".
_Avoid_: filter, sanitizer, boilerplate

**Held back (an item)**:
An item that failed because its text holds a private shape (a key, an email address, a phone
number) and nobody said it may be found; "Index it anyway" lets it be.
Not a Held note, which waits before it is kept.
_Avoid_: quarantined, redacted, blocked

**Reader (of a search)**:
Who a search reads as: a person, one site, and what a run adds (its project, workflow, run and
step), with the memories the person may read (`MishkaAutomation.Knowledge.Reader`). A master
names the site; a search never ranks across sites.
_Avoid_: searcher, context, scope (a note's scope is another thing)

**Arm (of search)**:
One retriever of a search: `words` (full text) today, `meaning` with embeddings, or an
extension's (`MishkaAutomation.Knowledge.Retriever`, `"knowledge:retrievers"`). Every arm reads
through the reader's filter; their answers are fused.
_Avoid_: engine, backend, index (that is the job that cuts pieces)

**Hit**, **Citation**:
A hit is one item a search found, with its best passages, score and scope; its citation names
where it came from: the title, the source, the note and its version or the address, the piece's
place and the passage.
_Avoid_: result (alone), match, reference

**Source (of an ask)**:
One numbered passage `knowledge.ask` answers (`MishkaAutomation.Knowledge.ask/3`): a hit's best
passage with its citation, `n` from 1, best first. The written answer (the AI step, #247) names
its sources by `n`. Not a Source of Knowledge, which hands text to the index.
_Avoid_: reference, footnote

**Looked in**:
How many pieces of each scope matched a search, before the limit (step, run, workflow, project,
site, personal); the board shows it under the hits.
_Avoid_: facets, counts (alone)

**Strength**:
How much of the question an arm says a piece answers, 0 to 1 (its `:strength` metadata): the
words arm's coverage (the part of the question's words it holds), the meaning arm's closeness
against the background. Fusion weighs each arm's place by it (`Search.fuse/2`).
_Avoid_: similarity (the raw cosine), relevance (the hit's score)

**Background**:
A question's similarity to an average piece of a space: its cosine to the space's centre
(`Spaces.centre/1`, `Retriever.Meaning.background/2`), what the meaning arm's strength and floor
are measured against.
_Avoid_: baseline, threshold (the floor is the site's setting)

**Score** (of a hit):
How well a hit answers its question, 0 to 1, from its arms' strengths and weights, not its place.
_Avoid_: rank, RRF score (the fused sum that orders hits)

**Meaning path**:
How the meaning arm reads a space (`Retriever.Meaning.path/3`): `:exact`, the reader's filter on
each vector's piece and an exact sort, up to 20,000 vectors or for a run's narrow search; `:index`,
the space's HNSW index alone, its candidates then read through the filter (#245).
_Avoid_: strategy, mode (search's own word: words or hybrid)

**Piece**:
A part of an item's text, about 300 tokens, with its place and heading path
(`KnowledgePiece`, hash-partitioned by site); search finds pieces and answers items.
_Avoid_: chunk (in UI text), fragment, segment, passage (that is the text a hit shows)

**Embedder**:
A plugin that turns texts into vectors. A site needs none: search is then full text only.
_Avoid_: embedding provider, vectorizer, model (alone)

**Space**:
The vectors of one embedder model on one site (`MishkaAutomation.KnowledgeSpace`: `building`,
`live`, `retired`). A site's first space is live at once and fills; a change of model builds a new
space beside the live one, and the swap makes it live in one update. A person starts, changes
and turns it off in Settings, Knowledge, after seeing what it costs.
_Avoid_: index, collection, embedding version

**Piece state**:
What a note's piece is to search, as its table on the note's page shows it: `done` (embedded in
the live space), `embedding` (waiting for its batch) or `full text` (the site embeds nothing).
_Avoid_: vector status, indexed (for embedded)

**Hybrid search**:
A search that fuses the `words` arm with the `meaning` arm (vectors of the live space) by
reciprocal rank fusion; each hit says each arm's share. With no live space search is `words`.
_Avoid_: semantic search, vector search (for the whole), RAG

**Reader**:
Who a search runs for: the person, the site, and what a run adds (its project, workflow, run and
step). Every search has one.
_Avoid_: caller (that is where the search came from), user, actor

**Reach**:
The tags on a piece that say who may find it (`public`, `permission:<name>`, `user:<id>`),
filtered before ranking; the source's own policy still decides after.
_Avoid_: ACL, visibility, access list

**Hit**:
One item a search answers, with its best passages, its score split into meaning and exact words,
and its citation.
_Avoid_: result (in code), match, document

**Share request**:
A note asking for a wider scope; a person approves it, as far as asked or narrower, or keeps it
narrow.
_Avoid_: promotion, publish request, approval (that is a decision card's)

**Lesson**:
A note of the kind Lesson: a reviewer's reason, kept from a rejected or sent back draft when "Keep
this as a lesson" was on (`Knowledge.Lesson`), or one sentence the lesson writer made of what was refused or repaired.
It waits for a person, and until then nobody is given it. An
approved one is read by every AI step and coding task in its reach that does not turn lessons off, the nearest first, twenty
at most and no more letters than the site's limit (`Learning.LessonReach`).
_Avoid_: feedback, learning, rule, instruction

**Lesson writer**:
The model job `lesson_writer`, and what asks it (`Learning.Writer`): it reads a repaired check, or what people said at the
night, and writes one short lesson. It only proposes.
_Avoid_: teacher, judge (that one says whether an answer is good)

**Repaired check**:
A check that failed in one round of some work and passed in a later one (`Learning.Repair`).
_Avoid_: fix (that is the change), finding (that is one thing a check found)

**Evidence (of a lesson)**:
What a lesson rests on: the answers people refused and the repaired checks (`LessonEvidence`). It is only ever added to, and
says whether the work had read words from outside the site.
_Avoid_: source, proof, example

**Review (of the lesson writer)**:
One question to the lesson writer, or one that was not asked, with what came of it and why (`LessonReview`).
_Avoid_: check, grading

**Reach (of a lesson)**:
Where a lesson is read: its step, its workflow, the repository it came from, its project or the whole site. It is the note's
scope, picked by who approves it.
_Avoid_: target, audience, level

**Who can find it** (of a note):
The Note page's answer, for each kind of reader (its own scope, its project's workflows, another
project, a person in none of its projects, another site), whether a search of theirs returns the
note: asked of the database with search's own filter and the note's read rule, over its pieces.
_Avoid_: visibility, audience

**Usual place** (of a note):
Where the note usually came among a run's search hits (the average of its reads' `rank`), shown
as 1st, 2nd, 3rd; "n/a" before a run read it.
_Avoid_: position, rank (that is one read's)

**Marked old**:
A note search no longer returns, by hand (Mark it old, with an optional reason) or at its end
date; its versions and past runs' reads stay. Mark it fresh brings it back.
_Avoid_: stale (that is an item's mark), expired, deprecated

## AI

**Agent step**:
An `ai.agent` step: a model given a goal and some of the hub's tools, calling them for a few
rounds as the person who started the run (ADR 0043).
_Avoid_: bot, autonomous agent, assistant

**Assistant** (of the workflow builder):
What a person talks to about a workflow's draft. One message is one run with one agent step, as that
person, and it changes that draft alone (ADR 0053). What it says it changed is computed.
_Avoid_: copilot, chatbot, AI agent

**Whole** (of a draft an agent changed):
The draft all ops of one call leave together (`MishkaAutomation.Builder.Whole`). What has one right answer is
**mended** and named in the call's answer; what the person should still hear is **left**.
_Avoid_: repaired, auto-fixed

**Start that stands alone**:
A start whose group holds no step and no pipe leaves it, while other groups hold steps. A run begins at the first of
them all the same, marked "Starts here".
_Avoid_: orphan start, disconnected trigger

**Talk**:
What was asked of the assistant about one workflow and what it answered
(`MishkaAutomation.AssistantMessage`). Whoever may edit the workflow reads it and may clear it.
_Avoid_: chat, thread, conversation history

**Revision** (of a talk):
An answer of the assistant that changed the document, numbered from the talk's first (`r14`). Restore takes it back; it
keeps its number.
_Avoid_: version (that is a published workflow), step of History

**Turn** (of an agent step):
One model call and the tools it asked for, kept as a `MishkaAutomation.AgentTurn` row; drawn on
One run's Turns tab.
_Avoid_: round trip, iteration, message

**Tool review**:
The decision card an agent step opens when a tool asks first; rejected or expired, the agent is
told no and goes on (`on_reject: "told"`).
_Avoid_: tool approval, permission prompt

**What it hands the tool**:
The values a "Use a CMS tool" step gives its tool, filled from the run, as the tool will save them;
the card of its question says them, also when the workflow's level asked, and a yes is for these
values only (`MishkaAutomation.Tools.Handed`). A message or a web request says **What it sends**.
_Avoid_: payload, parameters

**Cap** (of an agent step):
The limit that ends the step `capped`: its rounds, tool calls, minutes or cost.
_Avoid_: quota, budget (that is the person's)

**Model provider** (a **provider** on the pages):
A row of the site that answers AI steps (`MishkaAutomation.ModelProvider`): its kind (a plugin on
`"automation:models"`), address, wire, keys and models. "Connected" once it has what its kind
needs: a key, an address, or both.
_Avoid_: vendor, backend, LLM (alone), integration

**Kind** (of a provider):
The plugin a provider row is made from (`MishkaAutomation.AI.Provider`): Anthropic, OpenAI,
Google, a model on your server, another compatible address, or a developer's own.
_Avoid_: type, driver, adapter

**Wire**:
The request shape a provider's address speaks: `anthropic`, `openai_chat`, `openai_responses` or
`google`.
_Avoid_: protocol, API style, format

**Model**:
A row of a provider (`MishkaAutomation.Model`), one its plugin lists or one added by hand by its
id; a site may turn it off.
_Avoid_: engine, LLM, version

**Job** (of a model):
What an AI step names instead of a model (`MishkaAutomation.AI.Job`): Default, Fast and cheap,
Writing, Hardest, Judge, or a plugin's own. A site's job row says which model does it.
_Avoid_: role, task, preset, tier

**Effort**:
How hard a job's model thinks: low, medium, high or max (1 to 4 on the page).
_Avoid_: reasoning level, thinking budget, temperature

**Fallback** (of a job):
The model a job uses when its own cannot answer (off, its provider off or with no key, no key
for a run nobody started), or "stop". People read "second model". One that did not pass Safety is **left out**: it
answers nothing, as if the job said "stop" (ADR 0091). Not a workflow group's fallback.
_Avoid_: backup, spare model, secondary

**Conformance test**:
The check a model passes before it may take a job (its `conformance_at`; #263): it answers in
the shapes Automation needs on its provider's wire. Pages call it "the provider test".
_Avoid_: health check, smoke test, validation

**Model call**:
One request to a model through `MishkaAutomation.AI.Call` (#256): text, a typed answer or a
stream, with the site's key, its provider's headers and limits, and one usage row.
_Avoid_: completion, prompt, inference, LLM call

**Session id** (of a model call):
The stable id a provider's session header carries (`x-opencode-session`): the same for every
call of one step of a run, or of one conversation.
_Avoid_: request id, trace id

**Spare key**:
A provider's key with the use "spare": tried only after the provider refused the others or held
them over their limit.
_Avoid_: backup key, fallback key

**AI step** (the one-call ones):
A step whose model answers in one call (#259): Write with a model (`ai.generate`, text), Read
fields with a model (`ai.extract`, a typed object) and Sort with a model (`ai.classify`, one of
its labels). Each names a job or a model, its instructions and its prompt; it changes nothing but
spends. `ai.agent` (#260) is the step of many turns; Compare models (`ai.compare`, #261) makes
several calls and a judge's.
_Avoid_: LLM step, prompt step, AI action

**Compare models** (`ai.compare`, #261):
The step that asks two or three candidates the same prompt at once, then has the judge pick the
best and rank them. Its outcomes are `ok`, `unknown` (the judge could not judge, or the site has
no judge) and `refused` (the judge would grade a model it compares, or every candidate refused).
_Avoid_: A/B step, vote, ensemble

**Candidate** (of a Compare models step):
One of the models it compares: a job of the site or one of its models. A candidate that is
refused, fails or does not answer is left out and named, and the rest are judged.
_Avoid_: contestant, variant, writer (the Writing job is another thing)

**Judge**:
The site's `judge` job, the model that reads the candidates' answers by letter (A, B, C, in an
order kept for one step run) and answers a typed verdict: the winner, the ranking, why
(`MishkaAutomation.AI.Judge`). It never uses a model a candidate uses, as its model or its
fallback: a model that grades its own work passes too much. The same job reads the **judged rules** of
the evals.
_Avoid_: grader (an Evals grader is #43's), referee, reviewer

**Verdict**:
What the judge answers (`MishkaAutomation.AI.Judge.Verdict`): `winner`, `ranking` (each letter
once, the winner first) and `why`.
_Avoid_: score, grade, result

**Label** (of a Sort with a model step):
One answer the step may give: a key and what it means. Each label is an outcome of the step, with
a pipe of its own, beside `unsure` and `refused`.
_Avoid_: class, category, tag (a note's tag is another thing)

**Shape** (of a Read fields with a model step):
What the answer must hold: the fields a person adds (a name, a kind, whether it is needed, a help
line), or a guarded_struct module an extension names. An answer that does not fit is asked once
more, then takes `invalid`.
_Avoid_: schema (on a page), template, form

**Theme**:
The rows a site looks by: its stylesheets, JS hooks, components, layouts, error pages, head code,
redirects, translations and pages, and what an extension adds (`MishkaAutomation.Theme`). Each kind is
a **theme part**, a plugin.
_Avoid_: template (a workflow's), skin, design

**Theme bundle**:
A theme as it travels between two sites: one JSON object in which every link is a name, with what was
left out and why. It is data; nothing in it runs when it is read.
_Avoid_: export file, package, backup

**Theme import**:
One theme brought to a site: held while nobody published it, then published or undone, each time all of
it or nothing.
_Avoid_: sync, migration, restore

**Stable prefix**:
What an AI step sends first and the same in every run (its task, instructions and skills), so the
provider's prompt cache reads it; the run's values come last, in the prompt.
_Avoid_: system message (alone), header, preamble

**Skill**:
A folder with a `SKILL.md`: front matter (`name`, the folder's name; `description`, when it
loads) and instructions an AI step or, later, a bot names in its `skills` setting, with optional
files `SKILL.md` points to. A site's own, a global one every site reads, or a plugin's (global and
read-only). Only `SKILL.md` goes in the stable prefix; another file is read when the model asks.
_Avoid_: prompt template, macro, recipe, plugin (a plugin may ship skills)

**Category (of a skill)**:
What the Library's Skills are sorted by: Writing, Engineering and Support, those a site added, a
master's for every site, and the ones plugins' skills name. It only sorts: who may use a skill and
what a model reads stay the same. A hidden one is offered to no new skill and keeps those it has.
_Avoid_: shelf (of step types), tag, group, folder (a skill is one)

**Who may use a skill**:
Which workflows may start to name it: every one, those of some projects, or its owner's. It is
asked where a skill is picked and at a publish, so a workflow that uses it already goes on.
_Avoid_: skill permission (it opens no page and reads nothing)

**Skill version**:
One upload of a skill's folder: a draft, live (the one steps send) or replaced. Going live is one
action, and the live version before it is replaced. A run keeps the one live when it started; an
older one comes back as a copy, a new version.
_Avoid_: revision, release, draft (alone)

**Skill use**:
One step's visit in a run that names a skill: whether it was loaded or off, the version sent, the
files it read and the tokens.
The Library's counts (the steps that used it, the share of their runs that loaded it) are read
from them.
_Avoid_: load count, hit, call

**Stand-in provider**:
The test kit's local model provider (`MishkaAutomation.Test.AIStandIn`): it answers scripted
turns or recorded answers on both wires, so a test calls a model through ReqLLM with no key.
_Avoid_: mock, fake server, stub
