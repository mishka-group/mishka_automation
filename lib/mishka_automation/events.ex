# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Events do
  @moduledoc """
  The one module that names Automation's mishka_installer events and the keys of its admin pages,
  so the code that fires an event, the hook that listens on it and the page that asks for its
  parts never spell the name twice. It holds names only, the way `MishkaAutomation.Topics` holds
  the live topics.

  ## Plugin kinds

  The event of each kind of plugin (`MishkaAutomation.Plugins`), handed the kind's core modules:

  | Function | Event |
  |---|---|
  | `step_types/0` | `"automation:step_types"` |
  | `group_modes/0` | `"automation:group_modes"` |
  | `join_rules/0` | `"automation:join_rules"` |
  | `failure_rules/0` | `"automation:failure_rules"` |
  | `fallbacks/0` | `"automation:fallbacks"` |
  | `step_families/0` | `"automation:step_families"` |
  | `card_classes/0` | `"automation:card_classes"` |
  | `connection_kinds/0` | `"automation:connection_kinds"` |
  | `trigger_types/0` | `"automation:trigger_types"` |
  | `templates/0` | `"automation:templates"` |
  | `pipe_kinds/0` | `"automation:pipe_kinds"` |
  | `pipe_colours/0` | `"automation:pipe_colours"` |
  | `risk_classes/0` | `"automation:risk_classes"` |
  | `wait_reasons/0` | `"automation:wait_reasons"` |
  | `script_languages/0` | `"automation:script_languages"` |
  | `models/0` | `"automation:models"` (the model providers) |
  | `model_jobs/0` | `"automation:model_jobs"` (the jobs a step names instead of a model) |
  | `ai_conformance/0` | `"automation:ai:conformance"` (the checks of the AI conformance test) |
  | `channel_platforms/0` | `"automation:channel:platforms"` (the chat platforms) |
  | `coding_agents/0` | `"automation:coding:agents"` (the coding agents) |
  | `coding_boxes/0` | `"automation:coding:boxes"` (the boxes a runner puts an agent in) |
  | `coding_checks/0` | `"automation:coding:checks"` (the checks of what an agent hands in) |
  | `coding_hosts/0` | `"automation:coding:hosts"` (where repositories and their issues are) |

  ## Other events

  | Function | Event | Fired by |
  |---|---|---|
  | `limits/0` | `"automation:limits"` | `MishkaAutomation.Settings.Defaults` |
  | `settings_limits/0` | `"automation:settings:limits"` | `MishkaAutomation.Settings.SiteLimits` |
  | `plugin_settings/0` | `"automation:plugin:settings"` | `MishkaAutomation.Settings.PluginSettings` |
  | `alert_deliver/0` | `"automation:alert:deliver"` | `MishkaAutomation.Alert.Deliver` |
  | `channels/0` | `"automation:channels"` | `MishkaAutomation.Settings.Channels` |
  | `bot_templates/0` | `"automation:bots:templates"` | `MishkaAutomation.Bots.Templates`: what a new bot or team starts from |
  | `channel_heard/0` | `"automation:channel:heard"` | `MishkaAutomation.Channels`: a chat platform told the site something; take it, or leave it to the next |
  | `channel_reply/0` | `"automation:channel:reply"` | `MishkaAutomation.Channels.Reply`: an answer is about to go out in a chat by itself; have it wait, or say nothing |
  | `channel_forget/0` | `"automation:channel:forget"` | `MishkaAutomation.Bots.Forget`: somebody in a chat asked to be forgotten; delete what a plugin keeps of them |
  | `trigger_events/0` | `"automation:trigger_events"` | `MishkaAutomation.Triggers.Events` |
  | `workflow_to_do/0` | `"automation:workflow:to_do"` | `MishkaAutomation.Workflow.ToDo` |
  | `export_columns/0` | `"automation:export:columns"` | `MishkaAutomation.Run.Export` |
  | `runs_filters/0` | `"automation:runs:filters"` | `MishkaAutomation.Run.List` |
  | `run_before_start/0` | `"automation:run:before_start"` | `MishkaAutomation.Engine.BeforeStart` |
  | `step_before_run/0` | `"automation:step:before_run"` | `MishkaAutomation.Engine.Hooks` |
  | `step_after_run/0` | `"automation:step:after_run"` | `MishkaAutomation.Engine.Hooks` |
  | `step_on_error/0` | `"automation:step:on_error"` | `MishkaAutomation.Engine.Hooks` |
  | `step_confidence/0` | `"automation:step:confidence"` | `MishkaAutomation.Trust.Gate` |
  | `tool_risks/0` | `"automation:tool_risks"` | `MishkaAutomation.Tools` |
  | `script_api/0` | `"automation:script_api"` | `MishkaAutomation.Script` |
  | `receipt_finished/0` | `"mishka_automation:receipt:finished"` | `MishkaAutomation.Receipts.Finished`: a saved receipt has its answer; a workflow may start on it, so its name begins as an extension's does, not as Automation's own plugin points |
  | `receipt_links/0` | `"automation:receipt:links"` | `MishkaAutomation.Receipts.Links` |
  | `event_write/0` | `"automation:event:write"` | `MishkaAutomation.Run.LogSources`: the sources an extension adds to the Control room's log for the kinds it writes |
  | `people_tiles/0` | `"automation:people:tiles"` | `MishkaAutomation.People.Tiles`: the numbers a plugin adds to the top of People |
  | `decision_answered/0` | `"automation:decision:answered"` | `MishkaAutomation.Decisions.Answered`: a person answered a card; react, and say on it what you did, never change the answer |
  | `decision_changed/0` | `"automation:decision:changed"` | `MishkaAutomation.Resources.Notifiers.CountCards`: a card waits, asks something else, was given, waited too long, ended, or waits again, after the commit; show it elsewhere, never answer it here |
  | `spend_recorded/0` | `"automation:spend:recorded"` | `MishkaAutomation.Spend`: each usage row kept, for a bill or an alert |
  | `drafter/0` | `"automation:drafter"` | `MishkaAutomation.Drafter`: the module that drafts a workflow from a person's words |
  | `ask/0` | `"automation:ask"` | `MishkaAutomation.Ask`: the module that answers `MishkaAutomation.ask/1` |
  | `ai_before_call/0` | `"automation:ai:before_call"` | the model call, Knowledge's embeds, reranks and recordings too: a plugin stops or changes a call before it is sent |
  | `ai_after_call/0` | `"automation:ai:after_call"` | the model call: a plugin reads its answer and usage |
  | `ai_tool_before_call/0` | `"automation:ai:tool:before_call"` | an agent step's tool call: a plugin refuses it or has a person asked first |
  | `guard_reader/0` | `"automation:guard:reader"` | `MishkaAutomation.Guard.Reader`: a plugin answers in the model's place for a Classify or Extract step that reads words from outside |
  | `lessons_pick/0` | `"automation:lessons:pick"` | `MishkaAutomation.Learning.LessonReach`: the approved lessons an AI step or a coding agent is about to read, before the limit: a plugin drops or reorders them |
  | `lessons_evidence/0` | `"automation:lessons:evidence"` | `MishkaAutomation.Learning.Repairs`: the repaired checks of one piece of work, before the lesson writer reads them: a plugin drops one or adds its own |
  | `ai_agent_before_end/0` | `"automation:ai:agent:before_end"` | an agent step whose model gave its last answer: a plugin has it look at one more thing first |
  | `budget_held/0` | `"automation:budget:held"` | the budget gate: a budget stopped a call, told once a period |
  | `budget_near/0` | `"automation:budget:near"` | the budget gate: a budget reached its warning line, told once a period |
  | `model_test/0` | `"automation:models:test"` | a provider's "Test it" job (`MishkaAutomation.ModelProvider` `:conform`): the AI plugin runs its conformance test |
  | `model_key_check/0` | `"automation:models:key_check"` | the Provider page's key window (`MishkaAutomation.Settings.ProviderKeys`): the AI plugin checks a typed key with one listing call before it is sealed |
  | `skills/0` | `"automation:skills"` | `MishkaAutomation.Skills`: an extension ships skills (folders or modules), shown as global, read-only skills under the category each names |

  ## The MCP hub's events

  The hub SDK (#169): every part of the hub another extension adds is a plugin on one of these.

  | Function | Event | Fired by |
  |---|---|---|
  | `hub_tools/0` | `"hub:tools"` | `MishkaAutomation.Hub.Catalog` |
  | `hub_groups/0` | `"hub:groups"` | `MishkaAutomation.Hub.Catalog` |
  | `hub_checks/0` | `"hub:checks"` | `MishkaAutomation.Hub.Call` |
  | `hub_rules/0` | `"hub:rules"` | `MishkaAutomation.Hub.Rules`: what an agent may not do (#193) |
  | `hub_sign_ins/0` | `"hub:sign_ins"` | `MishkaAutomation.Hub.Auth` (stage 5, #175) |
  | `hub_server_kinds/0` | `"hub:server_kinds"` | the outside servers (stage 13, #183) |
  | `hub_call_sinks/0` | `"hub:call_sinks"` | `MishkaAutomation.Hub.Call` |
  | `hub_sections/0` | `"hub:sections"` | the hub's pages (stages 11 and 12, #181, #182) |
  | `hub_connect/0` | `"hub:connect"` | `MishkaAutomation.Hub.Connect`: the agents the Connect lines are written for (#188) |
  | `hub_card/0` | `"hub:card"` | `MishkaAutomation.Hub.Call`: what the decision card of an Ask first call says it does (#215) |
  | `hub_open_gate/0` | `"hub:open_gate"` | `MishkaAutomation.Resources.Validations.HubMcpOpen`: whether a site may save an MCP open to anyone (ADR 0032) |
  | `hub_person_actions/0` | `"hub:person_actions"` | `MishkaAutomationWeb.Hub.PersonAccess`: the buttons of "MCPs they may use" on a person's Agent access (ADR 0033) |

  ## Knowledge's events

  Knowledge's SDK (#228): each moment another extension may change or refuse, as
  `docs/knowledge.md` lists them.

  | Function | Event | Fired by |
  |---|---|---|
  | `knowledge_note_before_save/0` | `"knowledge:note:before_save"` | `MishkaAutomation.Knowledge.BeforeSave`: hold a note for a person or refuse it |
  | `knowledge_sources/0` | `"knowledge:sources"` | `MishkaAutomation.Plugins`: the `:knowledge_sources` kind; a package that must not depend on Automation adds plain maps (`MishkaAutomation.Knowledge.Source`) |
  | `knowledge_parsers/0` | `"knowledge:parsers"` | `MishkaAutomation.Plugins`: the `:knowledge_parsers` kind |
  | `knowledge_cleaners/0` | `"knowledge:cleaners"` | `MishkaAutomation.Plugins`: the `:knowledge_cleaners` kind |
  | `knowledge_chunkers/0` | `"knowledge:chunkers"` | `MishkaAutomation.Plugins`: the `:knowledge_chunkers` kind |
  | `knowledge_enrichers/0` | `"knowledge:enrichers"` | `MishkaAutomation.Plugins`: the `:knowledge_enrichers` kind |
  | `knowledge_item_before_index/0` | `"knowledge:item:before_index"` | `MishkaAutomation.Knowledge.Index`: change an item's text or skip it with a reason |
  | `knowledge_item_indexed/0` | `"knowledge:item:indexed"` | `MishkaAutomation.Knowledge.Index`: an item was indexed; react, never change it |
  | `knowledge_retrievers/0` | `"knowledge:retrievers"` | `MishkaAutomation.Plugins`: the `:knowledge_retrievers` kind |
  | `knowledge_embedders/0` | `"knowledge:embedders"` | `MishkaAutomation.Plugins`: the `:knowledge_embedders` kind |
  | `knowledge_rerankers/0` | `"knowledge:rerankers"` | `MishkaAutomation.Plugins`: the `:knowledge_rerankers` kind (#243) |
  | `memory_systems/0` | `"automation:memory"` | `MishkaAutomation.Plugins`: the `:memory_systems` kind, a store that keeps a memory's pieces (#243) |
  | `knowledge_space_before_swap/0` | `"knowledge:space:before_swap"` | `MishkaAutomation.Knowledge.Embedding`: hold a new space before it goes live |
  | `knowledge_search_before/0` | `"knowledge:search:before"` | `MishkaAutomation.Knowledge.Search`: rewrite a question, lower its limit, or refuse it; a plugin that fails refuses the search, unless it exports `optional?/0` |
  | `knowledge_search_after/0` | `"knowledge:search:after"` | `MishkaAutomation.Knowledge.Search`: drop or annotate hits; an added one is read again as the reader; a plugin that fails refuses the search, unless it exports `optional?/0` |
  | `knowledge_sections/0` | `"knowledge:sections"` | the Knowledge page (#233): hide or reorder its sections, as `"hub:sections"` does the hub's |
  | `checks_sections/0` | `"checks:sections"` | Checks and learning (#41): hide or reorder its sections and tabs, as `"knowledge:sections"` does Knowledge's |
  | `knowledge_share_asked/0` | `"knowledge:share:asked"` | `MishkaAutomation.Knowledge.Share`: a request to share a note wider was kept open; react, never change it (#235) |
  | `knowledge_share_decided/0` | `"knowledge:share:decided"` | `MishkaAutomation.Knowledge.Share`: a request was approved, kept narrow, taken back or undone; react, never change it (#235) |
  | `eval_subjects/0` | `"automation:eval:subjects"` | `MishkaAutomation.Plugins`: the `:eval_subjects` kind, what a suite tests |
  | `eval_sources/0` | `"automation:eval:sources"` | `MishkaAutomation.Plugins`: the `:eval_sources` kind, where a suite's examples come from |
  | `checks/0` | `"automation:checks"` | `MishkaAutomation.Plugins`: the `:checks` kind, what reads an outcome |
  | `check_packs/0` | `"automation:checks:packs"` | `MishkaAutomation.Plugins`: the `:check_packs` kind, the packs a step's checks come in |
  | `eval_clean/0` | `"automation:eval:clean"` | `MishkaAutomation.Plugins`: the `:eval_cleaners` kind, what takes private details out of an example made from a run (#331) |
  | `eval_reports/0` | `"automation:eval:reports"` | `MishkaAutomation.Plugins`: the `:eval_reports` kind, what is said of a run |
  | `eval_gates/0` | `"automation:eval:gates"` | `MishkaAutomation.Plugins`: the `:eval_gates` kind, what a run means for the change that waits for it |
  | `proofreaders/0` | `"automation:eval:proofreaders"` | `MishkaAutomation.Plugins`: the `:proofreaders` kind, who reads a text of a language for mistakes |
  | `theme_parts/0` | `"automation:theme_parts"` | `MishkaAutomation.Plugins`: the `:theme_parts` kind, the rows a site's theme is made of (#215) |
  | `knowledge_eval_cases/0` | `"knowledge:eval:cases"` | `MishkaAutomation.Knowledge.Eval.Source`: the cases a plugin ships for the Knowledge suite; held back, never edited (#242) |

  ## Page keys

  The keys Automation's admin pages ask `"dashboard:page_parts"` with
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`), so a hook adds its parts to the right page:

  | Function | Key | Page |
  |---|---|---|
  | `overview_page/0` | `"automation.overview"` | The Overview |
  | `workflow_page/0` | `"automation.workflow"` | One workflow |
  | `workflow_runs_page/0` | `"automation.workflow.runs"` | One workflow's Runs tab |
  | `runs_page/0` | `"automation.runs"` | Runs |
  | `run_page/0` | `"automation.run"` | One run |
  | `settings_page/0` | `"automation.settings"` | Settings |
  | `decisions_page/0` | `"automation.decisions"` | Decisions |
  | `templates_page/0` | `"automation.templates"` | Templates |
  | `projects_page/0` | `"automation.projects"` | Projects |
  | `step_type_page/0` | `"automation.step_type"` | One step type |
  | `bot_page/0` | `"automation.bot"` | One bot |
  | `bot_team_page/0` | `"automation.team"` | One team of bots |
  | `hub_page/0` | `"automation.hub"` | The MCP hub |
  | `hub_server_page/0` | `"automation.hub.server"` | One server behind the hub |
  | `hub_site_server_page/0` | `"automation.hub.site_server"` | One inside server of the hub |
  | `hub_clients_page/0` | `"automation.hub.clients"` | Every client of the hub |
  | `hub_client_page/0` | `"automation.hub.client"` | One client of the hub |
  | `hub_mcp_page/0` | `"automation.hub.mcp"` | One MCP of the hub |
  | `tool_page/0` | `"automation.tool"` | One tool of the Library |
  | `person_page/0` | `"automation.person"` | One person |
  | `trust_page/0` | `"automation.trust"` | Trust and budgets: blocks under Budgets (#267) |
  | `knowledge_page/0` | `"automation.knowledge"` | Knowledge |
  | `knowledge_note_page/0` | `"automation.knowledge.note"` | One note of Knowledge |
  | `checks_page/0` | `"automation.checks"` | Checks and learning (#41) |
  | `eval_suite_page/0` | `"automation.eval_suite"` | One eval suite: its tabs (#69, #242) |
  | `job_page/0` | `"automation.agents.job"` | One task of a coding agent: its tabs (#70) |
  | `machine_page/0` | `"automation.agents.machine"` | One machine of the coding agents: its tabs (#71) |

  A function here is read where the name is needed, and in a module attribute where a pattern
  matches on it (`@page Events.workflow_page()`, then `%{page: @page}`).
  """

  @doc ~s(The event of the `:step_types` kind: `"automation:step_types"`.)
  @spec step_types() :: String.t()
  def step_types, do: "automation:step_types"

  @doc ~s(The event of the `:group_modes` kind: `"automation:group_modes"`.)
  @spec group_modes() :: String.t()
  def group_modes, do: "automation:group_modes"

  @doc ~s(The event of the `:join_rules` kind: `"automation:join_rules"`.)
  @spec join_rules() :: String.t()
  def join_rules, do: "automation:join_rules"

  @doc ~s(The event of the `:failure_rules` kind: `"automation:failure_rules"`.)
  @spec failure_rules() :: String.t()
  def failure_rules, do: "automation:failure_rules"

  @doc ~s(The event of the `:fallbacks` kind: `"automation:fallbacks"`.)
  @spec fallbacks() :: String.t()
  def fallbacks, do: "automation:fallbacks"

  @doc ~s(The event of the `:step_families` kind: `"automation:step_families"`.)
  @spec step_families() :: String.t()
  def step_families, do: "automation:step_families"

  @doc ~s(The event of the `:card_classes` kind: `"automation:card_classes"`.)
  @spec card_classes() :: String.t()
  def card_classes, do: "automation:card_classes"

  @doc ~s(The event of the `:connection_kinds` kind: `"automation:connection_kinds"`.)
  @spec connection_kinds() :: String.t()
  def connection_kinds, do: "automation:connection_kinds"

  @doc ~s(The event of the `:trigger_types` kind: `"automation:trigger_types"`.)
  @spec trigger_types() :: String.t()
  def trigger_types, do: "automation:trigger_types"

  @doc ~s(The event of the `:templates` kind: `"automation:templates"`.)
  @spec templates() :: String.t()
  def templates, do: "automation:templates"

  @doc ~s(The event of the `:pipe_kinds` kind: `"automation:pipe_kinds"`.)
  @spec pipe_kinds() :: String.t()
  def pipe_kinds, do: "automation:pipe_kinds"

  @doc ~s(The event of the `:pipe_colours` kind: `"automation:pipe_colours"`.)
  @spec pipe_colours() :: String.t()
  def pipe_colours, do: "automation:pipe_colours"

  @doc ~s(The event of the `:risk_classes` kind: `"automation:risk_classes"`.)
  @spec risk_classes() :: String.t()
  def risk_classes, do: "automation:risk_classes"

  @doc ~s(The event of the `:wait_reasons` kind: `"automation:wait_reasons"`.)
  @spec wait_reasons() :: String.t()
  def wait_reasons, do: "automation:wait_reasons"

  @doc ~s(The event of the `:script_languages` kind: `"automation:script_languages"`.)
  @spec script_languages() :: String.t()
  def script_languages, do: "automation:script_languages"

  @doc ~s(The event of the `:model_providers` kind, the AI steps' model providers: `"automation:models"`.)
  @spec models() :: String.t()
  def models, do: "automation:models"

  @doc ~s(The event of the `:model_jobs` kind, the jobs an AI step names: `"automation:model_jobs"`.)
  @spec model_jobs() :: String.t()
  def model_jobs, do: "automation:model_jobs"

  @doc ~s(The risk class of each tool of the Library, by its name: `"automation:tool_risks"`.)
  @spec tool_risks() :: String.t()
  def tool_risks, do: "automation:tool_risks"

  @doc ~s(The `Lua.API` modules a Lua script may call besides Automation's own: `"automation:script_api"`.)
  @spec script_api() :: String.t()
  def script_api, do: "automation:script_api"

  @doc """
  The sources a plugin adds to the Control room's log: `"automation:event:write"`. A plugin gets
  `%{sources: []}` and answers it with more, each a map of `key`, `label`, `word` and `icon`; its
  lines are the journal's whose kind starts with the key and a dot
  (`MishkaAutomation.Run.LogSources`).
  """
  @spec event_write() :: String.t()
  def event_write, do: "automation:event:write"

  @doc """
  The numbers a plugin adds to the top of People: `"automation:people:tiles"`. A plugin gets
  `%{site_id:, tiles: []}` once for each change of the site (nil: All sites), computed once for
  every reader, and answers it with more tiles, each a map of `key`, `label`, `value`, `note`,
  `icon` and `tone` (`MishkaAutomation.People.Tiles`).
  """
  @spec people_tiles() :: String.t()
  def people_tiles, do: "automation:people:tiles"

  @doc ~s(What a plugin hears once a usage row is kept, for a bill or an alert: `"automation:spend:recorded"`.)
  @spec spend_recorded() :: String.t()
  def spend_recorded, do: "automation:spend:recorded"

  @doc """
  Who answers `MishkaAutomation.ask/1`: `"automation:ask"`, given `%{asks: nil, site_id:}`. A
  plugin answers `asks:` with a module that has `ask/1` and `available?/2`
  (`MishkaAutomation.AI.Ask`); the plugins run in the site's pipeline.
  """
  @spec ask() :: String.t()
  def ask, do: "automation:ask"

  @doc """
  Who drafts a workflow from a person's own words (`MishkaAutomation.Drafter`):
  `"automation:drafter"`, given `%{drafter: nil, site_id:}`. A plugin answers `drafter:` with a module
  of that behaviour; the plugins run in the site's pipeline.
  """
  @spec drafter() :: String.t()
  def drafter, do: "automation:drafter"

  @doc ~s(Where a plugin stops or changes a model call before it is sent: `"automation:ai:before_call"`.)
  @spec ai_before_call() :: String.t()
  def ai_before_call, do: "automation:ai:before_call"

  @doc ~s(Where a plugin reads a model call's answer and its usage: `"automation:ai:after_call"`.)
  @spec ai_after_call() :: String.t()
  def ai_after_call, do: "automation:ai:after_call"

  @doc """
  Where a plugin looks at each tool call an agent step's model asks for, before it runs:
  `"automation:ai:tool:before_call"`, given `%{tool:, arguments:, site_id:, run_id:, step_id:,
  turn:, actor:, decision: :go}` (`MishkaAutomation.AI.StepType.Agent`). A plugin answers
  `decision: {:refuse, sentence}` (the model is told the sentence) or `decision: :ask` (a person
  approves the call first); a plugin never loosens what the hub's rules decided. The plugins run
  in the site's pipeline (a package the site switched off is skipped), and one that raises
  refuses the call.
  """
  @spec ai_tool_before_call() :: String.t()
  def ai_tool_before_call, do: "automation:ai:tool:before_call"

  @doc """
  Where a plugin looks at the last answer of an agent step before the step ends:
  `"automation:ai:agent:before_end"`, given `%{text:, turns:, times:, site_id:, run_id:, step_id:,
  actor:, more: nil}` (`MishkaAutomation.AI.StepType.Agent`). A plugin that answers `more: sentence`
  has the model read the sentence and go on, `times` counting how often that was so. It is asked only
  while the step has a round left, and every cap of the step holds. A plugin that raises holds nothing:
  the step ends with the answer it has.
  """
  @spec ai_agent_before_end() :: String.t()
  def ai_agent_before_end, do: "automation:ai:agent:before_end"

  @doc """
  Where a plugin answers in the model's place for a step that reads words from outside the site:
  `"automation:guard:reader"`, given `%{schema:, system:, messages:, site_id:, run_id:, step_id:, answer: nil}`
  (`MishkaAutomation.Guard.Reader`). It answers `answer: map` in the shape of `schema`, which is checked as a model's is; the
  model is asked when none does or one raises.
  """
  @spec guard_reader() :: String.t()
  def guard_reader, do: "automation:guard:reader"

  @doc """
  The approved lessons of one place, before the limit: `"automation:lessons:pick"`, given `%{site_id:, place:, lessons:, limit:}`
  (`MishkaAutomation.Learning.LessonReach`). A plugin answers `lessons` with some dropped or in another order; one
  it adds and words it changes are ignored, and one that raises changes nothing.
  """
  @spec lessons_pick() :: String.t()
  def lessons_pick, do: "automation:lessons:pick"

  @doc """
  The repaired checks of one piece of work, before the lesson writer reads them: `"automation:lessons:evidence"`, given
  `%{site_id:, repairs:}`, each a `MishkaAutomation.Learning.Repair` (`MishkaAutomation.Learning.Repairs`). A plugin
  answers `repairs` with some dropped or its own added; one that raises changes nothing.
  """
  @spec lessons_evidence() :: String.t()
  def lessons_evidence, do: "automation:lessons:evidence"

  @doc "The budget gate stopped a call: `%{budget:, site_id:, spent:, share:}`."
  @spec budget_held() :: String.t()
  def budget_held, do: "automation:budget:held"

  @doc "A budget reached its warning line: `%{budget:, site_id:, spent:, share:}`."
  @spec budget_near() :: String.t()
  def budget_near, do: "automation:budget:near"

  @doc """
  Where a provider's conformance test runs (`"automation:models:test"`), fired by its `:conform`
  job with `%{provider:, actor_id:, tested?: false}`: the plugin that runs the test answers
  `tested?: true` once it kept the outcome on the provider's row.
  """
  @spec model_test() :: String.t()
  def model_test, do: "automation:models:test"

  @doc """
  Where a typed key or address is checked before anything is saved
  (`"automation:models:key_check"`), fired by the Provider page's key window with
  `%{kind:, wire:, base_url:, headers:, key:, checked: nil}`, `key` nil for an address that has
  none: the plugin that checks it answers `checked: :ok`, `{:refused, sentence}` (the provider
  refused the key, or asks for one) or `{:error, sentence}`, and nothing is saved on either.
  `listed?: false` beside `:ok` says that the address gives no list of its models. With
  no plugin it stays nil and the key is sealed unchecked.
  """
  @spec model_key_check() :: String.t()
  def model_key_check, do: "automation:models:key_check"

  @doc ~s(The checks of the AI conformance test, the `:ai_conformance` kind: `"automation:ai:conformance"`.)
  @spec ai_conformance() :: String.t()
  def ai_conformance, do: "automation:ai:conformance"

  @doc ~s(Where an extension ships skills, `%{skills: [folder path | module | attributes]}`: `"automation:skills"`.)
  @spec skills() :: String.t()
  def skills, do: "automation:skills"

  @doc ~s(A saved receipt has its answer, what a workflow may start on: `"mishka_automation:receipt:finished"`.)
  @spec receipt_finished() :: String.t()
  def receipt_finished, do: "mishka_automation:receipt:finished"

  @doc ~s(The page of the record a saved receipt names: `"automation:receipt:links"`.)
  @spec receipt_links() :: String.t()
  def receipt_links, do: "automation:receipt:links"

  @doc ~s(The engine's limits and defaults, changed by code: `"automation:limits"`.)
  @spec limits() :: String.t()
  def limits, do: "automation:limits"

  @doc ~s(The rows of the Settings page's Limits part: `"automation:settings:limits"`.)
  @spec settings_limits() :: String.t()
  def settings_limits, do: "automation:settings:limits"

  @doc ~s(The settings an installed plugin declares for its page: `"automation:plugin:settings"`.)
  @spec plugin_settings() :: String.t()
  def plugin_settings, do: "automation:plugin:settings"

  @doc ~s(What a plugin hears once a person's answer of a card is kept: `"automation:decision:answered"`.)
  @spec decision_answered() :: String.t()
  def decision_answered, do: "automation:decision:answered"

  @doc ~s(Where an alert goes besides the bell and a decision card: `"automation:alert:deliver"`.)
  @spec alert_deliver() :: String.t()
  def alert_deliver, do: "automation:alert:deliver"

  @doc ~s(The chat platforms plugins add, each a key, a label and its account: `"automation:channels"`.)
  @spec channels() :: String.t()
  def channels, do: "automation:channels"

  @doc ~s(Labels and field lists of the CMS events a trigger may start on: `"automation:trigger_events"`.)
  @spec trigger_events() :: String.t()
  def trigger_events, do: "automation:trigger_events"

  @doc ~s(What a workflow still needs before it is published: `"automation:workflow:to_do"`.)
  @spec workflow_to_do() :: String.t()
  def workflow_to_do, do: "automation:workflow:to_do"

  @doc ~s(The column groups of a runs export: `"automation:export:columns"`.)
  @spec export_columns() :: String.t()
  def export_columns, do: "automation:export:columns"

  @doc ~s(The filters of a runs table a plugin adds: `"automation:runs:filters"`.)
  @spec runs_filters() :: String.t()
  def runs_filters, do: "automation:runs:filters"

  @doc ~s(The checks before a run starts: `"automation:run:before_start"`.)
  @spec run_before_start() :: String.t()
  def run_before_start, do: "automation:run:before_start"

  @doc ~s"""
  Before a step runs: `"automation:step:before_run"`. "Add notes and lessons"
  (`MishkaAutomation.Hooks.AddNotesAndLessons`) is the core's own hook on it.
  """
  @spec step_before_run() :: String.t()
  def step_before_run, do: "automation:step:before_run"

  @doc ~s"""
  After a step answered: `"automation:step:after_run"`. "Write memory"
  (`MishkaAutomation.Hooks.WriteMemory`) is the core's own hook on it.
  """
  @spec step_after_run() :: String.t()
  def step_after_run, do: "automation:step:after_run"

  @doc ~s(When a step failed: `"automation:step:on_error"`.)
  @spec step_on_error() :: String.t()
  def step_on_error, do: "automation:step:on_error"

  @doc ~s(Whether a step the level gate holds at level 3 is sure enough to run alone: `"automation:step:confidence"`.)
  @spec step_confidence() :: String.t()
  def step_confidence, do: "automation:step:confidence"

  @doc ~s(The page key of the Overview: `"automation.overview"`.)
  @spec overview_page() :: String.t()
  def overview_page, do: "automation.overview"

  @doc ~s(The page key of One workflow: `"automation.workflow"`.)
  @spec workflow_page() :: String.t()
  def workflow_page, do: "automation.workflow"

  @doc ~s(The page key of One workflow's Runs tab: `"automation.workflow.runs"`.)
  @spec workflow_runs_page() :: String.t()
  def workflow_runs_page, do: "automation.workflow.runs"

  @doc ~s(The page key of the Runs page: `"automation.runs"`.)
  @spec runs_page() :: String.t()
  def runs_page, do: "automation.runs"

  @doc ~s(The page key of One run: `"automation.run"`.)
  @spec run_page() :: String.t()
  def run_page, do: "automation.run"

  @doc ~s(The page key of the Settings page: `"automation.settings"`.)
  @spec settings_page() :: String.t()
  def settings_page, do: "automation.settings"

  @doc ~s(The page key of the Decisions page: `"automation.decisions"`.)
  @spec decisions_page() :: String.t()
  def decisions_page, do: "automation.decisions"

  @doc ~s(The page key of the Templates page: `"automation.templates"`.)
  @spec templates_page() :: String.t()
  def templates_page, do: "automation.templates"

  @doc ~s(The page key of the Projects page: `"automation.projects"`.)
  @spec projects_page() :: String.t()
  def projects_page, do: "automation.projects"

  @doc ~s(The page key of One step type: `"automation.step_type"`.)
  @spec step_type_page() :: String.t()
  def step_type_page, do: "automation.step_type"

  @doc ~s(The hub's tools that are not an operation, or more facts about one that is: `"hub:tools"`.)
  @spec hub_tools() :: String.t()
  def hub_tools, do: "hub:tools"

  @doc ~s(The hub's tool groups, each with its address: `"hub:groups"`.)
  @spec hub_groups() :: String.t()
  def hub_groups, do: "hub:groups"

  @doc ~s(A check before or after every hub call: `"hub:checks"`.)
  @spec hub_checks() :: String.t()
  def hub_checks, do: "hub:checks"

  @doc ~s(What the decision card of an Ask first call says: `"hub:card"`.)
  @spec hub_card() :: String.t()
  def hub_card, do: "hub:card"

  @doc ~s(What an agent may not do with some tools, as plain maps of `MishkaAutomation.Hub.Rule`: `"hub:rules"`.)
  @spec hub_rules() :: String.t()
  def hub_rules, do: "hub:rules"

  @doc ~s(A way to sign in to the hub: `"hub:sign_ins"`.)
  @spec hub_sign_ins() :: String.t()
  def hub_sign_ins, do: "hub:sign_ins"

  @doc ~s(A kind of server behind the hub: `"hub:server_kinds"`.)
  @spec hub_server_kinds() :: String.t()
  def hub_server_kinds, do: "hub:server_kinds"

  @doc ~s(Where a finished hub call is written: `"hub:call_sinks"`.)
  @spec hub_call_sinks() :: String.t()
  def hub_call_sinks, do: "hub:call_sinks"

  @doc ~s(The sections of the Knowledge page to hide or reorder: `"knowledge:sections"`.)
  @spec knowledge_sections() :: String.t()
  def knowledge_sections, do: "knowledge:sections"

  @doc ~s(The page key of Knowledge: `"automation.knowledge"`.)
  @spec knowledge_page() :: String.t()
  def knowledge_page, do: "automation.knowledge"

  @doc ~s(The sections and tabs of Checks and learning to hide or reorder: `"checks:sections"`.)
  @spec checks_sections() :: String.t()
  def checks_sections, do: "checks:sections"

  @doc ~s(The page key of Checks and learning: `"automation.checks"`.)
  @spec checks_page() :: String.t()
  def checks_page, do: "automation.checks"

  @doc ~s(The page key of one note of Knowledge: `"automation.knowledge.note"`.)
  @spec knowledge_note_page() :: String.t()
  def knowledge_note_page, do: "automation.knowledge.note"

  @doc ~s(The page key of one eval suite: `"automation.eval_suite"`.)
  @spec eval_suite_page() :: String.t()
  def eval_suite_page, do: "automation.eval_suite"

  @doc ~s(The page key of one task of a coding agent: `"automation.agents.job"`.)
  @spec job_page() :: String.t()
  def job_page, do: "automation.agents.job"

  @doc ~s(The page key of one machine of the coding agents: `"automation.agents.machine"`.)
  @spec machine_page() :: String.t()
  def machine_page, do: "automation.agents.machine"

  @doc ~s(The sections of the hub's pages to hide or reorder: `"hub:sections"`.)
  @spec hub_sections() :: String.t()
  def hub_sections, do: "hub:sections"

  @doc ~s(The agents the hub writes its Connect lines for, each a name and its lines: `"hub:connect"`.)
  @spec hub_connect() :: String.t()
  def hub_connect, do: "hub:connect"

  @doc """
  Whether a site may save an MCP open to anyone, asked when one is made or edited open:
  `"hub:open_gate"`. A plugin gets `%{site_id:, actor:, key:, tools:, allowed: true, reason: nil}`
  and answers `allowed: false` with a `reason` sentence to refuse it (a hosting plan without open
  MCPs, a company where only a master opens one, an approval step).
  """
  @spec hub_open_gate() :: String.t()
  def hub_open_gate, do: "hub:open_gate"

  @doc """
  The buttons of "MCPs they may use" on a person's Agent access: `"hub:person_actions"`. A plugin
  gets `%{actions: [...], person:, site_id:, actor:}`, the buttons the reader may press, in
  order, and answers the list it wants: one dropped is hidden, one added is drawn. Each is a map
  of `key`, `label` and `icon`, and for one a plugin adds either `navigate` (an address) or
  `run: {module, function}`, called as `module.function(socket, person)` on the person page and
  answering the socket (`MishkaAutomationWeb.Hub.PersonAccess.actions/2`).
  """
  @spec hub_person_actions() :: String.t()
  def hub_person_actions, do: "hub:person_actions"

  @doc ~s(Where a plugin holds a note for a person or refuses it: `"knowledge:note:before_save"`.)
  @spec knowledge_note_before_save() :: String.t()
  def knowledge_note_before_save, do: "knowledge:note:before_save"

  @doc ~s(The event of the `:knowledge_parsers` kind: `"knowledge:parsers"`.)
  @spec knowledge_parsers() :: String.t()
  def knowledge_parsers, do: "knowledge:parsers"

  @doc ~s(The event of the `:knowledge_cleaners` kind: `"knowledge:cleaners"`.)
  @spec knowledge_cleaners() :: String.t()
  def knowledge_cleaners, do: "knowledge:cleaners"

  @doc ~s(The event of the `:knowledge_chunkers` kind: `"knowledge:chunkers"`.)
  @spec knowledge_chunkers() :: String.t()
  def knowledge_chunkers, do: "knowledge:chunkers"

  @doc ~s(The event of the `:knowledge_enrichers` kind: `"knowledge:enrichers"`.)
  @spec knowledge_enrichers() :: String.t()
  def knowledge_enrichers, do: "knowledge:enrichers"

  @doc ~s(Where a plugin changes an item's text or skips it before it is cut: `"knowledge:item:before_index"`.)
  @spec knowledge_item_before_index() :: String.t()
  def knowledge_item_before_index, do: "knowledge:item:before_index"

  @doc ~s(What a plugin hears once an item's pieces are kept: `"knowledge:item:indexed"`.)
  @spec knowledge_item_indexed() :: String.t()
  def knowledge_item_indexed, do: "knowledge:item:indexed"

  @doc ~s(The event of the `:knowledge_sources` kind: `"knowledge:sources"`.)
  @spec knowledge_sources() :: String.t()
  def knowledge_sources, do: "knowledge:sources"

  @doc ~s(The event of the `:knowledge_retrievers` kind: `"knowledge:retrievers"`.)
  @spec knowledge_retrievers() :: String.t()
  def knowledge_retrievers, do: "knowledge:retrievers"

  @doc ~s(The event of the `:knowledge_embedders` kind: `"knowledge:embedders"`.)
  @spec knowledge_embedders() :: String.t()
  def knowledge_embedders, do: "knowledge:embedders"

  @doc ~s(The event of the `:knowledge_rerankers` kind: `"knowledge:rerankers"`.)
  @spec knowledge_rerankers() :: String.t()
  def knowledge_rerankers, do: "knowledge:rerankers"

  @doc ~s(The event of the `:memory_systems` kind, the name Knowledge's board shows: `"automation:memory"`.)
  @spec memory_systems() :: String.t()
  def memory_systems, do: "automation:memory"

  @doc ~s(What a plugin hears once a request to share a note wider is kept open: `"knowledge:share:asked"`.)
  @spec knowledge_share_asked() :: String.t()
  def knowledge_share_asked, do: "knowledge:share:asked"

  @doc ~s(What a plugin hears once a share request is answered, taken back or undone: `"knowledge:share:decided"`.)
  @spec knowledge_share_decided() :: String.t()
  def knowledge_share_decided, do: "knowledge:share:decided"

  @doc ~s(The event of the `:eval_subjects` kind: `"automation:eval:subjects"`.)
  @spec eval_subjects() :: String.t()
  def eval_subjects, do: "automation:eval:subjects"

  @doc ~s(The event of the `:eval_sources` kind: `"automation:eval:sources"`.)
  @spec eval_sources() :: String.t()
  def eval_sources, do: "automation:eval:sources"

  @doc ~s(The event of the `:checks` kind: `"automation:checks"`.)
  @spec checks() :: String.t()
  def checks, do: "automation:checks"

  @doc ~s(The event of the `:eval_cleaners` kind: `"automation:eval:clean"`.)
  @spec eval_clean() :: String.t()
  def eval_clean, do: "automation:eval:clean"

  @doc ~s(The event of the `:eval_reports` kind: `"automation:eval:reports"`.)
  @spec eval_reports() :: String.t()
  def eval_reports, do: "automation:eval:reports"

  @doc ~s(The event of the `:platforms` kind: `"automation:channel:platforms"`.)
  @spec channel_platforms() :: String.t()
  def channel_platforms, do: "automation:channel:platforms"

  @doc ~s(A decision card was asked, ended or asked again: `"automation:decision:changed"`.)
  @spec decision_changed() :: String.t()
  def decision_changed, do: "automation:decision:changed"

  @doc ~s(What a chat platform told a site, for whoever takes it: `"automation:channel:heard"`.)
  @spec channel_heard() :: String.t()
  def channel_heard, do: "automation:channel:heard"

  @doc ~s(An answer that is about to go out in a chat by itself: `"automation:channel:reply"`.)
  @spec channel_reply() :: String.t()
  def channel_reply, do: "automation:channel:reply"

  @doc ~s(Somebody in a chat asked to be forgotten: `"automation:channel:forget"`.)
  @spec channel_forget() :: String.t()
  def channel_forget, do: "automation:channel:forget"

  @doc ~s(The event of the `:coding_agents` kind: `"automation:coding:agents"`.)
  @spec coding_agents() :: String.t()
  def coding_agents, do: "automation:coding:agents"

  @doc ~s(The event of the `:coding_boxes` kind: `"automation:coding:boxes"`.)
  @spec coding_boxes() :: String.t()
  def coding_boxes, do: "automation:coding:boxes"

  @doc ~s(The event of the `:coding_checks` kind: `"automation:coding:checks"`.)
  @spec coding_checks() :: String.t()
  def coding_checks, do: "automation:coding:checks"

  @doc ~s(The event of the `:coding_hosts` kind: `"automation:coding:hosts"`.)
  @spec coding_hosts() :: String.t()
  def coding_hosts, do: "automation:coding:hosts"

  @doc ~s(The event of the `:theme_parts` kind: `"automation:theme_parts"`.)
  @spec theme_parts() :: String.t()
  def theme_parts, do: "automation:theme_parts"

  @doc ~s(The event of the `:proofreaders` kind: `"automation:eval:proofreaders"`.)
  @spec proofreaders() :: String.t()
  def proofreaders, do: "automation:eval:proofreaders"

  @doc ~s(The event of the `:check_packs` kind: `"automation:checks:packs"`.)
  @spec check_packs() :: String.t()
  def check_packs, do: "automation:checks:packs"

  @doc ~s(The event of the `:eval_gates` kind: `"automation:eval:gates"`.)
  @spec eval_gates() :: String.t()
  def eval_gates, do: "automation:eval:gates"

  @doc ~s(Where a plugin ships cases for the Knowledge suite: `"knowledge:eval:cases"`.)
  @spec knowledge_eval_cases() :: String.t()
  def knowledge_eval_cases, do: "knowledge:eval:cases"

  @doc ~s(Where a plugin holds a new space before it goes live: `"knowledge:space:before_swap"`.)
  @spec knowledge_space_before_swap() :: String.t()
  def knowledge_space_before_swap, do: "knowledge:space:before_swap"

  @doc """
  Where a plugin rewrites, narrows or refuses a search: `"knowledge:search:before"`. A plugin that
  fails refuses it, or is left out when its module exports `optional?/0` answering `true`; such a
  one may only change the question (`MishkaAutomation.Knowledge.Search`).
  """
  @spec knowledge_search_before() :: String.t()
  def knowledge_search_before, do: "knowledge:search:before"

  @doc """
  Where a plugin drops or annotates a search's hits: `"knowledge:search:after"`. A plugin that
  fails refuses the search, or is left out when its module exports `optional?/0` answering `true`;
  such a one may only order the hits and add keys of its own to them
  (`MishkaAutomation.Knowledge.Search`).
  """
  @spec knowledge_search_after() :: String.t()
  def knowledge_search_after, do: "knowledge:search:after"

  @doc ~s(The page key of one MCP of the hub, built in or made on a site: `"automation.hub.mcp"`.)
  @spec hub_mcp_page() :: String.t()
  def hub_mcp_page, do: "automation.hub.mcp"

  @doc ~s(The page key of the MCP hub: `"automation.hub"`.)
  @spec hub_page() :: String.t()
  def hub_page, do: "automation.hub"

  @doc ~s(The page key of one bot: `"automation.bot"`.)
  @spec bot_page() :: String.t()
  def bot_page, do: "automation.bot"

  @doc ~s(The page key of one team of bots: `"automation.team"`.)
  @spec bot_team_page() :: String.t()
  def bot_team_page, do: "automation.team"

  @doc ~s(What a new bot or a new team of bots starts from: `"automation:bots:templates"`.)
  @spec bot_templates() :: String.t()
  def bot_templates, do: "automation:bots:templates"

  @doc ~s(The page key of one server behind the hub: `"automation.hub.server"`.)
  @spec hub_server_page() :: String.t()
  def hub_server_page, do: "automation.hub.server"

  @doc ~s(The page key of one inside server of the hub: `"automation.hub.site_server"`.)
  @spec hub_site_server_page() :: String.t()
  def hub_site_server_page, do: "automation.hub.site_server"

  @doc ~s(The page key of the hub's list of every client: `"automation.hub.clients"`.)
  @spec hub_clients_page() :: String.t()
  def hub_clients_page, do: "automation.hub.clients"

  @doc ~s(The page key of one client of the hub: `"automation.hub.client"`.)
  @spec hub_client_page() :: String.t()
  def hub_client_page, do: "automation.hub.client"

  @doc ~s(The page key of one tool of the Library: `"automation.tool"`.)
  @spec tool_page() :: String.t()
  def tool_page, do: "automation.tool"

  @doc ~s(The page key of one person of People: `"automation.person"`.)
  @spec person_page() :: String.t()
  def person_page, do: "automation.person"

  @doc ~s(The page key of Trust and budgets: `"automation.trust"`.)
  @spec trust_page() :: String.t()
  def trust_page, do: "automation.trust"
end
