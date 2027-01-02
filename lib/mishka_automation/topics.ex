# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Topics do
  @moduledoc """
  The one module that names Automation's live topics (#76), so a page follows what its resources
  broadcast without spelling a topic. Each is in mishka_gervaz's realtime shape, as the resources'
  `Ash.Notifier.PubSub` publish them; a page hands the site's ones to
  `MishkaAutomationWeb.Live.follow/2`:

      Live.follow(socket, &Topics.runs/1)

  | #76 name | Function | Topic |
  |---|---|---|
  | `hub` | `hub/1` | `automation:hub_clients:<site>:created`, `…:updated`, `automation:hub_call:<site>:created`, `…:updated`, `automation:hub_servers:<site>:created`, `…:updated` |
  | `hub_mcps` | `hub_mcps/1` | `automation:hub_mcps:<site>:created`, `…:updated`, `…:destroyed` (the MCPs a site made, #188) |
  | open sites | `hub_open_sites/0` | `automation:settings:all` (`{:automation_settings, nil, key}`; the sites a master closed to MCPs without sign-in, #188 stage 7) |
  | `runs` | `runs/1` | `automation:run:<site>:created`, `…:updated` (`runs(nil)`: every site's) |
  | `run:{id}` | `run/1` | `automation:run:<id>`, `automation:step_run:<id>`, `automation:branch:<id>`, `automation:run_event:<id>` |
  | `{site}:events` | `events/1` | `automation:<site>:events` (each agent receipt saved, `MishkaAutomation.Receipt`) |
  | `{site}:bots` | `bots/1` | `automation:<site>:bots` (a bot, a team, an item of its mailbox, a hold, or a site's account or room on a chat platform changed, #38) |
  | `{site}:agents` | `coding/1` | `automation:<site>:agents` (a machine, a task, a host the box may reach, or a line, message or round of checks of a task changed, #40) |
  | `{site}:spend` | `spend/1` | `automation:<site>:spend` (each usage row kept, `MishkaAutomation.Usage`, #257) |
  | `budgets` | `budgets/1` | `automation:budget:<site>:changed` (a budget set, changed or removed, #267) |
  | `log` | `log/1` | `automation:run_event:<site>:created` (every line a site's runs write) |
  | `workflows` | `workflows/1` | `automation:workflow:<site>:created`, `…:updated`, `…:destroyed` |
  | one workflow | `workflow/1` | `automation:workflow:<id>`, `automation:version:<id>:published` |
  | `cards` | `cards/1` | `automation:wait:<site>:changed` |
  | `signals` | `signals/1` | `automation:signal:<site>:created` (written by the triggers' signals) |
  | `projects` | `projects/1` | `automation:project:<site>:changed` |
  | `members` | `members/1` | `automation:project_member:<site>:changed` |
  | `removals` | `removals/1` | `automation:removal:<site>:changed` |
  | `people` | `people/1` | `automation:people:<site>:changed` (an account of the site written, its CMS permissions included, `MishkaAutomation.Hooks.PeoplePermissions`) |
  | `people_tiles` | `people_tiles/1` | `automation:people_tiles:<site>` (`automation:people_tiles:all` for All sites): the numbers at the top of People, computed once for every reader (`{:people_tiles, site_id, numbers}`, `MishkaAutomation.People.Tiles`) |
  | `triggers` | `triggers/1` | `automation:trigger:<workflow_id>` (written by the triggers) |
  | `alerts` | `alerts/1` | `automation:alert:<site>:changed` (made, muted, snoozed, deleted, or telling) |
  | `connections` | `connections/1` | `automation:connection:<site>:created`, `…:updated`, `…:destroyed` |
  | `{site}:connections` | `provider_tests/1` | `automation:<site>:connections` (a model provider's conformance test: its three steps, each check, its end, `{:automation_conformance, provider_id, event}`, #263) |
  | the assistant's talk | `assistant/1` | `automation:assistant:<document_id>` (a message kept, a change that landed, an answer ended, the talk cleared, `MishkaAutomation.AssistantMessage`, #323) |
  | `channels` | `channels/1` | `automation:channel:<site>:created`, `…:updated`, `…:destroyed` |
  | `skills` | `skills/1` | `automation:skill:<site>:created`, `…:updated`, `…:destroyed` |
  | `skill_categories` | `skill_categories/1` | `automation:skill_category:<site>:changed`, `automation:skill_category_order:<site>:changed` (`MishkaAutomation.Skills.Categories`) |
  | `skill_uses` | `skill_uses/1` | `automation:skill_use:<site>:recorded` |
  | step runs | `step_runs/1` | `automation:step_run:<site>:created`, `…:updated` (every step of a site's runs) |
  | step type switches | `step_type_switches/1` | `automation:step_type_switch:<site>:changed` (a step type turned off or on, `MishkaAutomation.StepTypeSwitch`) |
  | block rules | `block_rules/1` | `automation:block_rule:<site>:changed` (a rule of the blocklist added or lifted) |
  | `templates` | `templates/1` | `automation:template:<site>:changed` |
  | `memory` | `memory/1` | `automation:memory:<site>:level` (each busy site's live memory-run numbers, each second, `MishkaAutomation.Memory.Level`) and `automation:memory_action:<site>:created` (each press of a memory control) |
  | one log export | `log_export/1` | `automation:log_export:<id>` (its file's progress and its end, for its maker's page) |
  | one ledger export | `ledger_export/1` | `automation:ledger_export:<id>` (the level history file's progress and its end) |
  | level cards | `level_cards/1` | `automation:wait:level:<site>:changed` (only the requests to go up, `MishkaAutomation.Resources.Fragments.LevelRequestTable`) |
  | level changes | `level_changes/1` | `automation:level_change:<site>:created` (each entry of the level history, `MishkaAutomation.Resources.Fragments.LevelChangeTable`) |

  A master on All sites follows every active site's topics (`LivePage.follow/3` calls the
  function once per site), so no topic here spans every site but `runs(nil)` and `workflows(nil)`,
  which the builder and gervaz's tables read.
  """

  @doc """
  The MCP hub of a site: its clients made or changed (`automation:hub_clients:<site>:created`,
  `…:updated`), its calls written or settled (`automation:hub_call:<site>:created`,
  `…:updated`) and its outside servers added or changed (`automation:hub_servers:<site>:created`,
  `…:updated`). `nil` is every site's.
  """
  @spec hub(String.t() | nil) :: [String.t()]
  def hub(site_id),
    do:
      hub_clients(site_id) ++
        site(site_id, "automation:hub_call", ~w(created updated)) ++ hub_servers(site_id)

  @doc "The agent keys and the browser sign-ins of a site's MCP hub, made or changed. `nil` is every site's."
  @spec hub_clients(String.t() | nil) :: [String.t()]
  def hub_clients(site_id), do: site(site_id, "automation:hub_clients", ~w(created updated))

  @doc """
  The outside servers of a site's MCP hub: added, or changed, their tools read again and a health
  check among it. `nil` is every site's.
  """
  @spec hub_servers(String.t() | nil) :: [String.t()]
  def hub_servers(site_id), do: site(site_id, "automation:hub_servers", ~w(created updated))

  @doc """
  The MCPs a site made on its hub (`MishkaAutomation.HubMcp`): made, changed, paused, resumed or
  removed. `nil` is every site's.
  """
  @spec hub_mcps(String.t() | nil) :: [String.t()]
  def hub_mcps(site_id), do: site(site_id, "automation:hub_mcps", ~w(created updated destroyed))

  @doc """
  The sites a master closed to MCPs without sign-in (#188 stage 7,
  `MishkaAutomation.Hub.Open.closed_key/0`), saved for every site: All sites' settings topic, on
  which `MishkaAutomation.Settings.Store` announces `{:automation_settings, nil, key}`.
  """
  @spec hub_open_sites() :: [String.t()]
  def hub_open_sites, do: MishkaAutomation.Settings.Store.topics(nil)

  @doc """
  The people on the lists of a site's MCPs (`MishkaAutomation.HubMcpPerson`): put on or taken
  off. `nil` is every site's.
  """
  @spec hub_mcp_people(String.t() | nil) :: [String.t()]
  def hub_mcp_people(site_id),
    do: site(site_id, "automation:hub_mcp_people", ~w(created destroyed))

  @doc """
  The hub's rules of a site (#193, `MishkaAutomation.Hub.Rules`): one rule added or taken away
  for the site, its MCPs or its keys, as `{:hub_rules, site_id, source}`; then All sites', whose
  rules every site reads. `nil` is only All sites'.
  """
  @spec hub_rules(String.t() | nil) :: [String.t()]
  def hub_rules(nil), do: ["automation:hub_rules:all"]
  def hub_rules(site_id), do: ["automation:hub_rules:" <> site_id, "automation:hub_rules:all"]

  @doc "The runs of a site: created and updated. `nil` is every site's."
  @spec runs(String.t() | nil) :: [String.t()]
  def runs(site_id), do: site(site_id, "automation:run", ~w(created updated))

  @doc "One run's own row, without its steps, for a page that only says where the run stands."
  @spec run_row(String.t()) :: [String.t()]
  def run_row(run_id), do: ["automation:run:#{run_id}"]

  @doc """
  Everything one run's page follows: the run, its step runs, its branches and its lines. Work outside the
  run it waits for says on the first that it moved (`MishkaAutomation.CodingTask`), and the page reads again.
  """
  @spec run(String.t()) :: [String.t()]
  def run(run_id) do
    run_row(run_id) ++
      ["automation:step_run:#{run_id}", "automation:branch:#{run_id}", run_events(run_id)]
  end

  @doc """
  An agent step's turns in a run (`MishkaAutomation.AgentTurn`, #260): each turn as it is kept,
  and the text of a turn while its model writes it (`{:agent_text, %{step_id:, visit:, turn:,
  text:}}`).
  """
  @spec agent(String.t()) :: String.t()
  def agent(run_id), do: "automation:agent:#{run_id}"

  @doc """
  The talk with the assistant about a document (`MishkaAutomation.AssistantMessage`, #323): each
  message kept, each change of it that landed and how it ended.
  """
  @spec assistant(String.t()) :: [String.t()]
  def assistant(document_id), do: ["automation:assistant:#{document_id}"]

  @doc "The lines of a run's journal and of its steps' logs (`MishkaAutomation.RunEvent`)."
  @spec run_events(String.t()) :: String.t()
  def run_events(run_id), do: "automation:run_event:#{run_id}"

  @doc "Every line the runs of a site write in their journals and logs: the Control room's log."
  @spec log(String.t()) :: [String.t()]
  def log(site_id), do: ["automation:run_event:#{site_id}:created"]

  @doc """
  The events topic of a site (#76): each agent receipt saved or saved again with a late stage
  (`MishkaAutomation.Receipt`), the receipt as the notification's data.
  """
  @spec events(String.t()) :: [String.t()]
  def events(site_id), do: ["automation:#{site_id}:events"]

  @doc """
  The bots, the teams and the chats of a site (#38, #76), one topic for its five pages. A resource
  publishes each change there under the name of what changed, `"bot"`, `"team"`, `"item"`, `"hold"`,
  `"account"`, `"room"` or `"delivery"`, its record as the notification's data:

      publish_all :update, [[nil, :site_id], "bots"], event: "bot"

  `nil` is every site's.
  """
  @spec bots(String.t() | nil) :: [String.t()]
  def bots(nil), do: ["automation:bots"]
  def bots(site_id), do: ["automation:#{site_id}:bots"]

  @doc """
  The coding agents of a site (#40, #76), one topic for its three pages. A resource publishes each
  change there under the name of what changed, `"machine"` (paired, connected, idle, paused or
  unpaired, too), `"task"`, `"line"` or `"message"`, its record as the notification's data;
  a round of checks, `"submit"`, comes as its ids and state alone (`MishkaAutomation.CodingSubmit`):

      publish_all :update, [[nil, :site_id], "agents"], event: "machine"

  `nil` is every site's, for a master on All sites.
  """
  @spec coding(String.t() | nil) :: [String.t()]
  def coding(nil), do: ["automation:agents"]
  def coding(site_id), do: ["automation:#{site_id}:agents"]

  @doc """
  The spend of a site (#257): each usage row kept once (`MishkaAutomation.Spend.record/1`), the
  row as the notification's data. `nil` is every site's.
  """
  @spec spend(String.t() | nil) :: [String.t()]
  def spend(nil), do: ["automation:spend"]
  def spend(site_id), do: ["automation:#{site_id}:spend"]

  @doc "The workflows of a site: created, updated and destroyed. `nil` is every site's."
  @spec workflows(String.t() | nil) :: [String.t()]
  def workflows(site_id), do: site(site_id, "automation:workflow", ~w(created updated destroyed))

  @doc "One workflow's page: the workflow, and each version published."
  @spec workflow(String.t()) :: [String.t()]
  def workflow(workflow_id),
    do: ["automation:workflow:#{workflow_id}", "automation:version:#{workflow_id}:published"]

  @doc "The budgets of a site: one set, changed or removed."
  @spec budgets(String.t()) :: [String.t()]
  def budgets(site_id), do: ["automation:budget:#{site_id}:changed"]

  @doc "The decision cards of a site: a card made, answered or expired."
  @spec cards(String.t()) :: [String.t()]
  def cards(site_id), do: ["automation:wait:#{site_id}:changed"]

  @doc "The same of one run, for a page that shows the card its run waits on."
  @spec cards_of_run(String.t()) :: [String.t()]
  def cards_of_run(run_id), do: ["automation:wait:run:#{run_id}"]

  @doc "The blocklist of a site (`MishkaAutomation.BlockRule`): a rule added or lifted."
  @spec block_rules(String.t()) :: [String.t()]
  def block_rules(site_id), do: ["automation:block_rule:#{site_id}:changed"]

  @doc "The signals a site stored, as they arrive; every site's with nil."
  @spec signals(String.t() | nil) :: [String.t()]
  def signals(nil), do: ["automation:signal:created"]
  def signals(site_id), do: ["automation:signal:#{site_id}:created"]

  @doc """
  The bulk works of one person (`MishkaAutomation.BulkWork`): each step is heard as
  `{:bulk_moved, work_id}`.
  """
  @spec bulk(String.t()) :: String.t()
  def bulk(user_id), do: "automation:bulk:" <> user_id

  @doc "The projects of a site: one made, renamed or deleted."
  @spec projects(String.t()) :: [String.t()]
  def projects(site_id), do: ["automation:project:#{site_id}:changed"]

  @doc "The roles of a site's people in its projects: one given, changed or taken away."
  @spec members(String.t()) :: [String.t()]
  def members(site_id), do: ["automation:project_member:#{site_id}:changed"]

  @doc "The people of a site removed from Automation, and their roles given back."
  @spec removals(String.t()) :: [String.t()]
  def removals(site_id), do: ["automation:removal:#{site_id}:changed"]

  @doc "The accounts of a site written, their CMS permissions included: who may open Automation."
  @spec people(String.t()) :: [String.t()]
  def people(site_id), do: ["automation:people:#{site_id}:changed"]

  @doc """
  The numbers at the top of People of a site (nil: All sites), computed once for every reader by
  `MishkaAutomation.People.Tiles`.
  """
  @spec people_tiles(String.t() | nil) :: String.t()
  def people_tiles(nil), do: "automation:people_tiles:all"
  def people_tiles(site_id), do: "automation:people_tiles:" <> site_id

  @doc "The triggers of one workflow: switched on or off, fired, changed."
  @spec triggers(String.t()) :: [String.t()]
  def triggers(workflow_id), do: ["automation:trigger:#{workflow_id}"]

  @doc "The saved and featured templates a site's gallery shows: made, changed or removed."
  @spec templates(String.t()) :: [String.t()]
  def templates(site_id), do: ["automation:template:#{site_id}:changed"]

  @doc """
  One export of the log (`MishkaAutomation.LogExport`): `"progress"` while its job writes the file
  (`%{id:, written:, count:}`), then `"build"` or `"fail"` once it ends (`%{id:, state:, count:,
  format:}`, never the file).
  """
  @spec log_export(String.t()) :: [String.t()]
  def log_export(export_id), do: ["automation:log_export:#{export_id}"]

  @doc """
  One export of the level history (`MishkaAutomation.LedgerExport`): `"progress"` while its job
  writes the file (`%{id:, written:, count:}`), then `"build"` or `"fail"` once it ends (`%{id:,
  state:, count:}`, never the file).
  """
  @spec ledger_export(String.t()) :: [String.t()]
  def ledger_export(export_id), do: ["automation:ledger_export:#{export_id}"]

  @doc "The requests to go up of a site (level cards only): opened, answered, taken back, put on record."
  @spec level_cards(String.t() | nil) :: [String.t()]
  def level_cards(nil), do: ["automation:wait:level:changed"]
  def level_cards(site_id), do: ["automation:wait:level:#{site_id}:changed"]

  @doc "The level history of a site: each raise, drop, refusal, answer taken back, request closed or expired."
  @spec level_changes(String.t() | nil) :: [String.t()]
  def level_changes(site_id), do: site(site_id, "automation:level_change", ["created"])

  @doc "The alerts on a site's log: one made, muted, snoozed or deleted, or one telling its people."
  @spec alerts(String.t()) :: [String.t()]
  def alerts(site_id), do: ["automation:alert:#{site_id}:changed"]

  @doc "A site's memory runs: their live numbers each second, and each press of their controls."
  @spec memory(String.t()) :: [String.t()]
  def memory(site_id),
    do: [
      MishkaAutomation.Memory.Level.topic(site_id),
      "automation:memory_action:#{site_id}:created"
    ]

  @doc "The connections of a site: made, updated and destroyed. `nil` is every site's."
  @spec connections(String.t() | nil) :: [String.t()]
  def connections(site_id),
    do: site(site_id, "automation:connection", ~w(created updated destroyed))

  @doc """
  The conformance tests of a site's model providers as they run ("Test it", #263): their steps,
  each check and their end, told as `{:automation_conformance, provider_id, event}`.
  """
  @spec provider_tests(String.t()) :: [String.t()]
  def provider_tests(site_id) when is_binary(site_id), do: ["automation:#{site_id}:connections"]

  @doc """
  The model providers of a site, their keys, their models and its jobs
  (`MishkaAutomation.ModelProvider`, `ModelProviderKey`, `Model`, `ModelJob`): each made, changed
  or removed. `nil` is every site's.
  """
  @spec models(String.t() | nil) :: [String.t()]
  def models(site_id) do
    ~w(automation:model_provider automation:model_provider_key automation:model)
    |> Enum.flat_map(&site(site_id, &1, ~w(created updated destroyed)))
    |> Kernel.++(site(site_id, "automation:model_job", ~w(created destroyed)))
  end

  @doc "The skills of a site, made, changed, published or removed. `nil` is every site's."
  @spec skills(String.t() | nil) :: [String.t()]
  def skills(site_id), do: site(site_id, "automation:skill", ~w(created updated destroyed))

  @doc "The categories of a site's skills, added, renamed, removed or arranged. `nil` is every site's."
  @spec skill_categories(String.t() | nil) :: [String.t()]
  def skill_categories(site_id) do
    ~w(automation:skill_category automation:skill_category_order)
    |> Enum.flat_map(&site(site_id, &1, ["changed"]))
  end

  @doc "Each use of a skill by a step of a site's runs (`MishkaAutomation.SkillUse`). `nil` is every site's."
  @spec skill_uses(String.t() | nil) :: [String.t()]
  def skill_uses(site_id), do: site(site_id, "automation:skill_use", ["recorded"])

  @doc "The chat channels a site made: made, updated and destroyed. `nil` is every site's."
  @spec channels(String.t() | nil) :: [String.t()]
  def channels(site_id), do: site(site_id, "automation:channel", ~w(created updated destroyed))

  @doc "The step runs of a site's runs: each made or changed. `nil` is every site's."
  @spec step_runs(String.t() | nil) :: [String.t()]
  def step_runs(site_id), do: site(site_id, "automation:step_run", ~w(created updated))

  @doc "The step types a site turned off or on again (`MishkaAutomation.StepTypeSwitch`)."
  @spec step_type_switches(String.t()) :: [String.t()]
  def step_type_switches(site_id), do: ["automation:step_type_switch:#{site_id}:changed"]

  @doc "The calls of one connection (`MishkaAutomation.ConnectionCall`), as each one is kept."
  @spec connection_calls(String.t()) :: [String.t()]
  def connection_calls(connection_id), do: ["automation:connection_call:#{connection_id}"]

  @doc "The calls through the site's MCP hub (`MishkaAutomation.HubCall`), each made or changed. `nil` is every site's."
  @spec hub_calls(String.t() | nil) :: [String.t()]
  def hub_calls(site_id), do: site(site_id, "automation:hub_call", ~w(created updated))

  @doc "The calls of the site's \"Use a CMS tool\" steps, each made or changed (`MishkaAutomation.Tools.Use`)."
  @spec tool_calls(String.t() | nil) :: [String.t()]
  def tool_calls(site_id), do: site(site_id, "automation:step_run", ["tool_called"])

  @doc """
  Knowledge of a site (#233): its notes and memories changed
  (`automation:knowledge_note:<site>:changed`, `automation:knowledge_memory:<site>:changed`) and
  its searches kept (`automation:knowledge_search:<site>:logged`) and its share requests
  (`automation:knowledge_share:<site>:changed`). `nil` is every site's.
  """
  @spec knowledge(String.t() | nil) :: [String.t()]
  def knowledge(site_id),
    do:
      site(site_id, "automation:knowledge_note", ~w(changed)) ++
        site(site_id, "automation:knowledge_memory", ~w(changed)) ++
        site(site_id, "automation:knowledge_search", ~w(logged)) ++
        site(site_id, "automation:knowledge_share", ~w(changed))

  @doc """
  The notes of a site alone (`automation:knowledge_note:<site>:changed`), for a page that only
  counts them (#62). `nil` is every site's.
  """
  @spec knowledge_notes(String.t() | nil) :: [String.t()]
  def knowledge_notes(site_id), do: site(site_id, "automation:knowledge_note", ~w(changed))

  @doc """
  The captures of a site (#237) and what moves their fourth step: a capture's step
  (`automation:knowledge_capture:<site>:changed`), a note's item indexed
  (`automation:knowledge_item:<site>:changed`) and the site's embedding space
  (`automation:knowledge_space:<site>:changed`). `nil` is every site's.
  """
  @spec knowledge_capture(String.t() | nil) :: [String.t()]
  def knowledge_capture(site_id),
    do:
      site(site_id, "automation:knowledge_capture", ~w(changed)) ++
        site(site_id, "automation:knowledge_item", ~w(changed)) ++
        site(site_id, "automation:knowledge_space", ~w(changed))

  @doc """
  What moves a note's pieces (#234, #236): an item cut again
  (`automation:knowledge_item:<site>:changed`) and a batch of the site's embedding space
  (`automation:knowledge_space:<site>:changed`). `nil` is every site's.
  """
  @spec knowledge_pieces(String.t() | nil) :: [String.t()]
  def knowledge_pieces(site_id),
    do:
      site(site_id, "automation:knowledge_item", ~w(changed)) ++
        site(site_id, "automation:knowledge_space", ~w(changed))

  @doc """
  The site's embedding spaces (`automation:knowledge_space:<site>:changed`): one started, a batch
  embedded, one swapped in, held or retired. Settings, Knowledge follows it (#236). `nil` is every
  site's.
  """
  @spec knowledge_spaces(String.t() | nil) :: [String.t()]
  def knowledge_spaces(site_id), do: site(site_id, "automation:knowledge_space", ~w(changed))

  @doc """
  What an eval suite's page follows (#242): the site's suites, cases, runs and the runs that wait to
  be read (`automation:eval_suite:<site>:changed`, `automation:eval_case:<site>:changed`,
  `automation:eval_run:<site>:changed`, `automation:eval_candidate:<site>:changed`). `nil` is every site's.
  """
  @spec eval(String.t() | nil) :: [String.t()]
  def eval(site_id),
    do:
      site(site_id, "automation:eval_suite", ~w(changed)) ++
        site(site_id, "automation:eval_case", ~w(changed)) ++
        site(site_id, "automation:eval_run", ~w(changed)) ++
        site(site_id, "automation:eval_candidate", ~w(changed))

  @doc """
  What the Evals page follows (#329): the suites, cases and runs of `eval/1`, the runs of every
  suite (`automation:eval_full_run:<site>:changed`) and the site's workflows, each of which with an
  AI step has a suite. `nil` is every site's.
  """
  @spec evals(String.t() | nil) :: [String.t()]
  def evals(site_id),
    do:
      eval(site_id) ++
        site(site_id, "automation:eval_full_run", ~w(changed)) ++ workflows(site_id)

  @doc """
  What Checks and learning follows by itself (#41): the site's runs, its cards and Knowledge's notes
  and share requests, which its lessons are. Its other sections name their own
  (`MishkaAutomation.Hooks.ChecksPage`).
  """
  @spec checks(String.t()) :: [String.t()]
  def checks(site_id), do: runs(site_id) ++ cards(site_id) ++ lessons(site_id)

  @doc """
  What the lessons of a site follow (#338): its notes, which they are, and its share requests, which
  approve them. `nil` is every site's.
  """
  @spec lessons(String.t() | nil) :: [String.t()]
  def lessons(site_id),
    do:
      site(site_id, "automation:knowledge_note", ~w(changed)) ++
        site(site_id, "automation:knowledge_share", ~w(changed))

  @doc """
  The eval runs of a site (#242), started, moved or ended: `automation:eval_run:<site>:changed`.
  What Knowledge's Evals button follows. `nil` is every site's.
  """
  @spec eval_runs(String.t() | nil) :: [String.t()]
  def eval_runs(site_id), do: site(site_id, "automation:eval_run", ~w(changed))

  @doc """
  The prompts a site runs in shadow (#339), started, moved or ended:
  `automation:prompt_shadow:<site>:changed`. `nil` is every site's.
  """
  @spec shadows(String.t() | nil) :: [String.t()]
  def shadows(site_id), do: site(site_id, "automation:prompt_shadow", ~w(changed))

  @doc """
  The versions that take a share of a site's runs beside the live one (#342), begun and ended:
  `automation:version_share:<site>:changed`. `nil` is every site's.
  """
  @spec shares(String.t() | nil) :: [String.t()]
  def shares(site_id), do: site(site_id, "automation:version_share", ~w(changed))

  @doc """
  What the checks found on the runs of a site (#337), new, marked or gone:
  `automation:finding:<site>:changed`. `nil` is every site's.
  """
  @spec findings(String.t() | nil) :: [String.t()]
  def findings(site_id), do: site(site_id, "automation:finding", ~w(changed))

  @doc """
  The sources of a site that capture by themselves (#238):
  `automation:knowledge_source:<site>:changed`. `nil` is every site's.
  """
  @spec knowledge_source(String.t() | nil) :: [String.t()]
  def knowledge_source(site_id), do: site(site_id, "automation:knowledge_source", ~w(changed))

  defp site(nil, prefix, events), do: Enum.map(events, &"#{prefix}:#{&1}")
  defp site(site_id, prefix, events), do: Enum.map(events, &"#{prefix}:#{site_id}:#{&1}")
end
