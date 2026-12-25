# 2026-12-23: small open issues (#74, #37, #64, #11)

## Done

- **#74, a reason for a stop.** `Settings.Installed.set/5` refuses to turn off a plugin that
  workflows use without a reason (`{:error, :reason}`); `Settings.Why` keeps who, when and why, and
  Settings, the plugin's page and an agent's switch all ask through it.
- **#37, the price list.** `Spend.Prices` reads the public list `llm_db` is made from once a day
  (`PriceList`, an AshOban trigger) and lays what changed over the built-in prices. A price typed on
  a model stays first. A failed refresh keeps the last prices and Trust and budgets says since when.
- **#64, the same call twice.** An outside agent names a call with a key: `key` on the `call_tool`
  door, `_meta["mishka.tools/key"]` on a full tool list, the third argument of `hub.call` in Lua.
  `HubClaim` holds a call that waits for a person too (`:asked`). See `docs/mcp-hub.md`, "A call sent
  again", and ADR 0044.
- **#11, the server stops in a step.** `Engine.Step` writes a step that must not repeat on its row
  (`StepRun` `:called`) just before the call, so the run that goes on does not call it again. A
  for-each with such a step in its body takes a branch per item. See
  `docs/when-a-step-runs-twice.md`.
- **Six faults from the round in Chrome.** A refused field keeps the focus (`Helpers.after_submit/3`:
  the browser gives the focus back after a submit, so the move comes on a message of its own, #182).
  Settings' cards follow their section's width (#31). A card opened by its link says its place (#148).
  The Rules tab counts again after each rule (#193). Overview and Workflows show a band while
  Automation is off (`MishkaAutomationWeb.Live.off/1`, #9). Five small words.
- **#347, a list of 1,000 items.** `limits.max_steps` is empty by default: the run's own line may make
  1,000 step runs and a list is held by its items limit (`Engine.Limits.step_runs/1`). A limit a
  workflow has still counts everything; the Audit's `list_less` says when it stops a shorter list.
- **#36, tools by meaning.** `Hub.ToolVectors` keeps each tool's vector on the node, by the site's
  space and the tool's text. `Catalog.search/4` is what an agent's search answers; `find/3` stays by
  words, with no call. The first search after a start is by words and starts the reading.
- **#357, starts wait for a refused connection.** `while_refused` on a workflow (`WorkflowSkips`):
  `:skip` stays the default, `:wait` holds its triggers' starts for the reason
  `WaitReason.Connection`. `Connection.Skips.needs/1` names the need from the workflow's row, for
  `Fire` and `StartRun`; `Skips.cleared/1` wakes them. ADR 0065. A new column.
  Starts that waited their turn when it was refused get the reason at the next release
  (`ReleaseHeld.refused_since/1`); a run by hand begins past them (`Fire.hold/2`, `held_by_hand`).
  `starts_refused` says when a workflow reads as failing for it: not once a start waits.
- **#345, a service that answers another way.** A step keeps the shape of its good answers
  (`Evals.AnswerShape`, `Check.AnswerShape`, `Builder.AnswerShapePart`) and a changed answer holds the run
  at that step. One card asks for the spell (`AnswerChange`, `Engine.ChangedAnswers`,
  `WaitReason.Answer`, ADR 0070): the check says so by two optional callbacks of `Evals.Grader`, `held/3` and
  `answered/3`, that `Engine.StepChecks` asks. `Needs.of_step/2` and `of_version/2` take the workflow.
- **#352, a master's tools.** `Catalog.above_site?/1`: the hub offers no tool that names no site.
- **A tool step's values.** `Tools.Arguments.wrong/3` checks names, needed inputs and written values
  against the tool's own schema, in `Workflow.Draft.definition/3`, so apply, the Audit, publish and
  the sandbox try say the same. A value from a path is judged by its name only.
- **#353, an email to people.** A step's one `to` takes `user:<id>`, `role:<name>` and `starter` beside
  an address (`StepType.SendEmail.Recipients`), one effect for each. A `made` line holds a mark of its
  address (`of`), so two answers at once write their own lines, and a master is "a master" in it.
  Two wishes of the assistant hold it (`Test.AssistantWishes`, `deepseek-v4.1-flash`, 4 calls each, under one
  cent together): `news_by_mail` wrote `starter`, the workflow's owner on a schedule, who need not be the one who
  asked. Its words and the step's say it exactly since, and the fresh `form_copy` names the person.
- **#32, #62, #176.** The bots a person owns are counted on People; whoever an agent key acts as is a
  person of the site (`People.Roster`), so an admin finds a buyer and their key.
- **#31.** "Who may use it" counts the live agent keys and the bots (`Settings.Roles`), live through the
  topics `hub_clients` and `bots`.
- **#192.** "N more categories" moves the focus to the first tile it brings (`Library.Page.paged/3`).
- **A called workflow that starts nothing** (archived, never published, gone; paused only waits).
  `Workflow.Called` reads it for the publish, the Audit (`called_stopped`), the questions before a
  pause or an archive, and the card. `WaitReason.Workflow` holds the caller's starts, and
  `Changes.CallersGoOn` wakes them when the called one is live again (ADR 0055).
- **Times name their zone.** `Run.Words.clock_of/2` and `When.text/2` on a workflow's page.
- **No builder link on a phone.** `Components.wide_only/0` on every one, the cards' pencil too.
- **What a step waits for.** `Run.StepWords` has the places `:called` and `:outside`; the canvas and the
  builder's Logs read the same facts.
- **Other names of a step.** `Plugins.asked_by/1` gives a module's key and its `asked_by/0`; the Library's
  entries carry it as `words`, which the builder's search reads from its version after 0.0.6-alpha.2.
- **#248 measured** on a quiet machine: `docs/knowledge.md`, "Measured".
- **One name for a tool.** `Tools.name_of/1` for every page, message and bell; sentences an agent acts on
  (the Audit, the hub's refusals) keep the id, since the agent types it.

- **What a card is about (#30).** `Decisions.Card` keeps `job_path`: the nearest `agent.session` step at or
  before the one that asks. An agent's own question has the path in its card.
- **A person's budget of a month (#32).** `People.Monthly` writes it with the role in one transaction. A cap
  of 0 is only for a person; `Spend.State.share/2` is the one percent, 100 for a cap of 0.
- **Addresses (#41).** `?finding=`, `?lesson=` and `?workflow=` of Checks and learning. The page tells its
  sections `{:closed, id}` when a window closed, so the address lets go of what it named.
- **What stops nothing (#56).** `Workflow.Page.advice/1` is the one list of the banner and the publish window.
- **Circles.** `Workflow.Circle` walks the live versions, a query a hop, no further than the site's limit.

## Tests

- `engine/server_stop_test.exs` kills the process trees of the queues and the engine at every step of
  a run. It and `engine/stop_race_test.exs` share `Test.RealQueues`: not sandboxed, so no other
  suite may use the same database. Run them with `--repeat-until-failure` after a change of the walker.
- `spend/prices_test.exs`, `hub_call_key_test.exs`, `plugin_page_test.exs`.
- `builder/settings_kept_test.exs` is one test for each step type and each template, so a failure
  names both.

## The host

New: `called_piece` on the step runs, `call_id` and an index on the hub's claims. Codegen, migrate and
restart. The price list has no table; its job starts with the restart.

## Open

- #9: the pages stay open while Automation is off, as #31 designs it (runs finish, cards wait). The
  issue's own test steps never asked for more.
- #37: what a bot spends (#58), and the level that drops after failed checks (#336, #41).
