# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.AgentActions do
  @moduledoc """
  Every Ash action of Automation an agent may call, on the core's `"agent:actions"` event
  (`MishkaCmsCore.Agent.Actions`, ADR 0026, #203). Each action of `MishkaAutomation` is a plain map
  named `automation:<resource>:<action>`, paired with its `master_` twin, in the `dev` group, with
  its own description as the summary. The hub runs it as the person the agent acts for, so the
  resource's own policies and project roles decide, as they do in the admin.

  The maps stand beside `MishkaAutomation.Hooks.HubTools`, the hand-written tools
  (`workflows.list`, `workflows.read`, `runs.read`, `workflows.draft`, `workflows.dry_run`,
  `runs.start`, `workflows.step_types`, and the builder's `workflows.read_graph`, `.apply`, `.undo` and `.check`), which
  keep their names, defaults and facts.

  ## Left out, and why

    * **The engine's own actions**: a run's walk, its branches, gates, step runs, effects,
      journal lines, signals, held runs, reminders, sweeps and counters. Most of them refuse every
      actor but AshOban's jobs and the engine's signals by policy, so a tool for one could only
      fail; the rest are the engine's own reads and counts.
      `Effect`, `Branch`, `StepRun`'s writes, `DurableRecord`, `MemoryStat`, `RefusedStreak`,
      `AnswerChange`, `StartCount`, `Arrival` and `GatheredEvent` are the engine's whole; `HubClaim` is the hub door's.
    * **The reads across every site** (`read_any`, `every_site`, `engine_read`, the hub's
      `live`, `sign_in_with_api_key`, `get_by_subject`, `by_sign_in`, `of_people`, `by_pending`): the core's site check, a
      master's All sites rows and the jobs read through them; a master reads a site through the
      tool's twin and the `site` option (ADR 0027).
    * **A master's one-row reads** (`master_get`, `master_of_calls`): a master's own page reads one
      row of any site by id; an agent reads the site's list.
    * **The primary reads with a named list beside them**: the default `read` of a resource that
      lists through `list`, `hub_list`, `of_workflow` and the like is what relationships load
      through. A run is read by id with `runs.read`.
    * **Rows written only as a line of another action**: a version (`publish`, `restore`), a
      history line (`ConnectionChange`, `TriggerChange`, `LevelChange :record`), a project's first
      publisher (`ProjectMember :first`), a level card (`Wait :open_level`, through
      `Workflow :ask_level`), a usage row's day line (`UsageDay :add`, #257).
    * **A skill's versions, files and uses** (#262): written only by the skill's own `create`,
      `new_version`, `go_live`, `go_back` and `discard_draft`, and by the AI step that loads it (`SkillUse :record`); an agent
      reads `Skill :for_site`, and the categories it may put one in with `SkillCategory :for_site`.
    * **What a call spent** (`Usage :record`, #257): written only by `MishkaAutomation.Spend.record/1`
      for the engine; its policy refuses every person. An agent step's turns (`AgentTurn :save`,
      `:take_back`, #260) are written only by the step, and read on One run's Turns tab (`:read`, `:of_step`).
    * **The talk with the assistant** (`AssistantMessage`, #323): a person's own words and what was
      answered, written by `MishkaAutomation.AI.Assistant` and read and cleared on the builder's
      page; another agent changes the draft with `workflows.apply` and has its own talk.
    * **A machine's pairing code** (`CodingMachine :pair`, `:new_code`, `:new_key`, #71): shown
      once to the person who made it, so no agent asks for one. `machines.pair`, hand-written
      (`MishkaAutomation.Hooks.CodingTools`), is where an agent uses it.
    * **A coding agent's own work** (`MishkaAutomation.Coding.Tasks.Agent`, #40): the hand-written
      `tasks.*` tools, which know the agent's machine.
    * **The hub's sign-in records** (`HubOAuthCode`, `HubOAuthToken`, `HubOAuthConsent`,
      `HubOAuthClient`, `HubSignIn`'s token rows, `HubClient :sign_in` and `:touch`) are written by
      the sign-in, the consent page and the agent's own registration, never on anyone's behalf.
      `HubKey` is an access key's secret: a key never makes or reads a key.
      The kept rules' own rows (`HubRule :kept`, `:keep` and the rest) are the system's,
      written behind `ToolChange :rule`; their policy refuses every person.
      `HubDoor` is the hub's own eight tools (`find_tools`, `call_tool` and the rest), and
      `HubServer :call_tool` is the door to an outside server's tools, which the hub offers as
      that server's tools.
    * **The files a person downloads** (`RunExport`, `LedgerExport`, `LogExport`): made for a person
      to take from the page. An agent reads `Run :list`, `LevelChange :ledger` and
      `RunEvent :log` instead.
    * **The admin's forms with no table**, each for one of these reasons:
      * the canvas windows of the workflow builder (`MishkaAutomation.Builder.*`), which make no
        change by themselves: an agent changes the open draft through `workflows.apply`
        (`MishkaAutomation.Builder.Agent`, #204), which runs each form's own action;
      * a page's pick or search box, never saved (`Settings.SiteForm`, `Decisions.DeckForm`, `Learning.PromptPick`,
        `Trust.LedgerSearch`, `Library.Search`, `Library.SourcePick`, `Evals.Page.Search`, `Evals.Page.ChecksSearch`, `Evals.Page.ChecksPick`, `Bots.Search`, `Bots.Page.MailSearch`, `People.Search`, `People.HoldersSearch`, `People.ProjectPick`,
        `Template.Page.SiteForm`, `Hub.Page.ToolSiteForm`, `Workflow.Page.LowerManyForm`,
        `Workflow.Page.MoveForm`);
      * a check that keeps nothing (`Template.Page.AnswersForm`, `StepType.Page.TryForm`,
        `Hub.Page.ToolArgs`);
      * a form over a stored action, which is the agent's tool: the answers of a card
        (`Wait :answer`, `:give`), the proof of a raise (`Wait :put_evidence`), a person's roles
        (`ProjectMember :add`, `:change_role`), a template's use (`Workflow
        :create_from_template`), a trigger (`Trigger :add`, `:edit`), a workflow's settings,
        level and memory (`Workflow :update_settings`, `:lower_level`, `:ask_level`,
        `:control_memory`), a connection's secret (`Connection :update`), a hub rule
        (`ToolChange :rule`), a client's access (`HubClient :change_scope`), a server's key
        (`HubServer :rotate_key`), the open MCPs' ceilings (`ToolChange :open_limits`), a
        server's memory cap (`MemoryAction :control_node_cap`) and the master's lists of sites
        (`Settings.SitesForm`, saved through `ScriptSitesChange :record`, `MemoryAction
        :control_sites` and `ToolChange :closed_sites`);
      * the read of every form, which holds no rows.
    * **A whole draft written around the builder** (`Workflow :save_draft`): an agent keeps one
      with `workflows.draft`, which holds the stamp it read and goes through the builder's session
      a person has open, and `MishkaAutomation.Builder.Agent` is those hand-written tools' own.
    * **What a page may hold** (`MishkaAutomation.Builder.PageParts`, #412): the hand-written
      `media.find` and `components.find` are its two actions' own.
    * **Knowledge's search for an agent** (`MishkaAutomation.Knowledge.Agent`, #240): the
      hand-written `knowledge.search` and `knowledge.ask` are its two actions' own.
    * **What a run answers its caller** (`MishkaAutomation.Run.Agent`, #146): the hand-written
      `runs.answer` is its action's own.
    * **A receipt by its id and the latest ones** (`Receipt :get_by_receipt_id`, `:recent`, #83):
      the hand-written `receipts.read` and `receipts.recent` (`MishkaAutomation.Receipts.Agent`) are
      the one way, and find a receipt that is not saved yet.
    * **Checks and learning for an agent** (`MishkaAutomation.Checks.Agent`, #420): the hand-written
      `checks.*` and `lessons.*` are its actions' own.
    * **A theme's copy** (`MishkaAutomation.Theme.Agent`, `MishkaAutomation.ThemeImport`, #215):
      the hand-written `themes.*` tools are its actions' own.
    * **Knowledge's writes with a tool of their own**: a note's add (`KnowledgeNote :add`,
      `:master_add`) is `knowledge.save` and a source's add (`KnowledgeSource :add`,
      `:master_add`) is `knowledge.add_source` (`MishkaAutomation.Hooks.HubTools`), so an agent
      finds one way to keep a note, the one that picks its memory when the call names none.
    * **Knowledge's own rows** (#230): the three memories every site has (`KnowledgeMemory
      :provision`, `:for_project`, `:notebook`), each made once by the install, the project's
      create or a person's first personal note; a note's versions (`KnowledgeNoteVersion
      :write`), written only by its add and edit; an item's mark (`KnowledgeItem :track`,
      `:withdraw`, `:restamp`), written only inside its note's actions; a share request's own
      steps (`KnowledgeShareRequest :open_for`, `:decide`, `:look_again`, `:close`, #235),
      written by the note's save, its card's answer, its trigger and its note's archive, and the
      note's `:reach`, the answer's own; a piece's writes (`KnowledgePiece
      :keep`, `:move`, `:drop`), the index job's own (#231); search's own logs
      (`KnowledgeSearch :log`, `KnowledgeRead :keep`, `KnowledgeNoteDay :count`, #232); an
      embedding space's change of state (`KnowledgeSpace :swap`, `:hold`, `:retire`) and its
      vectors (`KnowledgeVector :keep`, `:drop`), its jobs' own (#236); a capture (#237,
      `KnowledgeCapture`), a person's own on the Knowledge page, with its steps and its note's
      place (`KnowledgeNote :place`), its job's and `Knowledge.Capture.place/4`'s own; an eval suite
      (#242, #328, #329) made once and asked by the system (`EvalSuite :provide`,
      `:provide_workflow`, `:asked`, `:unasked`, `:changed`, `:begun`, its jobs, and those of
      `EvalFullRun`), a source's cases (`EvalCase :ship`, `:unship`), the ones a new suite takes
      along (`:copy`), what a try read outside (`:keep_reads`) and the decisions a held-back one had a part in (`:decided`), the runs that wait to be read and the cases made of them (`EvalCandidate`, `EvalCase :from_run`, `:expect_more`, `EvalSuite :take_check`, #331), which a person reads and says what they are, what a prompt in shadow found (`PromptShadow :look`, `PromptShadowAnswer`), and a run's rows
      (`EvalRun`, `EvalResult`), its run's own; what a source that captures by itself remembers of its pages (`KnowledgeSourceEntry`, #238) and
      its run's captures (`KnowledgeCapture :from_source`); the triggers' read,
      `:mark_old`, `:purge`, `:index`, `:give_up`, `:forget` and `:embed`.
    * **The same delete under a second name**: `WorkflowDraft :pruned`, `Signal :trimmed`,
      `RunEvent :trimmed`, `Receipt :purged`, each one slice of a sweep.

  The settings forms whose work is theirs alone are declared, each with its rule below:
  `Settings.LimitsForm`, `Settings.JobsForm`, `Settings.StandInForm`, `Decisions.RulesForm` and
  `Triggers.DefaultsForm`, and the page's switches, `Settings.Switches`, whose `:state` reads
  what they hold. The computed lists with no table (`MemoryWorkflow`, `MemoryFailure`,
  `MemoryNode`, `StepTypeField`, `StepTypeHook`, `StepTypeWorkflow`, the rules tables
  `HubSiteRule` and `HubRowRule`, `GatheredItem`, the events of a gathered run, and `ProviderCatalogModel`, the models a provider's plugin lists
  that it has not added) are declared: each reads as its actor. Each of these resources but `MemoryNode` has a tenant (`strategy :context`,
  `global? true`), so a site admin's agent finds them on its own site, as the page shows them to
  that admin, and a master's on the site the call names; a form saves for the site
  `MishkaAutomation.Helpers.FormSite` picks. `MemoryNode`, the servers' own numbers, has none
  and stays a master's.

  ## Rules

  The hub's own security is never widened by an agent, and the strictest rule wins
  (`MishkaAutomation.Hub.Rules`), so a site may make any of these stricter and none looser.

    * `:person`: what widens the hub or who reaches it. Making, rotating, revoking or changing a
      key (`HubClient`, AGENTS.md rule 27); an MCP's making, change, turning on again and removal
      (`HubMcp`) and its list of people (`HubMcpPerson`); an outside server's making, change,
      limits, key, turning on again and removal (`HubServer`); ending a person's sign-in at a
      server (`HubSignIn :end_sign_in`); a tool's policy, a hub rule, an open MCP, a built-in
      MCP turned off or on, the sites with open MCPs and their ceilings (`ToolChange`, whose Ash
      rules say the same, `MishkaAutomation.Hub.AgentRules`). One action turns a built-in MCP
      off and on, and turning it on widens the hub, so both wait for a person.
    * `:person`: the machines of the coding agents (`CodingMachine`): changing one, giving it work
      again and unpairing it say where an agent may work and with what.
    * `:person`: the coding tasks (`CodingTask`) and what is said to their agents
      (`CodingMessage`): no agent makes work for an agent, has a branch pushed, frees itself from
      a stop or speaks as a person.
    * `:person`: people and trust. A person's roles and their removal from Automation
      (`ProjectMember`, `Removal`); answering, giving or taking back a decision card and its
      proof (`Wait :answer`, `:give`, `:take_back`, `:put_evidence`, `:undo_level_answer`);
      raising a level, taking a raise back or setting a workflow's own rule to go up and to drop
      (`Workflow :raise_level`, `:undo_raise`, `:set_trust_rule`);
      setting, changing or deleting a budget (`Budget :set`, `:change`, `:remove`), which may raise
      what a site spends;
      publishing (`Workflow :publish`, `:restore`, `:go_live`), and letting a version answer a share of the runs
      (`VersionShare`).
    * `:person`: settings that loosen a limit. The site's limits (`Settings.LimitsForm`), what a
      role may do and a provider's limits (`Settings.StandInForm`), the triggers' defaults, which
      hold whether a webhook must be signed (`Triggers.DefaultsForm`), the sites that may write a
      script language (`ScriptSitesChange :record`), the sites and the servers' caps of memory
      runs (`MemoryAction :control_sites`, `:control_node_cap`), a step type turned on again
      (`StepTypeSwitch :turn_on`), a block on a kind of step lifted (`BlockRule :destroy`),
      a pack of checks switched off or made smaller, and one of its checks made weaker
      (`CheckPack`, `:set_check`, the `:ask_…` ones, #420), and what a check found marked as
      known (`Finding :know`, `:ask_known`, #337): an agent never lets its own work through.
    * `:person`: a connection's secret, which would pass through the agent to be typed
      (`Connection :create`, `:update`), and its removal; a webhook's new secret, handed back once
      (`Trigger :new_secret`).
    * `:person`: where a site's prompts and its provider's key go (`ModelProvider :create`,
      `:update`, `ModelProviderKey :add`, `:update`): its address, its headers, its keys and its
      monthly cap. An agent that read a hidden instruction must not send either elsewhere.
    * `:person`: a chat account of the site (`ChannelAccount`): connecting it takes secrets a
      person pastes, and how much it hears, that it goes on after a pause and that it ends are
      theirs too, and so is what it hears in one room (`ChannelRoom :arrange`), who of the chat may
      do what (`ChannelAccount :rule`), and who is whom there (`ChannelLinkCode :make`, whose code
      lets its holder act as its person, `ChannelIdentity :unlink`). Pausing one asks,
      and so does sending a message once more that was not delivered (`ChannelDelivery :again`).
    * `:person`: deleting for good: a workflow, a project, a named draft, an alert, a saved
      template, a connection, a chat channel. A removal with no undo is permanent in the Library
      (it asks first, ADR 0030 point 1); the rule keeps it for a person, and the Library counts it
      as a person's.
    * `:person`: marking an example of a suite as wrong (`EvalCase :mark_wrong`): an agent could take out the
      one its own change does not pass.
    * `:ask`: starting a workflow for real (`Run :start` when `sandbox` is false, as a call that
      leaves it out runs, so a sandbox run of stand-ins runs alone; `:start_from` always) and
      every change to what runs on its own: a workflow paused, resumed, archived, brought back,
      moved or set to run another way, its memory runs controlled, a try dropped; a trigger
      added, changed, switched, removed or brought back; a run stopped; an alert muted; a site's
      or a server's memory runs controlled; a step type turned off; an MCP or a server paused;
      the models of the jobs (`ModelJob :set` and `:clear` too), a model added or changed, whose
      price is what the budgets count (`Model :add`, `:update`), and the cards' reminders; a chat channel made
      or changed (`Channel :create`, `:update`), which says where a connection's signed messages
      go; the
      Settings page's switches (`Settings.Switches`): Automation on or off for the site, a
      plugin, a provider or a model on or off, and the order of the hooks around a step.

  A try in the sandbox reaches nothing outside: `workflows.dry_run` and `workflows.try` run it alone, and the derived
  `Trigger :send_test` and `Workflow :create_step_type_try` run as the site sets them. Everything
  else is a read, a draft, or a change that only narrows what runs (`Workflow :lower_level`,
  `BlockRule :create`), and runs as the site sets it. A new or copied workflow and a lowered
  level write their row of the levels' ledger (`LevelChange :record`) as the action's own
  listener; the raise is kept for a person on `Workflow :raise_level` (its Ash rule), not on the
  row, so these run through the hub.

  ## The loop guard

  A call from a run (`MishkaAutomation.Engine.Origin`, `context.shared.automation_origin`) holds
  to the triggers' loop guard on every action that starts a run: `Run :start`, `:master_start`,
  `:start_from` and `:master_start_from` all carry `MishkaAutomation.Resources.Changes.HubStart`,
  so a master's twin is guarded as the site's action is. The actions that fire triggers or send
  signals (`Trigger :fire`, `:signal`, `:hear`, `:tick`) are the engine's and left out.
  """

  alias MishkaAutomation.{
    AgentTurn,
    Alert,
    AnswerChange,
    Arrival,
    AssistantMessage,
    BlockRule,
    Bot,
    BotHold,
    BotItem,
    BotRule,
    BotTalk,
    BotTeam,
    BotTool,
    Branch,
    Budget,
    BulkRow,
    BulkWork,
    Channel,
    ChannelAccount,
    ChannelCard,
    ChannelDelivery,
    ChannelEvent,
    ChannelIdentity,
    ChannelLinkCode,
    ChannelRoom,
    ChannelSocket,
    CheckPack,
    CodingFile,
    CodingHostChange,
    CodingLine,
    CodingMachine,
    CodingMessage,
    CodingSubmit,
    CodingTask,
    Connection,
    ConnectionCall,
    ConnectionChange,
    DurableRecord,
    Effect,
    EvalCandidate,
    EvalCase,
    EvalFullRun,
    EvalResult,
    EvalRun,
    EvalSuite,
    Finding,
    GatheredEvent,
    HubCall,
    HubClaim,
    HubClient,
    HubDoor,
    HubKey,
    HubMcp,
    HubMcpPerson,
    HubOAuthClient,
    HubOAuthCode,
    HubOAuthConsent,
    HubOAuthToken,
    HubOperationRow,
    HubRule,
    HubServer,
    HubSignIn,
    KnowledgeCapture,
    KnowledgeItem,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeNoteDay,
    KnowledgeNoteVersion,
    KnowledgePiece,
    KnowledgeRead,
    KnowledgeSearch,
    KnowledgeShareRequest,
    KnowledgeSource,
    KnowledgeSourceEntry,
    KnowledgeSpace,
    KnowledgeVector,
    LedgerExport,
    LessonEvidence,
    LessonReview,
    LessonRow,
    LevelChange,
    LogExport,
    MemoryAction,
    MemoryStat,
    PeopleRow,
    PriceList,
    Project,
    ProjectMember,
    PromptShadow,
    PromptShadowAnswer,
    Receipt,
    ReceiptCount,
    RefusedStreak,
    Removal,
    Run,
    RunEvent,
    RunExport,
    SavedTemplate,
    ScriptSitesChange,
    Signal,
    Skill,
    SkillCategory,
    SkillCategoryOrder,
    SkillFile,
    SkillUse,
    SkillVersion,
    SpendHold,
    StartCount,
    StepRun,
    StepTypeSwitch,
    TemplateFeature,
    ToolChange,
    Trigger,
    TriggerChange,
    Usage,
    UsageDay,
    Version,
    VersionShare,
    Wait,
    Workflow,
    WorkflowDraft
  }

  @engine "the engine's own: its policy refuses every person"
  @conformed "the conformance test's own job and marks (#263): its policy refuses every person"
  @every_site "a read across every site, for the core's site check, a master's All sites rows or a job; a master reads a site through the twin"
  @one_row "a master's page reads one row of any site by id; an agent reads the site's list"
  @primary "the primary read that relationships load through; an agent reads the named list beside it"
  @no_rows "a form holds no rows, so its read answers nothing"
  @pick "a page's pick or search box, never saved: the page reads with it"
  @sign_in "the hub's sign-in records, written by the sign-in, the consent page or the agent's own registration, never on anyone's behalf"
  @download "a file for a person to download from the page; an agent reads the list it is made from"
  @line "a line written only by the action it records"
  @builder "a window of the workflow builder's canvas over its open draft, which makes no change by itself; an agent changes the canvas through workflows.apply, which runs this form's own action"

  @builder_forms [
    MishkaAutomation.Builder.Rename,
    MishkaAutomation.Builder.MoveStep,
    MishkaAutomation.Builder.ValuePick,
    MishkaAutomation.Builder.AddPipe,
    MishkaAutomation.Builder.StepSetup,
    MishkaAutomation.Builder.ScheduleSetup,
    MishkaAutomation.Coding.Hosts.GitHub.PullRequestSetup,
    MishkaAutomation.Coding.Step.SessionSetup,
    MishkaAutomation.Builder.ConditionSetup,
    MishkaAutomation.Builder.ScriptSetup,
    MishkaAutomation.Builder.ScriptTry,
    MishkaAutomation.Builder.ScriptHelpSearch,
    MishkaAutomation.Builder.AskSetup,
    MishkaAutomation.Builder.NotifySetup,
    MishkaAutomation.Builder.EmailSetup,
    MishkaAutomation.Builder.KnowledgeSetup,
    MishkaAutomation.Builder.StepGuard,
    MishkaAutomation.Builder.StepChecks,
    MishkaAutomation.Builder.StepSandbox,
    MishkaAutomation.Builder.RunLimit,
    MishkaAutomation.Builder.WorkflowInputs,
    MishkaAutomation.Builder.WorkflowKnowledge,
    MishkaAutomation.Builder.GroupSetup,
    MishkaAutomation.Builder.PipeRule,
    MishkaAutomation.Builder.PipeSetup,
    MishkaAutomation.Builder.RollBack,
    MishkaAutomation.Builder.PublishNote,
    MishkaAutomation.Builder.TryDraft,
    MishkaAutomation.Builder.RenameWorkflow,
    MishkaAutomation.Builder.TellOwner,
    MishkaAutomation.Builder.CompareVersions
  ]

  @picks [
    MishkaAutomation.Settings.SiteForm,
    MishkaAutomation.Decisions.DeckForm,
    MishkaAutomation.Learning.PromptPick,
    MishkaAutomation.Trust.LedgerSearch,
    MishkaAutomation.Library.Search,
    MishkaAutomation.Library.SourcePick,
    MishkaAutomation.Evals.Page.Search,
    MishkaAutomation.Evals.Page.ChecksSearch,
    MishkaAutomation.Evals.Page.ChecksPick,
    MishkaAutomation.Bots.Search,
    MishkaAutomation.Bots.Page.MailSearch,
    MishkaAutomation.People.Search,
    MishkaAutomation.People.HoldersSearch,
    MishkaAutomation.People.ProjectPick,
    MishkaAutomation.Template.Page.SiteForm,
    MishkaAutomation.Hub.Page.ToolSiteForm,
    MishkaAutomation.Workflow.Page.LowerManyForm,
    MishkaAutomation.Workflow.Page.MoveForm
  ]

  @over_actions [
    {MishkaAutomation.Library.SkillForm, "Skill :create"},
    {MishkaAutomation.Library.CategoryMoveForm, "SkillCategory :destroy"},
    {MishkaAutomation.Library.SkillVersionForm, "Skill :new_version"},
    {MishkaAutomation.Decisions.AnswerForm, "Wait :answer"},
    {MishkaAutomation.Decisions.RejectForm, "Wait :answer"},
    {MishkaAutomation.Decisions.ChangesForm, "Wait :answer"},
    {MishkaAutomation.Decisions.GiveForm, "Wait :give"},
    {MishkaAutomation.Bots.Page.ItemAnswerForm, "BotItem :answer"},
    {MishkaAutomation.Bots.Page.ItemRewordForm, "BotItem :reword"},
    {MishkaAutomation.Bots.Page.ItemGiveForm, "BotItem :give"},
    {MishkaAutomation.Bots.Page.ItemAwayForm, "BotItem :send_on and :close"},
    {MishkaAutomation.Bots.Page.ItemLaterForm, "BotItem :later"},
    {MishkaAutomation.Bots.Page.BotMoveForm, "Bot :move"},
    {MishkaAutomation.Bots.Page.AddForm, "Bot :move"},
    {MishkaAutomation.Bots.Page.TeamEndForm, "BotTeam :archive"},
    {MishkaAutomation.Bots.Page.TeamForm, "BotTeam :create"},
    {MishkaAutomation.Bots.Page.LeadForm, "BotTeam :edit"},
    {MishkaAutomation.Bots.Page.LevelLowerForm, "BotTeam :lower"},
    {MishkaAutomation.Bots.Page.LevelAskForm, "Bot :ask_up or BotTeam :ask_up"},
    {MishkaAutomation.Bots.Page.ToolGiveForm, "BotTool :give"},
    {MishkaAutomation.Bots.Page.SkillGiveForm, "Bot :edit"},
    {MishkaAutomation.Bots.Page.MemoryGiveForm, "Bot :edit"},
    {MishkaAutomation.Bots.Page.SignalGiveForm, "Bot :edit"},
    {MishkaAutomation.Trust.RecordForm, "Wait :put_evidence"},
    {MishkaAutomation.Trust.ExpiryForm, "Wait :put_evidence"},
    {MishkaAutomation.Trust.BudgetForm, "Budget :set and :change"},
    {MishkaAutomation.People.AccessForm, "ProjectMember :add and :change_role"},
    {MishkaAutomation.Project.PeopleForm, "ProjectMember :add"},
    {MishkaAutomation.Template.Page.UseForm, "Workflow :create_from_template"},
    {MishkaAutomation.Triggers.TriggerForm, "Trigger :add and :edit"},
    {MishkaAutomation.Workflow.Page.SettingsForm, "Workflow :update_settings"},
    {MishkaAutomation.Workflow.Page.LowerForm, "Workflow :lower_level"},
    {MishkaAutomation.Workflow.Page.PublishForm, "Workflow :go_live"},
    {MishkaAutomation.Workflow.Page.AskForm, "Workflow :ask_level"},
    {MishkaAutomation.Workflow.Page.RaiseForm, "Workflow :raise_level"},
    {MishkaAutomation.Workflow.Page.OwnRuleForm, "Workflow :set_trust_rule"},
    {MishkaAutomation.Workflow.Page.MemoryCapForm, "Workflow :control_memory"},
    {MishkaAutomation.Workflow.Page.MemoryLimitsForm, "Workflow :control_memory"},
    {MishkaAutomation.Settings.SecretForm, "Connection :update"},
    {MishkaAutomation.Settings.ChannelTestForm, "Channel :update, a send a person presses"},
    {MishkaAutomation.Channels.Page.KeysForm, "ChannelAccount :check"},
    {MishkaAutomation.Channels.Page.RolesForm, "ChannelAccount :rule"},
    {MishkaAutomation.Settings.ProviderKeyForm,
     "ModelProvider :create and :update, Connection :create and ModelProviderKey :add"},
    {MishkaAutomation.Settings.ProviderLimitsForm, "ModelProvider :update"},
    {MishkaAutomation.Settings.ProviderModelForm,
     "Model :add and :update, and ModelProvider :test"},
    {MishkaAutomation.Settings.UseForJobForm, "ModelJob :set"},
    {MishkaAutomation.Hub.RuleForm, "ToolChange :rule"},
    {MishkaAutomation.Hub.Page.ScopeForm, "HubClient :change_scope"},
    {MishkaAutomation.Hub.Page.ServerKeyForm, "HubServer :rotate_key"},
    {MishkaAutomation.Hub.Page.ServerLimitsForm, "HubServer :limits"},
    {MishkaAutomation.Hub.Page.TakeOffForm, "HubMcpPerson :remove"},
    {MishkaAutomation.Hub.Page.LongResultsForm, "Settings.LimitsForm :save, which a person does"},
    {MishkaAutomation.Knowledge.Page.NoteEditForm, "KnowledgeNote :edit"},
    {MishkaAutomation.Knowledge.Page.NoteMoveForm, "KnowledgeNote :move"},
    {MishkaAutomation.Knowledge.Page.CaptureForm, "KnowledgeCapture :start"},
    {MishkaAutomation.Knowledge.Page.CapturePlaceForm, "KnowledgeNote :place"},
    {MishkaAutomation.Knowledge.Eval.CaseForm, "EvalCase :add and :edit"},
    {MishkaAutomation.Evals.Page.SettingsForm, "EvalSuite :configure"},
    {MishkaAutomation.Evals.Page.SuiteForm, "EvalSuite :make"},
    {MishkaAutomation.Evals.Page.PackCheckForm, "CheckPack :add_check"},
    {MishkaAutomation.Evals.Page.JudgeForm, "ModelJob :set"},
    {MishkaAutomation.Evals.Page.PackForm, "CheckPack :make"},
    {MishkaAutomation.Learning.PromptForm, "Workflow :save_draft"},
    {MishkaAutomation.Learning.ShadowForm, "PromptShadow :start"},
    {MishkaAutomation.Learning.ShareForm, "VersionShare :start"},
    {MishkaAutomation.Evals.Page.WhenForm, "the site's night of the evals (Evals.Night.put/3)"},
    {MishkaAutomation.Evals.Page.WorkflowCaseForm, "EvalCase :add and :edit"},
    {MishkaAutomation.Evals.Page.ImportForm, "EvalCase :add and :edit, once a case"},
    {MishkaAutomation.Evals.Page.MarkForm, "EvalCandidate :keep"},
    {MishkaAutomation.Evals.Page.CheckForm, "EvalSuite :take_check"},
    {MishkaAutomation.Evals.Page.AnywayForm, "Workflow :go_live with anyway"},
    {MishkaAutomation.Evals.Page.WrongForm, "EvalCase :mark_wrong"},
    {MishkaAutomation.Evals.Page.TrialForm, "EvalFullRun :try_model"},
    {MishkaAutomation.Evals.Page.CaseModelForm, "EvalSuite :ask with a case"},
    {MishkaAutomation.Knowledge.Page.EmbeddingForm,
     "KnowledgeSpace :start, after Settings shows what it costs"},
    {MishkaAutomation.Knowledge.Page.RerankerForm,
     "the site's search settings (Reranker.pick/3)"},
    {MishkaAutomation.Knowledge.Page.VoiceForm,
     "the site's model for voice notes (VoiceModel.pick/3)"},
    {MishkaAutomation.Knowledge.Page.ShareAskForm, "KnowledgeShareRequest :ask"},
    {MishkaAutomation.Knowledge.Page.ShareApproveForm, "Wait :answer"},
    {MishkaAutomation.Settings.OpenLimitsForm, "ToolChange :open_limits"},
    {MishkaAutomation.Coding.Machines.PairForm, "CodingMachine :pair, which a person does"},
    {MishkaAutomation.Coding.Machines.EditForm, "CodingMachine :edit"},
    {MishkaAutomation.Coding.Machines.UnpairForm, "CodingMachine :unpair, which a person does"},
    {MishkaAutomation.Coding.Tasks.JobForm,
     "CodingTask :give and :again and CodingMessage :say, which a person does"},
    {MishkaAutomation.Coding.Eval.TaskCaseForm, "EvalCase :add and :edit"},
    {MishkaAutomation.Coding.Tasks.TaskForm, "CodingTask :add, which a person does"},
    {MishkaAutomation.Coding.Workspace.HostForm, "CodingHostChange :allow, which a person does"},
    {MishkaAutomation.People.HoldersForm,
     "the CMS's User :add_permission and :remove_permission, which a person does here"},
    {MishkaAutomation.Settings.NodeCapForm, "MemoryAction :control_node_cap"},
    {MishkaAutomation.Settings.SitesForm,
     "ScriptSitesChange :record, MemoryAction :control_sites and ToolChange :closed_sites"}
  ]

  @own_forms [
    MishkaAutomation.Settings.LimitsForm,
    MishkaAutomation.Settings.JobsForm,
    MishkaAutomation.Settings.StandInForm,
    MishkaAutomation.Decisions.RulesForm,
    MishkaAutomation.Triggers.DefaultsForm
  ]

  @checks [
    MishkaAutomation.Template.Page.AnswersForm,
    MishkaAutomation.StepType.Page.TryForm,
    MishkaAutomation.Library.SkillTrialForm,
    MishkaAutomation.Hub.Page.ToolArgs
  ]

  @skip [
          {HubDoor, :all, "the hub's own eight tools: find_tools, call_tool and the rest"},
          {MishkaAutomation.Builder.Agent, :all,
           "the workflow builder's own tools, hand-written: workflows.read_graph, .apply, .undo, .check and .draft"},
          {MishkaAutomation.Builder.PageParts, :all,
           "what a page may hold, hand-written: media.find and components.find"},
          {MishkaAutomation.Knowledge.Agent, :all,
           "Knowledge's own tools for an agent, hand-written: knowledge.search and knowledge.ask"},
          {MishkaAutomation.Run.Agent, :all, "a run's answer, hand-written: runs.answer"},
          {MishkaAutomation.Receipts.Agent, :all,
           "the receipts' own tools, hand-written: receipts.read and receipts.recent"},
          {MishkaAutomation.Checks.Agent, :all,
           "Checks and learning's own tools, hand-written: checks.packs, .findings, .finding and .week, lessons.active, .read and .propose"},
          {MishkaAutomation.Theme.Agent, :all,
           "a theme's copy, hand-written: themes.export, .compare, .import, .publish and .undo"},
          {MishkaAutomation.ThemeImport, :all,
           "what themes.import holds, written and read by the theme tools only"},
          {DurableRecord, :all, "Jido.Durable's own records of a run's pieces"},
          {Effect, :all,
           "the engine's outbox of a step's effects, written and delivered by its jobs"},
          {Branch, :all, "the branches of a fan-out, opened and walked by the engine's jobs"},
          {MemoryStat, :all, "the engine's counts of each minute, read by the Memory runs page"},
          {RefusedStreak, :all, "the engine's count of a connection's refusals"},
          {AnswerChange, :all, "the engine's note of a service that answers another way"},
          {StartCount, :all, "the engine's counts of the starts turned away or waited out"},
          {Arrival, :all, "the engine's count of what came to a workflow's door in a day"},
          {GatheredEvent, :all,
           "the events that wait for one run, written and taken by the engine"},
          {HubOAuthCode, :all, @sign_in},
          {HubOAuthToken, :all, @sign_in},
          {HubOAuthConsent, :all, @sign_in},
          {HubOAuthClient, :all, @sign_in},
          {HubKey, :all, "an access key's secret: a key never makes or reads a key"},
          {BulkWork, :all,
           "a person's own bulk action of the Workflows page; an agent changes a workflow with that workflow's tools"},
          {BulkRow, :all, "the workflows of a person's bulk action"},
          {RunExport, :all, @download},
          {LedgerExport, :all, @download},
          {LogExport, :all, @download},
          {LessonRow, :all,
           "the rows of the Lessons section; an agent reads the lessons themselves, notes of the kind lesson, and answers their share requests"},
          {HubOperationRow, :all,
           "the operations a person picks an API's tools from; an agent finds those that are tools with find_tools"},
          {PeopleRow, :all,
           "the rows of the People page; an agent reads who has which role through ProjectMember"},
          {Project, [:read], @primary},
          {Project, [:read_any], @every_site},
          {Project, [:pick], @pick},
          {Project, [:master_get], @one_row},
          {ProjectMember, [:read], @primary},
          {ProjectMember, [:read_any], @every_site},
          {ProjectMember, [:master_get], @one_row},
          {ProjectMember, [:first], "the first publisher, written only by the project's create"},
          {Workflow, [:read],
           "one workflow by its id is the hand-written workflows.read; a list is Workflow :list"},
          {Workflow, [:read_any], @every_site},
          {Workflow, [:pick], @pick},
          {Workflow, [:save_draft, :master_save_draft],
           "an agent keeps a whole draft through workflows.draft, over the stamp it read and in the builder a person has open"},
          {Workflow,
           [
             :count_workflows,
             :mark_unpublished,
             :keep_unpublished,
             :engine_read,
             :hand_over,
             :drop_level,
             :drop_for_failures,
             :drop_for_checks,
             :skip_runs,
             :stop_skipping,
             :start_waiting,
             :end_archived,
             :turning_away,
             :turned_away_over,
             :too_old_told,
             :wait_for,
             :needs_back,
             :cannot_read,
             :reads_again
           ], @engine},
          {Workflow, [:set_candidate], "run by a share of the runs (`VersionShare`)"},
          {Workflow, [:drop_after_failures], "run by the :run_ended signal, not by a person"},
          {Workflow, [:drop_after_checks], "run by the :check_held signal, not by a person"},
          {Workflow, [:read_step_types], "the hand-written workflows.step_types"},
          {Workflow, [:holding_model],
           "the check before a model or its provider is removed; its refusal names the workflows (`ModelUnused`)"},
          {Workflow, [:holding_channel],
           "the check before a channel is removed; its refusal names the workflows (`ChannelUnused`)"},
          {Workflow, [:holding_step_type],
           "the read under StepTypeWorkflow's list, which an agent reads for the workflows of a step type"},
          {Workflow, [:holding_plugin],
           "a plugin page's Used by: it is given the types of the plugin, which only that page puts together"},
          {Workflow, [:holding_machine],
           "a machine page's own read, told by the page whether it is the site's server runner"},
          {Workflow, [:create_ask],
           "the hidden draft of a question asked in code (`MishkaAutomation.ask/1`), made by the system"},
          {Workflow, [:sweep_template_try], "the sweep of template tries nobody kept"},
          {Run, [:read], "one run by its id is the hand-written runs.read; a list is Run :list"},
          {Run, [:read_any], @every_site},
          {Run, [:export], "the runs file's own read, a thousand rows at a time"},
          {Run,
           [
             :engine_read,
             :too_old,
             :keep_memory,
             :advance,
             :release,
             :release_held,
             :stop_children,
             :end_work,
             :release_all_held,
             :progress,
             :ask,
             :wake,
             :spare_waiting,
             :spare_held,
             :forget_pieces,
             :forget_again,
             :drop_with_workflow,
             :fail,
             :left_waiting
           ], @engine},
          {Run, [:try_example],
           "one safe try of an example, made and removed only by its suite's run"},
          {StepRun, [:read], @primary},
          {StepRun, [:every_site], @every_site},
          {StepRun, [:gate_at, :of_run],
           "the engine's reads of a run's step records: a retried group's round and the records an ended run forgets"},
          {StepRun,
           [
             :record,
             :open_gate,
             :gate,
             :open_gates_of_run,
             :open_gates_under,
             :open_in_gate,
             :count_branch,
             :close_gate,
             :cancel_gate,
             :skip,
             :slice,
             :settle,
             :settle_with_effects,
             :late,
             :say_made,
             :at_work_of_run,
             :stop,
             :keep,
             :forget
           ], @engine},
          {Wait, [:read], @primary},
          {Wait,
           [
             :engine_read,
             :open_of_child,
             :open_of_gate,
             :open,
             :open_alert,
             :open_hub,
             :open_share,
             :open_cap,
             :open_extension,
             :person_gone,
             :client_gone,
             :close,
             :withdraw,
             :child_ended,
             :expire,
             :release,
             :release_held,
             :outside_done,
             :tell_outside,
             :remind,
             :count_cards
           ], @engine},
          {Wait, [:count_waiting],
           "how many things wait for a card's one answer, written on it by the engine"},
          {Wait, [:say_then],
           "what a plugin did with an answer, written on the card by the answer itself"},
          {Wait, [:open_level], "a level card, opened only by Workflow :ask_level"},
          {Wait, [:open_of_run], "the open waits a cancelled run closes, read by :run_cancelled"},
          {Wait, [:stale_level_requests, :close_level_request],
           "run by the :workflow_moved signal, which closes a request that no longer fits"},
          {Version, [:read], @primary},
          {Version, [:read_any], @every_site},
          {Version, [:master_get], @one_row},
          {Version, [:create, :go_live], "made only by a workflow's publish or restore"},
          {Version, [:create_candidate],
           "made only by a share of the runs (`VersionShare :start`)"},
          {VersionShare, [:read], @primary},
          {VersionShare, [:engine_read, :look, :taken_back], @engine},
          {VersionShare, [:ended], "run by a workflow's publish"},
          {Version, [:in_builder, :cards],
           "a page's list of versions, a page at a time; for_workflow reads the same"},
          {WorkflowDraft, [:read], @primary},
          {WorkflowDraft, [:read_any], @every_site},
          {WorkflowDraft, [:pruned],
           "a draft past the twenty a workflow keeps, deleted by its sweep"},
          {RunEvent, [:read], @primary},
          {RunEvent, [:write, :trim, :trim_kept, :trimmed], @engine},
          {RunEvent, [:after_seq], "what a page that reconnects has not read yet"},
          {Alert, [:read], @primary},
          {Alert, [:engine_read, :check], @engine},
          {Channel, [:master_get], @one_row},
          {ChannelAccount, [:engine_read, :shaken, :heard_from, :spoken_with], @engine},
          {ChannelDelivery,
           [:engine_read, :put, :send, :claim, :part, :ended, :go_on, :lost, :trimmed], @engine},
          {ChannelRoom, [:engine_read, :see, :left, :forget, :trimmed], @engine},
          {ChannelCard, [:engine_read, :put], @engine},
          {ChannelSocket, [:engine_read, :tell, :keep, :reset], @engine},
          {ChannelIdentity, [:engine_read, :link, :trimmed], @engine},
          {ChannelLinkCode, [:engine_read, :use, :through, :took, :trimmed], @engine},
          {ChannelEvent,
           [:engine_read, :keep, :refuse, :tell, :told, :give_up, :forget, :trim, :trimmed],
           @engine},
          {MishkaAutomation.Channels.Practice.SayForm, :all,
           "what a person plays in the practice chat of a development site"},
          {MishkaAutomation.Channels.Practice.PortalForm, :all,
           "what a person plays in the practice chat of a development site"},
          {Connection, [:master_get], @one_row},
          {Connection, [:pick], @pick},
          {Connection, [:engine_read, :sign, :remind, :try_again, :skipping, :working, :used],
           @engine},
          {ConnectionCall, [:read], @primary},
          {ConnectionCall, [:record], @engine},
          {ConnectionChange, [:read], @primary},
          {ConnectionChange, [:record], @line},
          {Receipt, [:read], @primary},
          {Receipt, [:get_by_receipt_id, :recent, :master_recent],
           "receipts.read and receipts.recent read them, the first from memory while it is new"},
          {Receipt, [:save, :purge, :purged, :by_receipt_ids], @engine},
          {ReceiptCount, [:read],
           "how many receipts there were, drawn in the Control room; an agent reads receipts.recent"},
          {ReceiptCount, [:every_site], @every_site},
          {Usage, [:record], @engine},
          {SpendHold, :all,
           "a model call's hold while it is in flight, written and read only by the budget gate"},
          {AgentTurn, [:save, :take_back, :forget], @engine},
          {AgentTurn, [:read, :of_step],
           "an agent step's turns, drawn on One run's Turns tab; an agent reads the run through runs.read"},
          {AssistantMessage, :all,
           "a person's talk with the assistant, written by it and read on the builder's page"},
          {Bot, [:read], @primary},
          {Bot, [:by_account, :count_bots, :leveled, :timed, :follow_level], @engine},
          {Bot, [:list], "the Bots page's list, with each bot's numbers; an agent reads :read"},
          {Bot, [:read_any], @every_site},
          {Bot, [:master_get], @one_row},
          {BotItem, [:list], "one bot's page's mailbox; an agent reads :read"},
          {BotItem, [:read], @primary},
          {BotItem, [:master_get], @one_row},
          {BotTeam, [:read], @primary},
          {BotTeam, [:read_any], @every_site},
          {BotTeam, [:master_get], @one_row},
          {BotTeam, [:list], "the Bots page's teams, with their numbers; an agent reads :read"},
          {BotTeam, [:led, :leveled], @engine},
          {BotHold, [:read], @primary},
          {BotHold, [:read_any], @every_site},
          {BotHold, [:master_get], @one_row},
          {BotRule, [:read], @primary},
          {BotRule, [:read_any], @every_site},
          {BotRule, [:master_get], @one_row},
          {BotTool, [:read], @primary},
          {BotTool, [:read_any], @every_site},
          {BotTool, [:master_get], @one_row},
          {BotTool, [:list],
           "one bot's page's tools, with their calls today; an agent reads :read"},
          {BotTool, [:made_with], @engine},
          {BotTalk, [:read], @primary},
          {BotTalk, [:master_get], @one_row},
          {BotTalk, [:engine_read, :take, :heard, :forget, :expire], @engine},
          {BotItem,
           [
             :of_run,
             :engine_read,
             :wake_now,
             :begin,
             :hear,
             :pass,
             :to_person,
             :to_team,
             :lost,
             :heard_outside,
             :taken,
             :put_off,
             :finish,
             :end_wake,
             :introduced,
             :forget,
             :sweep
           ], @engine},
          {Workflow, [:create_for_bot, :keep_for_bot],
           "the workflow a bot runs as, written only by the bot's own actions"},
          {Run, [:wake_bot, :go_on, :forget], @engine},
          {PriceList, [:refresh],
           "it reads itself once a day; Try again is a person's, on Trust and budgets"},
          {UsageDay, [:add], "a usage row's day line, written only by the usage row's own write"},
          {Usage, [:every_site], @every_site},
          {UsageDay, [:every_site], @every_site},
          {Budget, [:every_site, :master_rows], @every_site},
          {Budget, [:master_get], @one_row},
          {Budget, [:told], @engine},
          {Budget, [:rows],
           "the Trust page's rows of the site's budgets, each with what it spent; an agent reads :read"},
          {BlockRule, [:read], @primary},
          {BlockRule, [:master_get], @one_row},
          {TriggerChange, :all, "a trigger's history, " <> @line <> ", Trigger :new_secret"},
          {ToolChange, [:read], "read through the core's activity log"},
          {ToolChange, [:cards_ended, :plugin_settings], @engine},
          {ScriptSitesChange, [:read], "read through the core's activity log"},
          {MemoryAction, [:read], "read through the core's activity log"},
          {MemoryAction, [:record], @engine},
          {StepTypeSwitch, [:read], @primary},
          {LevelChange, [:read], @primary},
          {LevelChange, [:record], @line},
          {LevelChange, [:site_rule], @engine},
          {Trigger, [:read], @primary},
          {Trigger, [:deep_stopped],
           "the count of hops the taps refused for their depth (MishkaAutomation.Triggers.DeepStops)"},
          {Trigger,
           [
             :engine_read,
             :listening,
             :listened,
             :listen_all,
             :follow_zone,
             :sync,
             :follow,
             :tick,
             :gather,
             :hear,
             :fired,
             :fire,
             :signal
           ], @engine},
          {Signal, [:read], @primary},
          {Signal, [:store, :refused, :trim, :trimmed], @engine},
          {SavedTemplate, [:read], @primary},
          {SavedTemplate, [:master_get], @one_row},
          {TemplateFeature, [:read], @primary},
          {HubClient, [:read], @primary},
          {HubClient, [:master_get, :master_of_calls], @one_row},
          {HubClient,
           [:sign_in_with_api_key, :get_by_subject, :by_sign_in, :engine_read, :remind], @engine},
          {HubClient, [:note_prefix],
           "a new key's first letters, written by the key's own making"},
          {HubClient, [:sign_in, :touch], @sign_in},
          {HubClient, [:end_at], "moved only by the machine the client is (`CodingMachine`)"},
          {MishkaAutomation.Coding.Tasks.Agent, :all, "hand-written: the tasks.* tools"},
          {CodingTask, [:read], @primary},
          {CodingTask, [:master_get], @one_row},
          {CodingTask,
           [
             :engine_read,
             :claim,
             :progress,
             :hear,
             :hand_in,
             :wrong,
             :for_step,
             :for_eval,
             :next_round,
             :holding_skill,
             :drop,
             :given,
             :tell_step,
             :look_again,
             :ask,
             :answered,
             :let_go,
             :quiet,
             :trim,
             :trimmed
           ], @engine},
          {CodingFile, [:read], @primary},
          {CodingFile, [:write, :replaced], @line},
          {CodingHostChange, [:read], "read through the core's activity log"},
          {CodingHostChange, [:standing], @engine},
          {CodingLine, [:read], @primary},
          {CodingLine, [:write], @line},
          {CodingMessage, [:read], @primary},
          {CodingMessage, [:hint, :sent_back, :ask, :answer, :told, :close], @engine},
          {CodingSubmit, [:read], @primary},
          {CodingSubmit,
           [
             :engine_read,
             :open,
             :renew,
             :arrive,
             :rerun,
             :send_out,
             :hear,
             :finish,
             :tell,
             :silent
           ], @engine},
          {CodingMachine, [:read], @primary},
          {CodingMachine, [:master_get], @one_row},
          {CodingMachine, [:pick], @pick},
          {CodingMachine, [:pair, :new_code, :new_key],
           "hands a pairing code once to the person on the page"},
          {CodingMachine, [:pair_agent], "the hand-written machines.pair"},
          {CodingMachine,
           [:by_key, :engine_read, :bind, :exchange, :hear, :burn, :close, :forget],
           "a pairing, a runner's call and the machines' own sweeps: its policy refuses every person"},
          {HubCall, [:read], @primary},
          {HubCall, [:master_get], @one_row},
          {HubCall, [:engine_read, :log, :claim, :settle, :flush_open, :forget], @engine},
          {HubClaim, :all, "the door's own note of a keyed call, so it runs once"},
          {HubServer, [:read], @primary},
          {HubServer, [:master_get], @one_row},
          {HubServer,
           [
             :live,
             :engine_read,
             :take_check,
             :note_failure,
             :note_refused,
             :note_answer,
             :put_client
           ], @engine},
          {HubServer, [:pick],
           "a person chooses which operations of an outside service become tools"},
          {HubServer, [:call_tool],
           "the door to an outside server's tools, which the hub offers as that server's own tools"},
          {HubSignIn, [:read], @primary},
          {HubSignIn,
           [
             :of_people,
             :by_pending,
             :keep_token,
             :keep_pending,
             :take_pending,
             :touch,
             :forget_token
           ], @sign_in},
          {HubMcp, [:read], @primary},
          {HubMcp, [:master_get], @one_row},
          {HubMcp, [:live], @every_site},
          {HubRule, [:kept, :every_kept, :keep, :rewrite, :put_back, :take_away, :forget],
           "the system's own reads and writes of the kept rules, behind ToolChange :rule; their policy refuses every person"},
          {HubMcpPerson, [:read], @primary},
          {HubMcpPerson, [:master_get], @one_row},
          {KnowledgeMemory, [:provision], "the Site memory, made once by Automation's install"},
          {KnowledgeMemory, [:for_project],
           "a project's memory, made by the project's own create"},
          {KnowledgeMemory, [:tidying, :tidy, :tidy_failed], @engine},
          {KnowledgeMemory, [:notebook],
           "a person's notebook, made by their first personal note's add"},
          {KnowledgeNote, [:read], @primary},
          {KnowledgeNote, [:add, :master_add],
           "Knowledge's own tool keeps a note: knowledge.save, which keeps it in the person's notebook, or a run's project, when the call names no memory"},
          {KnowledgeSource, [:add, :master_add],
           "Knowledge's own tool adds a source: knowledge.add_source"},
          {KnowledgeNote, [:engine_read, :mark_old, :purge], @engine},
          {KnowledgeNote, [:place, :master_place],
           "a captured note's place, written only by the capture of the person who captured it"},
          {KnowledgeCapture, [:read], @primary},
          {KnowledgeCapture,
           [:engine_read, :run, :advance, :placed, :fail, :from_source, :forget], @engine},
          {KnowledgeSource, [:read], @primary},
          {KnowledgeSource, [:engine_read, :run, :ran, :fail, :purge], @engine},
          {MishkaAutomation.ModelProvider,
           [:cap_told, :conformed, :conform, :conform_failed, :tested, :engine_read], @conformed},
          {MishkaAutomation.ModelProvider, [:test, :master_test],
           "\"Test it\" makes real model calls that cost the site money: a person presses it on the Provider page"},
          {MishkaAutomation.Model, [:conformed, :checked, :tried_safety], @conformed},
          {KnowledgeSourceEntry, :all,
           "what a source that captures by itself remembers of what it found, written only by its run"},
          {KnowledgeCapture, [:start, :master_start, :today],
           "a person's own capture on the Knowledge page; an agent keeps a note with knowledge.save, and a bot captures through Knowledge.Capture.start/4"},
          {KnowledgeNote, [:of_version],
           "the read a version reaches its note through, archived ones too; an agent reads the note itself"},
          {KnowledgeNoteVersion, [:read], @primary},
          {KnowledgeNoteVersion, [:of_waiting],
           "which notes wait for a person, asked by the hub itself before it hands on a note's words"},
          {KnowledgeNoteVersion, [:write], "a version, written only by its note's add and edit"},
          {KnowledgeItem, [:read], @primary},
          {KnowledgeItem, [:engine_read, :index, :give_up], @engine},
          {KnowledgeItem, [:track, :withdraw, :restamp],
           "an item's mark, written only inside its note's add, edit, approve, reach, mark_old and archive"},
          {KnowledgeShareRequest, [:read], @primary},
          {KnowledgeShareRequest, [:engine_read, :open_for, :decide, :look_again, :close],
           @engine},
          {KnowledgeNote, [:reach, :learn, :propose_lessons], @engine},
          {KnowledgePiece, [:read], @primary},
          {KnowledgePiece, [:keep, :move, :drop],
           "a piece, written only by its item's index job"},
          {KnowledgeSearch, [:read], @primary},
          {KnowledgeSearch, [:engine_read, :forget], @engine},
          {KnowledgeSearch, [:log], "a search's log, written only by search itself"},
          {KnowledgeRead, [:read], @primary},
          {KnowledgeRead, [:keep], "what a step read, written only by search itself"},
          {KnowledgeNoteDay, [:read], @primary},
          {KnowledgeNoteDay, [:count],
           "a note's finds of the day, written only by search itself"},
          {KnowledgeSpace, [:read], @primary},
          {KnowledgeSpace, [:engine_read, :embed, :embed_failed, :purge], @engine},
          {KnowledgeSpace, [:swap, :hold, :retire],
           "a space's change of state, written only by its embed job and its start"},
          {KnowledgeVector, [:read], @primary},
          {KnowledgeVector, [:keep, :drop],
           "a vector, written only by its space's embed and purge jobs"},
          {EvalSuite, [:read], @primary},
          {EvalSuite, [:engine_read, :run, :run_failed, :nightly, :settings_changed], @engine},
          {EvalSuite, [:provide, :provide_workflow, :asked, :unasked, :changed, :begun],
           "a suite's own: made once when first read, asked by what it tests, the settings, the night or a full run"},
          {EvalSuite, [:everywhere], @every_site},
          {EvalSuite, [:to_run], "what a full run takes; an agent reads overview"},
          {EvalFullRun, [:read], @primary},
          {EvalFullRun, [:engine_read, :night, :advance], @engine},
          {EvalCase, [:read], @primary},
          {EvalCase, [:everywhere], @every_site},
          {EvalCase, [:copy], "an example a new suite takes along, written only by its make"},
          {EvalCase, [:keep_reads, :decided],
           "what a try of a workflow's case read outside, kept only by its suite's run"},
          {EvalCase, [:ship, :unship], "a source's case, kept in step only by its suite's run"},
          {EvalCase, [:removed, :purged], "the nightly purge's own"},
          {EvalCase, [:bring_back, :master_bring_back],
           "Undo on the page's toast, right after a case is removed there"},
          {EvalCase, [:from_run, :expect_more],
           "an example made from a run a person read, written only by what they said of it"},
          {EvalSuite, [:take_check, :master_take_check],
           "the check a person takes for a problem they named while reading runs"},
          {EvalCandidate, [:read], @primary},
          {EvalCandidate, [:offer, :checked],
           "a run that waits to be read, written only by its source and its suite"},
          {EvalCandidate, [:waiting],
           "runs that wait for a person to read them, with what a card's answer said"},
          {EvalCandidate, [:keep, :master_keep, :put_aside, :master_put_aside],
           "a person reads a run and says whether it was good; an agent never says it for them"},
          {Finding, [:read], @primary},
          {Finding, [:note, :over, :agreed],
           "what a check found, written only by the engine and by the answer of a second person"},
          {Finding, [:asked_of_run, :run_stopped],
           "the findings of a cancelled run that wait for a second person, ended by :run_cancelled"},
          {PromptShadow, [:read], @primary},
          {PromptShadow, [:engine_read, :look, :counted, :ended], @engine},
          {PromptShadowAnswer, [:read], @primary},
          {PromptShadowAnswer, [:keep], "a run's comparison, written only by its shadow"},
          {LessonEvidence, [:read], @primary},
          {LessonEvidence, [:keep],
           "what a lesson rests on, written only with it or by its writer"},
          {LessonReview, [:read], @primary},
          {LessonReview, [:open, :finish],
           "what the lesson writer was asked and what came of it, written only by itself"},
          {EvalRun, [:read], @primary},
          {EvalRun, [:everywhere], @every_site},
          {EvalRun, [:begin, :progress, :finish, :finish_apart, :fail, :halt],
           "a run, written only by its suite's run"},
          {EvalResult, [:read], @primary},
          {EvalResult, [:everywhere], @every_site},
          {EvalResult, [:keep], "a case's result, written only by its suite's run"},
          {EvalResult, [:purge, :purged], @engine},
          {Skill, [:read],
           "a site's own skills, without the global ones; an agent reads for_site"},
          {Skill, [:library, :taken],
           "the system's reads of the Library's cards and of a name a new skill takes"},
          {Skill, [:sort],
           "the skills of a removed category, moved only by SkillCategory :destroy"},
          {SkillCategory, [:read],
           "the categories a site added, without the shipped and the plugins' ones; an agent reads for_site"},
          {SkillCategoryOrder, [:read],
           "how a site arranged its categories; SkillCategory :for_site answers them in that order"},
          {SkillVersion, :all, "a skill's version, written only by the skill's own actions"},
          {SkillFile, [:read], @primary},
          {SkillFile, [:live], "the live files an AI step sends, read by the step itself"},
          {SkillFile, [:at_versions], "the files of a draft an eval run tries"},
          {SkillFile, [:of_versions],
           "the files of the versions a coding task keeps; its agent reads them with tasks.context and tasks.skill"},
          {SkillFile, [:write], "a version's file, written only by its version's write"},
          {SkillUse, :all, @engine}
        ] ++
          for(form <- @builder_forms, do: {form, :all, @builder}) ++
          for(form <- @picks, do: {form, :all, @pick}) ++
          for(
            form <- @checks,
            do: {form, :all, "a check that keeps nothing: the page shows what it found"}
          ) ++
          for(
            {form, action} <- @over_actions,
            do:
              {form, :all,
               "the form's input over a stored action, which is the agent's tool: " <> action}
          ) ++
          for(form <- @own_forms, do: {form, [:read], @no_rows})

  @person [
    {HubClient, [:issue, :rotate, :revoke, :change_scope, :trust_live]},
    {CodingMachine, [:edit, :resume, :restart, :unpair, :undo_unpair]},
    {CodingTask,
     [:add, :give, :free, :stop, :take_over, :undo_stop, :again, :check_again, :push_again]},
    {CodingMessage, [:say]},
    {HubMcp, [:add, :edit, :resume, :remove]},
    {HubMcpPerson, [:add, :remove]},
    {HubServer, [:add, :edit, :limits, :rotate_key, :resume, :remove]},
    {HubSignIn, [:end_sign_in]},
    {CodingHostChange, [:allow, :refuse]},
    {ToolChange, [:record, :rule, :hub_open, :closed_sites, :hub_group, :open_limits]},
    {ProjectMember, [:add, :change_role, :remove]},
    {Removal, [:remove, :give_back]},
    {Wait, [:answer, :give, :take_back, :put_evidence, :undo_level_answer]},
    {Workflow,
     [:publish, :restore, :go_live, :raise_level, :undo_raise, :set_trust_rule, :destroy]},
    {VersionShare,
     [:start, :master_start, :pass_over, :master_pass_over, :take_back, :master_take_back]},
    {Skill,
     [
       :go_live,
       :master_go_live,
       :go_back,
       :master_go_back,
       :turn_on,
       :master_turn_on,
       :destroy,
       :master_destroy
     ]},
    {SkillCategory, [:destroy, :master_destroy]},
    {Budget, [:set, :change, :remove]},
    {Bot, [:create, :edit, :move, :resume, :archive, :restore]},
    {BotTeam, [:create, :edit, :archive]},
    {BotHold, [:lift]},
    {BotTalk, [:give_back]},
    {BotRule, [:keep, :take_away]},
    {BotTool, [:give, :allow, :take]},
    {MishkaAutomation.Settings.LimitsForm, [:save]},
    {MishkaAutomation.Settings.StandInForm, [:save]},
    {MishkaAutomation.Triggers.DefaultsForm, [:save]},
    {ScriptSitesChange, [:record]},
    {MemoryAction, [:control_sites, :control_node_cap]},
    {StepTypeSwitch, [:turn_on]},
    {BlockRule, [:destroy]},
    {CheckPack,
     [
       :switch_off,
       :master_switch_off,
       :ask_switch_off,
       :master_ask_switch_off,
       :remove_check,
       :master_remove_check,
       :ask_remove_check,
       :master_ask_remove_check,
       :set_check,
       :master_set_check,
       :ask_check,
       :master_ask_check,
       :destroy,
       :master_destroy
     ]},
    {Finding, [:know, :master_know, :ask_known, :master_ask_known]},
    {Connection, [:create, :update, :destroy, :trust, :untrust]},
    {MishkaAutomation.ModelProvider, [:create, :update]},
    {MishkaAutomation.ModelProviderKey, [:add, :update]},
    {Channel, [:destroy]},
    {ChannelAccount,
     [:connect, :check, :set_up, :next, :back, :listen, :start_over, :resume, :rule, :disconnect]},
    {ChannelRoom, [:arrange]},
    {ChannelIdentity, [:unlink]},
    {ChannelLinkCode, [:make, :take_back]},
    {Trigger, [:new_secret, :trust, :untrust]},
    {Project, [:destroy]},
    {KnowledgeMemory, [:destroy]},
    {KnowledgeNote, [:approve, :keep_mine]},
    {KnowledgeItem, [:index_anyway]},
    {KnowledgeShareRequest, [:undo]},
    {KnowledgeSpace, [:start, :turn_off]},
    {WorkflowDraft, [:destroy]},
    {Alert, [:destroy]},
    {SavedTemplate, [:destroy]},
    {EvalCase, [:mark_wrong, :master_mark_wrong]}
  ]

  @ask [
    {Run, [:start_from, :cancel]},
    {Workflow,
     [
       :pause,
       :resume,
       :archive,
       :unarchive,
       :move,
       :update_settings,
       :control_memory,
       :drop_template_try
     ]},
    {Trigger, [:add, :edit, :switch, :remove, :bring_back]},
    {KnowledgeMemory, [:create, :update, :clean, :undo_clean]},
    {KnowledgeNote, [:archive]},
    {KnowledgeItem, [:try_again, :skip, :bring_back]},
    {EvalSuite, [:make, :master_make, :configure, :master_configure, :remove, :master_remove]},
    {EvalFullRun, [:start, :master_start, :try_model, :master_try_model]},
    {CheckPack,
     [
       :make,
       :master_make,
       :own,
       :master_own,
       :change,
       :master_change,
       :add_check,
       :master_add_check,
       :switch_on,
       :master_switch_on
     ]},
    {Finding, [:block_again, :master_block_again]},
    {EvalCase, [:remove, :master_remove, :fetch_again, :master_fetch_again]},
    {Skill,
     [
       :create,
       :master_create,
       :new_version,
       :master_new_version,
       :discard_draft,
       :master_discard_draft,
       :turn_off,
       :master_turn_off
     ]},
    {SkillCategory, [:create, :master_create, :rename, :master_rename]},
    {SkillCategoryOrder, [:save, :master_save]},
    {KnowledgeSource, [:edit, :turn, :run_now, :remove, :bring_back]},
    {Channel, [:create, :update]},
    {ChannelAccount, [:pause]},
    {ChannelDelivery, [:again]},
    {Alert, [:set]},
    {MemoryAction, [:control_site, :control_node]},
    {StepTypeSwitch, [:turn_off]},
    {HubMcp, [:pause]},
    {HubServer, [:pause]},
    {Bot, [:pause, :ask_up]},
    {BotTeam, [:lower, :ask_up]},
    {BotHold, [:hold]},
    {BotItem, [:say, :answer, :give, :send_on, :later, :close, :reopen, :send, :reword, :drop]},
    {MishkaAutomation.Settings.JobsForm, [:save]},
    {MishkaAutomation.ModelJob, [:set, :clear]},
    {MishkaAutomation.Model, [:add, :update]},
    {MishkaAutomation.Decisions.RulesForm, [:save]},
    {MishkaAutomation.Settings.Switches, [:automation, :plugin, :provider, :model, :pipeline]}
  ]

  @rules for({resource, actions} <- @person, action <- actions, do: {resource, action, :person}) ++
           for({resource, actions} <- @ask, action <- actions, do: {resource, action, :ask}) ++
           [{Run, :start, {:ask, when: [sandbox: [false]]}}]

  use MishkaCmsCore.Agent.Actions,
    domains: [MishkaAutomation],
    group: "dev",
    skip: @skip,
    rules: @rules,
    reads: [{MishkaAutomation.Settings.Switches, [:state]}]
end
