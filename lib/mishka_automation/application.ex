# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Application do
  @moduledoc """
  Mishka Automation's OTP application. It supervises the mishka_installer hooks the extension
  ships, each of which registers on its event when it starts, the dynamic supervisor the
  engine's Jido instance runs under once it is first needed (`MishkaAutomation.Engine`), the
  registry a job lends the person a run's steps act as through (`MishkaAutomation.Engine.Actor`), the task
  supervisor every Lua script runs under (`MishkaAutomation.Script`), the owner of the table
  that keeps each hub caller's code-mode surface (`MishkaAutomation.Hub.Lua.Docs`), the owner of the tools' vectors that a
  search by meaning reads (`MishkaAutomation.Hub.ToolVectors`), the owner of the
  hub's kept rules in memory (`MishkaAutomation.Hub.Rules.Kept`), the one every step that is
  harmless to repeat runs under (`MishkaAutomation.Engine.Steps`, `MishkaAutomation.Engine.Piece`), the one
  the hub's tool input schemas are built under (`MishkaAutomation.Hub.Tool.ash_schemas/1`), the writer of agent receipts
  (`MishkaAutomation.Receipts.Writer`), the run supervisors, admission and caches of memory runs
  (`MishkaAutomation.Memory.Supervisor`), the owner of Knowledge's memory of each site's live
  embedding space and of the questions' vectors (`MishkaAutomation.Knowledge.Spaces`), the taps on the CMS events a trigger listens on
  (`MishkaAutomation.Triggers.Taps`), the helpers of the workflows that answer one
  (`MishkaAutomation.Triggers.Answer`), and the bridges that turn listed telemetry events and PubSub messages into signals
  (`MishkaAutomation.Triggers.Bridges`). It also attaches the telemetry handler that reports how
  long each job of an Automation queue waited (`MishkaAutomation.Engine.QueueTime`), and the one that writes
  what the server still holds in memory as it stops (`MishkaAutomation.LastWrites`).
  """

  use Application

  # The entry in the admin sidebar and every admin page's gate (`sidebar:menus`).
  @sidebar_menus [MishkaAutomationWeb.SidebarMenu]

  # Setting Automation up on a site: its permission names (`installer:extension:install`).
  @provision [MishkaAutomation.Provision]

  # The MCP hub's own tool groups and the MCPs a site made (`hub:groups`, #171, #188), its pages'
  # parts (`dashboard:page_parts`, #181), its ways of signing in: an access key and an agent's
  # OAuth token (`hub:sign_ins`, #175), what a key starts with, so no receipt or call log keeps
  # one (`agent:secret_shapes`),
  # who besides staff may sign in, as rows of the Limits part (`automation:settings:limits`, #176),
  # and Automation's own tools (`hub:tools`, #177); One MCP's parts and the agents its Connect
  # lines are written for (`hub:connect`, #188); every Ash action an agent may call, or why not
  # (`agent:actions`, #203); and what an agent is kept from on a fresh site (`hub:rules`, #201).
  @hub [
    MishkaAutomation.Hooks.HubGroups,
    MishkaAutomation.Hooks.HubMadeGroups,
    MishkaAutomation.Hooks.HubServerKinds,
    MishkaAutomation.Hooks.HubPage,
    MishkaAutomation.Hooks.HubMcpPage,
    MishkaAutomation.Hooks.HubConnect,
    MishkaAutomation.Hooks.HubKeySignIn,
    MishkaAutomation.Hooks.CodingTaskSignIn,
    MishkaAutomation.Hooks.HubOAuthSignIn,
    MishkaAutomation.Hooks.AccountSignedOut,
    MishkaAutomation.Hooks.HubSecretShapes,
    MishkaAutomation.Hooks.HubLimits,
    MishkaAutomation.Hooks.HubTools,
    MishkaAutomation.Hooks.BuilderEditTool,
    MishkaAutomation.Hooks.BuilderEditCheck,
    MishkaAutomation.Hooks.AgentActions,
    MishkaAutomation.Hooks.KnowledgePrechecks,
    MishkaAutomation.Hooks.ThemePrechecks,
    MishkaAutomation.Hooks.ThemeCards,
    MishkaAutomation.Hooks.KnowledgeLessons,
    MishkaAutomation.Hooks.EvalCandidates,
    MishkaAutomation.Hooks.FindingAnswered,
    MishkaAutomation.Hooks.PackCheckAnswered,
    MishkaAutomation.Hooks.ModelAnswered,
    MishkaAutomation.Hooks.HubDefaultRules
  ]

  # The role accounts of a development site's seed (`installer:seed`), and what its sample eval suites
  # test, which a production build does not have (`automation:eval:subjects`, `automation:checks`).
  @seed [
    MishkaAutomation.Hooks.Seed,
    MishkaAutomation.Dev.EvalStandIn.Subjects,
    MishkaAutomation.Dev.EvalStandIn.Checks
  ]

  # Elixir as a script language, offered as an extension would (`automation:script_languages`),
  # and Knowledge's search and save inside a Lua script step (`automation:script_api`, #240).
  @script_languages [
    MishkaAutomation.ElixirScript.Plugin,
    MishkaAutomation.Hooks.KnowledgeScriptApi
  ]

  # The gate of every Automation setting, and a switch for each notice it sends
  # (`settings:register`); the channels a site admin made, among the chat platforms
  # (`automation:channels`).
  @settings [
    MishkaAutomation.Hooks.AutomationSettings,
    MishkaAutomation.Hooks.NoticeSettings,
    MishkaAutomation.Hooks.CustomChannels
  ]

  # Track D: the site's defaults for decision cards (`settings:register`), and the Decisions
  # page's own tabs (`dashboard:page_parts`).
  @card_settings [MishkaAutomation.Hooks.CardSettings, MishkaAutomationWeb.Decisions.Parts]

  # Track H: the parts of Automation's Settings page (`dashboard:page_parts`).
  @settings_page [MishkaAutomationWeb.Settings.Parts]

  # Track B: the tabs of One run's step record (`dashboard:page_parts`).
  @run_page [MishkaAutomation.Hooks.RunPage]

  # Track G: One step type's own tabs and buttons (`dashboard:page_parts`).
  @step_type_page [MishkaAutomation.Hooks.StepTypePage]

  # Track E: the triggers' parts of One workflow and of Settings (`dashboard:page_parts`), and the
  # names of the events the Ash resources fire, for the installer's Discovery
  # (`mishka_installer:event:discovery`); a run's call to its own site's API keeps the run's chain
  # (`api:request:after_tenant_resolve`); and what a form of a page, a post that goes live and a finished receipt hand a
  # run (`automation:trigger_events`). A site that changes its time zone moves its schedules
  # (`cms_core:setting:after_save`, `:after_destroy`, `:after_master_destroy`).
  @triggers [
    MishkaAutomationWeb.Triggers.Parts,
    MishkaAutomation.Hooks.ResourceEvents,
    MishkaAutomation.Hooks.ApiOrigin,
    MishkaAutomation.Hooks.FormEvents,
    MishkaAutomation.Hooks.PostEvents,
    MishkaAutomation.Hooks.ReceiptEvents,
    MishkaAutomation.Hooks.SiteZone,
    MishkaAutomation.Hooks.SiteZoneInherited,
    MishkaAutomation.Hooks.SiteZoneInheritedByMaster
  ]

  # Track F: the Templates page's own buttons and One workflow's "Save as a template"
  # (`dashboard:page_parts`), and the saved templates of the gallery (`automation:templates`).
  @templates_page [
    MishkaAutomation.Hooks.TemplatesPage,
    MishkaAutomation.Hooks.SaveTemplate,
    MishkaAutomation.Hooks.SavedTemplates
  ]

  @builder [
    MishkaAutomation.Hooks.BuilderKind,
    MishkaAutomation.Hooks.BuilderGroupKeys,
    MishkaAutomation.Hooks.BuilderSheetTabs,
    MishkaAutomation.Hooks.PipeMenu,
    MishkaAutomation.Hooks.BuilderAuditInsights,
    MishkaAutomation.Hooks.BuilderAgentConnect,
    MishkaAutomation.Hooks.BuilderAgentKey,
    MishkaAutomation.Hooks.BuilderAgentCards,
    MishkaAutomation.Hooks.BuilderAgentAnswer,
    MishkaAutomation.Hooks.BuilderAgentStatus,
    MishkaAutomation.Hooks.BuilderAgentAbout,
    MishkaAutomation.Hooks.BuilderAgentDocuments
  ]

  # Track C: One workflow's own tabs and "More actions" entries (`dashboard:page_parts`).
  @workflow_page [MishkaAutomation.Hooks.WorkflowPage]

  # Follow-ups (pages): the Runs page's own head buttons (`dashboard:page_parts`).
  @runs_page [MishkaAutomation.Hooks.RunsPage]

  # Track pf: the Projects page's own button and drawer card (`dashboard:page_parts`).
  @projects_page [MishkaAutomation.Hooks.ProjectsPage]

  # Knowledge's own sections, buttons, one note's tabs and its eval suite's tabs, and the
  # sections of Checks and learning (`dashboard:page_parts`, #233, #234, #242, #41),
  # and its shelf of two step types, added as an extension adds its own
  # (`automation:step_families`, `automation:step_types`, #241), with its findings in the
  # workflow editor's Audit (`builder:audit:checks`), and its two hooks of the step pipeline
  # (`automation:step:before_run`, `automation:step:after_run`, #314).
  @knowledge_page [
    MishkaAutomation.Hooks.KnowledgePage,
    MishkaAutomation.Hooks.EvalSuitePage,
    MishkaAutomation.Hooks.ChecksPage,
    MishkaAutomation.Hooks.KnowledgeStepFamilies,
    MishkaAutomation.Hooks.KnowledgeStepTypes,
    MishkaAutomation.Hooks.KnowledgeAuditChecks,
    MishkaAutomation.Hooks.AddNotesAndLessons,
    MishkaAutomation.Hooks.WriteMemory
  ]

  # People hear an account of their site written, its CMS permissions included
  # (`cms_core:user:after_save`).
  @people [
    MishkaAutomation.Hooks.PeoplePermissions,
    MishkaAutomation.Hooks.AccountRemoved,
    MishkaAutomation.Hooks.AccountRemovedOnSite,
    MishkaAutomation.Hooks.AccountRemovedInList
  ]

  # What the admin top bar's search finds in Automation (`topbar:search`), the "Master view" band
  # under it (`topbar:bands`) and the workflows on each row of the site switcher (`topbar:sites`).
  @topbar [
    MishkaAutomation.Hooks.TopbarSearch,
    MishkaAutomation.Hooks.TopbarBands,
    MishkaAutomation.Hooks.TopbarSites
  ]

  # Runs, tool changes, memory presses, webhook secrets, script language sites lists, themes, versions
  # their examples spoke against and the hosts the coding agents' box may reach, in the core's activity
  # log (`activity:sources`).
  @activity_sources [
    MishkaAutomation.Activity,
    MishkaAutomation.Activity.ToolChanges,
    MishkaAutomation.Activity.MemoryActions,
    MishkaAutomation.Activity.TriggerChanges,
    MishkaAutomation.Activity.ScriptSitesChanges,
    MishkaAutomation.Activity.ThemeImports,
    MishkaAutomation.Activity.PublishedAnyway,
    MishkaAutomation.Activity.CodingHosts
  ]

  # What the mail provider answered to a "Send an email" step (`mail:delivered`, `mail:failed`,
  # `mail:not_configured`).
  @mail [
    MishkaAutomation.Hooks.EmailTaken,
    MishkaAutomation.Hooks.EmailRefused,
    MishkaAutomation.Hooks.EmailNoProvider
  ]

  # Nobody signs in as a bot, its account keeps no password, and no email goes to it. A tool runs in its
  # wake only for whoever may use it. The tabs and buttons of its page and of a team's. What is said in its
  # room of a chat reaches it (`automation:channel:heard`).
  @bots [
    MishkaAutomation.Hooks.BotSignIn,
    MishkaAutomation.Hooks.BotPassword,
    MishkaAutomation.Hooks.BotMail,
    MishkaAutomation.Hooks.BotGuest,
    MishkaAutomation.Hooks.BotWords,
    MishkaAutomation.Hooks.ChatKeeps,
    MishkaAutomation.Hooks.BotHears,
    MishkaAutomation.Hooks.BotAllowance,
    MishkaAutomation.Hooks.BotPage,
    MishkaAutomation.Hooks.BotTeamPage,
    MishkaAutomation.Hooks.BotSteps,
    MishkaAutomation.Hooks.BotTemplates
  ]

  # The practice chat of a development site, a chat platform with no account anywhere
  # (`automation:channel:platforms`), a site's connected accounts among its channels
  # (`automation:channels`, #48), the workflows that wait for a chat message
  # (`automation:channel:heard`), and a room as a place an alert goes to
  # (`automation:alert:deliver`).
  @channels [
    MishkaAutomation.Hooks.TelegramChat,
    MishkaAutomation.Hooks.TelegramSteps,
    MishkaAutomation.Hooks.SlackChat,
    MishkaAutomation.Hooks.SlackSteps,
    MishkaAutomation.Hooks.DiscordChat,
    MishkaAutomation.Hooks.DiscordSteps,
    MishkaAutomation.Hooks.PracticeChat,
    MishkaAutomation.Hooks.ChatAccounts,
    MishkaAutomation.Hooks.ChatPeople,
    MishkaAutomation.Hooks.ChatCards,
    MishkaAutomation.Hooks.ChatStarts,
    MishkaAutomation.Hooks.ChatAlerts
  ]

  # The agent receipts the core announces, saved by the node's writer (`agent:receipt:finished`),
  # and their source in the Control room's log (`automation:event:write`).
  @receipts [MishkaAutomation.Hooks.SaveReceipts, MishkaAutomation.Hooks.ReceiptSource]

  # The coding agents: their three settings (`automation:plugin:settings`), their step type
  # (`automation:step_types`), the hub tools an agent works with (`hub:tools`), what a runner's key
  # starts with (`agent:secret_shapes`), a person's answer to an agent (`automation:decision:answered`)
  # and the tabs of a task's and a machine's page (`dashboard:page_parts`).
  @coding [
    MishkaAutomation.Coding.Settings,
    MishkaAutomation.Hooks.CodingSteps,
    MishkaAutomation.Hooks.CodingTools,
    MishkaAutomation.Hooks.CodingSecretShapes,
    MishkaAutomation.Hooks.CodingAnswered,
    MishkaAutomation.Hooks.CodingTemplates,
    MishkaAutomation.Hooks.JobPage,
    MishkaAutomation.Hooks.MachinePage
  ]

  @doc """
  Every mishka_installer hook this extension ships, all of which `start/2` supervises, the AI
  folder's among them (`MishkaAutomation.Plugins.ai_hooks/0`). A hook left out of it never
  registers, so the event it listens on never reaches it. The builder's (the
  workflow builder, a kind of mishka_cms_builder on `builder:kinds`, the keys of the groups it adds
  on `builder:node:before_add_container`, its History sheet's Drafts and Versions tabs on
  `builder:sheet:tabs`, its pipe menu on `builder:context:actions`, and its Audit's card on
  `builder:audit:insights`) are left out when mishka_cms_builder is not installed.
  """
  @spec plugins() :: [module()]
  def plugins,
    do:
      @provision ++
        @seed ++
        @script_languages ++
        @settings ++
        @card_settings ++
        @settings_page ++
        @run_page ++
        @triggers ++
        @sidebar_menus ++
        @step_type_page ++
        @workflow_page ++
        @runs_page ++
        @templates_page ++
        @projects_page ++
        @knowledge_page ++
        @people ++
        @topbar ++
        @activity_sources ++
        @receipts ++
        @coding ++
        @mail ++
        @bots ++
        @channels ++
        @hub ++
        MishkaAutomation.Plugins.ai_hooks() ++
        builder(builder?())

  @doc "Whether mishka_cms_builder is installed, so the workflow builder can open."
  @spec builder?() :: boolean()
  def builder?, do: Code.ensure_loaded?(MishkaCmsBuilderWeb.Live.BuilderLive)

  defp builder(true), do: @builder
  defp builder(false), do: []

  # ReqLLM's modules that log a failed call with its whole error, the provider's answer in it. A
  # failed call is one line of ours (`MishkaAutomation.AI.Said.warn/2`).
  @provider_lines [
    ReqLLM.StreamResponse.MetadataHandle,
    ReqLLM.StreamServer,
    ReqLLM.Streaming,
    ReqLLM.Streaming.Failure,
    ReqLLM.Streaming.FinchClient,
    ReqLLM.Streaming.InProcessClient,
    ReqLLM.Streaming.Retry,
    ReqLLM.Streaming.WebSocketClient
  ]

  @impl true
  def start(_type, _args) do
    # The engine under the steps writes a failed one to the server's log whole, its error with it; the
    # run's own log holds the sentence for a person.
    :ok = Logger.put_module_level(Runic.Workflow, :error)
    :ok = Logger.put_module_level(@provider_lines, :none)
    :ok = MishkaAutomation.Helpers.JobLog.attach()

    children =
      [
        {DynamicSupervisor, name: MishkaAutomation.Engine.Instances, strategy: :one_for_one},
        {Registry, keys: :duplicate, name: MishkaAutomation.Engine.Actor.registry()},
        {Task.Supervisor, name: MishkaAutomation.LastWrites.tasks()},
        {Task.Supervisor, name: MishkaAutomation.Script.tasks()},
        {Task.Supervisor, name: MishkaAutomation.Engine.Steps},
        {Task.Supervisor, name: MishkaAutomation.Hub.Tool.tasks()},
        {Task.Supervisor, name: MishkaAutomation.Spend.Cut.tasks()},
        {Registry, keys: :duplicate, name: MishkaAutomation.Run.Answer.registry()},
        {Task.Supervisor, name: MishkaAutomation.Run.Answer.tasks()},
        {Task.Supervisor, name: MishkaAutomation.Evals.Runner.tasks()},
        {Task.Supervisor, name: MishkaAutomation.Template.Page.Try.tasks()},
        MishkaAutomation.People.Tiles,
        MishkaAutomation.Receipts.Writer,
        MishkaAutomation.Hub.Lua.Docs,
        MishkaAutomation.Hub.ToolVectors,
        MishkaAutomation.Hub.Rules.Kept,
        MishkaAutomation.Template.Page.Kept,
        MishkaAutomation.Memory.Supervisor,
        MishkaAutomation.Knowledge.Spaces,
        MishkaAutomation.Knowledge.RunReaders,
        MishkaAutomation.Triggers.DeepStops,
        MishkaAutomation.Triggers.TurnedAway,
        MishkaAutomation.Channels.Practice.World,
        MishkaAutomation.Channels.Practice.Discord.Gateway,
        MishkaAutomation.Channels.Sockets,
        {AshAuthentication.Oauth2Server.Supervisor,
         otp_app: :mishka_automation, list_tenants: &MishkaAutomation.Hub.OAuth.site_ids/0}
      ] ++
        MishkaAutomation.Triggers.Answer.children() ++
        MishkaAutomation.Triggers.Taps.children() ++
        plugins() ++ MishkaAutomation.Triggers.Bridges.children()

    :ok = MishkaAutomation.Engine.Door.open()
    :ok = MishkaAutomation.Engine.Restart.open()
    :ok = MishkaAutomation.Engine.QueueTime.attach()
    :ok = MishkaAutomation.LastWrites.attach()
    :ok = MishkaAutomation.Triggers.Taps.table()
    :ok = MishkaAutomation.Markdown.tell()

    Supervisor.start_link(MishkaAutomation.Plugins.ai_children() ++ children,
      strategy: :one_for_one,
      name: MishkaAutomation.Supervisor
    )
  end
end
