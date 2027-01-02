# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation do
  @moduledoc """
  Mishka Automation's Ash domain: workflows, runs, decisions and the rest, as each stage adds them.
  Today: `MishkaAutomation.Project` with its `MishkaAutomation.ProjectMember`s, and
  `MishkaAutomation.Workflow` with its published `MishkaAutomation.Version`s and its named
  `MishkaAutomation.WorkflowDraft`s. The admin
  pages, the sidebar entry and the install plugin are wired in `MishkaAutomationWeb.Routes` and
  `MishkaAutomationWeb.SidebarMenu`.

  ## What a Lua script may call

  A script step (`MishkaAutomation.StepType.Script`) calls only the actions labelled `:script`
  below (`AshLua.Domain`), as the run's actor on the run's site, through every policy: today
  reading the site's runs (`automation.runs.list`) and workflows (`automation.workflows.list`).
  `MishkaAutomation.Script` builds the surface from these labels once.

  ## JSON:API

  A script reads the receipts as an agent does (`MishkaAutomation.Receipts.Agent`, #83), as the
  account of its token and by its `admin:api:…` permissions, and writes nothing:

    * `GET /v1/tenant/admin/mishka-automation/receipt`: the latest, newest first, kept by the
      query's `operation`, `status`, `subject_id`, `since` and `limit`;
    * `GET /v1/tenant/admin/mishka-automation/receipt/:id`: one, with its stages.

  They answer under the CMS's own `/api/json` once the host names `MishkaAutomation` among the
  domains of its `AshJsonApi.Router`, with the host's API limits.
  """

  use Ash.Domain,
    otp_app: :mishka_automation,
    validate_config_inclusion?: false,
    extensions: [AshLua.Domain, AshAi, AshJsonApi.Domain]

  lua do
    namespace "automation.runs" do
      action :list, MishkaAutomation.Run, :read, labels: [:script]
    end

    namespace "automation.workflows" do
      action :list, MishkaAutomation.Workflow, :list, labels: [:script]
    end
  end

  tools do
    tool :find_tools, MishkaAutomation.HubDoor, :find_tools
    tool :describe_tool, MishkaAutomation.HubDoor, :describe_tool
    tool :call_tool, MishkaAutomation.HubDoor, :call_tool
    tool :decision_status, MishkaAutomation.HubDoor, :decision_status
    tool :decision_add_line, MishkaAutomation.HubDoor, :decision_add_line
    tool :decision_take_back, MishkaAutomation.HubDoor, :decision_take_back
    tool :lua_docs, MishkaAutomation.HubDoor, :lua_docs
    tool :lua_eval, MishkaAutomation.HubDoor, :lua_eval
  end

  json_api do
    error_handler {MishkaCmsCore.JsonApiErrors, :plain, []}

    routes do
      base_route "/v1/tenant/admin/mishka-automation/receipt", MishkaAutomation.Receipts.Agent do
        route(:get, "/", :read_recent,
          query_params: [:operation, :status, :subject_id, :since, :limit]
        )

        route(:get, "/:id", :read_receipt)
      end
    end
  end

  resources do
    resource MishkaAutomation.Builder.Rename
    resource MishkaAutomation.Builder.MoveStep
    resource MishkaAutomation.Builder.ValuePick
    resource MishkaAutomation.Builder.AddPipe
    resource MishkaAutomation.Builder.Agent
    resource MishkaAutomation.Builder.PageParts
    resource MishkaAutomation.Builder.StepSetup
    resource MishkaAutomation.Builder.ConditionSetup
    resource MishkaAutomation.Builder.ScheduleSetup
    resource MishkaAutomation.Builder.ScriptSetup
    resource MishkaAutomation.Builder.ScriptTry
    resource MishkaAutomation.Builder.ScriptHelpSearch
    resource MishkaAutomation.Builder.AskSetup
    resource MishkaAutomation.Builder.NotifySetup
    resource MishkaAutomation.Builder.EmailSetup
    resource MishkaAutomation.Builder.KnowledgeSetup
    resource MishkaAutomation.Builder.StepGuard
    resource MishkaAutomation.Builder.StepChecks
    resource MishkaAutomation.Builder.StepSandbox
    resource MishkaAutomation.Builder.RunLimit
    resource MishkaAutomation.Builder.WorkflowInputs
    resource MishkaAutomation.Builder.WorkflowKnowledge
    resource MishkaAutomation.Builder.GroupSetup
    resource MishkaAutomation.Builder.PipeRule
    resource MishkaAutomation.Builder.PipeSetup
    resource MishkaAutomation.Builder.RollBack
    resource MishkaAutomation.Builder.PublishNote
    resource MishkaAutomation.Builder.TryDraft
    resource MishkaAutomation.Builder.RenameWorkflow
    resource MishkaAutomation.Builder.TellOwner
    resource MishkaAutomation.Builder.CompareVersions
    resource MishkaAutomation.Coding.Hosts.GitHub.PullRequestSetup
    resource MishkaAutomation.Coding.Step.SessionSetup

    resource MishkaAutomation.KnowledgeMemory do
      define :create_knowledge_memory, action: :create
      define :list_knowledge_memories, action: :read
      define :update_knowledge_memory, action: :update
      define :destroy_knowledge_memory, action: :destroy
    end

    resource MishkaAutomation.KnowledgeNote do
      define :add_note, action: :add
      define :list_notes, action: :list
      define :get_note, action: :read, get_by: :id
      define :edit_note, action: :edit
      define :approve_note, action: :approve
      define :archive_note, action: :archive
    end

    resource MishkaAutomation.KnowledgeNoteVersion do
      define :note_versions, action: :of_note, args: [:note_id]
    end

    resource MishkaAutomation.KnowledgeItem do
      define :list_knowledge_items, action: :list
      define :try_again_item, action: :try_again
      define :skip_item, action: :skip
      define :bring_back_item, action: :bring_back
    end

    resource MishkaAutomation.KnowledgePiece do
      define :item_pieces, action: :of_item, args: [:item_id]
    end

    resource MishkaAutomation.KnowledgeSpace do
      define :start_embedding, action: :start
      define :list_knowledge_spaces, action: :read
      define :turn_off_embedding, action: :turn_off
    end

    resource MishkaAutomation.KnowledgeVector

    resource MishkaAutomation.Bot do
      define :make_bot, action: :create
      define :edit_bot, action: :edit
      define :pause_bot, action: :pause
      define :resume_bot, action: :resume
      define :archive_bot, action: :archive, default_options: [return_destroyed?: true]
      define :restore_bot, action: :restore
      define :move_bot, action: :move
      define :ask_bot_up, action: :ask_up
    end

    resource MishkaAutomation.BotItem do
      define :say_to_bot, action: :say
      define :answer_for_bot, action: :answer
      define :give_bot_item, action: :give
      define :send_bot_item_on, action: :send_on
      define :bot_item_later, action: :later
      define :close_bot_item, action: :close
      define :reopen_bot_item, action: :reopen
      define :send_bot_reply, action: :send
      define :reword_bot_reply, action: :reword
      define :drop_bot_reply, action: :drop
    end

    resource MishkaAutomation.BotTool do
      define :give_bot_tool, action: :give
      define :allow_bot_tool, action: :allow
      define :take_bot_tool, action: :take
    end

    resource MishkaAutomation.BotRule do
      define :give_bot_rule, action: :keep
      define :take_bot_rule, action: :take_away
    end

    resource MishkaAutomation.BotTalk do
      define :give_talk_back, action: :give_back
    end

    resource MishkaAutomation.BotTeam do
      define :make_bot_team, action: :create
      define :edit_bot_team, action: :edit
      define :archive_bot_team, action: :archive, default_options: [return_destroyed?: true]
      define :lower_bot_team, action: :lower
      define :ask_bot_team_up, action: :ask_up
    end

    resource MishkaAutomation.BotHold do
      define :hold_bot_team, action: :hold
      define :lift_bot_hold, action: :lift
    end

    resource MishkaAutomation.EvalSuite do
      define :eval_suite, action: :of_subject, args: [:subject]
      define :configure_eval_suite, action: :configure
      define :ask_eval_run, action: :ask
      define :take_eval_check, action: :take_check, args: [:problem, :check]
    end

    resource MishkaAutomation.EvalFullRun do
      define :newest_full_run, action: :newest
    end

    resource MishkaAutomation.EvalCase do
      define :eval_cases, action: :of_suite, args: [:suite_id]
      define :add_eval_case, action: :add
      define :edit_eval_case, action: :edit
      define :hold_eval_case, action: :hold
      define :remove_eval_case, action: :remove
      define :bring_back_eval_case, action: :bring_back
      define :fetch_eval_case_again, action: :fetch_again
    end

    resource MishkaAutomation.EvalCandidate do
      define :eval_candidates, action: :waiting, args: [:suite_id]
      define :keep_eval_candidate, action: :keep, args: [:mark]
      define :put_eval_candidate_aside, action: :put_aside, args: [:why]
    end

    resource MishkaAutomation.EvalRun do
      define :eval_runs, action: :of_suite, args: [:suite_id]
      define :stop_eval_run, action: :stop
    end

    resource MishkaAutomation.EvalResult do
      define :eval_results, action: :of_run, args: [:run_id]
    end

    resource MishkaAutomation.KnowledgeSearch do
      define :list_knowledge_searches, action: :list
      define :purge_knowledge_searches, action: :purge
    end

    resource MishkaAutomation.KnowledgeRead do
      define :run_knowledge_reads, action: :of_run, args: [:run_id]
    end

    resource MishkaAutomation.KnowledgeNoteDay do
      define :note_days, action: :of_note, args: [:note_id]
    end

    resource MishkaAutomation.KnowledgeCapture do
      define :captured_today, action: :today
    end

    resource MishkaAutomation.KnowledgeShareRequest

    resource MishkaAutomation.KnowledgeSource do
      define :list_knowledge_sources, action: :list
    end

    resource MishkaAutomation.KnowledgeSourceEntry

    resource MishkaAutomation.Knowledge.Agent
    resource MishkaAutomation.Run.Agent
    resource MishkaAutomation.Receipts.Agent
    resource MishkaAutomation.Checks.Agent

    resource MishkaAutomation.CodingMachine do
      define :list_coding_machines, action: :list
      define :pair_coding_machine, action: :pair
    end

    resource MishkaAutomation.CodingTask do
      define :add_coding_task, action: :add
    end

    resource MishkaAutomation.CodingLine
    resource MishkaAutomation.CodingFile
    resource MishkaAutomation.CodingHostChange
    resource MishkaAutomation.CodingMessage
    resource MishkaAutomation.CodingSubmit
    resource MishkaAutomation.Coding.Tasks.Agent
    resource MishkaAutomation.Coding.Machines.PairForm
    resource MishkaAutomation.Coding.Machines.EditForm
    resource MishkaAutomation.Coding.Machines.UnpairForm
    resource MishkaAutomation.Coding.Tasks.JobForm
    resource MishkaAutomation.Coding.Tasks.TaskForm
    resource MishkaAutomation.Coding.Workspace.HostForm

    resource MishkaAutomation.Theme.Agent
    resource MishkaAutomation.ThemeImport

    resource MishkaAutomation.Project do
      define :create_project, action: :create
      define :get_project, action: :read, get_by: :id
      define :list_projects, action: :read
      define :update_project, action: :update
      define :destroy_project, action: :destroy
      define :master_destroy_project, action: :master_destroy
    end

    resource MishkaAutomation.ProjectMember do
      define :add_member, action: :add
      define :change_member_role, action: :change_role, args: [:role]
      define :remove_member, action: :remove
      define :master_remove_member, action: :master_remove
    end

    resource MishkaAutomation.Removal

    resource MishkaAutomation.Workflow do
      define :create_workflow, action: :create
      define :get_workflow, action: :read, get_by: :id
      define :list_workflows, action: :read
      define :save_draft, action: :save_draft, args: [:draft]
      define :publish_workflow, action: :publish
      define :restore_workflow, action: :restore, args: [:version_id]
      define :pause_workflow, action: :pause
      define :resume_workflow, action: :resume
      define :archive_workflow, action: :archive, default_options: [return_destroyed?: true]
      define :unarchive_workflow, action: :unarchive
      define :move_workflow, action: :move, args: [:project_id]
      define :lower_workflow_level, action: :lower_level, args: [:level, :reason]
      define :ask_to_raise_level, action: :ask_level, args: [:to_id, :reason]
      define :raise_workflow_level, action: :raise_level
      define :set_workflow_rule, action: :set_trust_rule, args: [:rule]
      define :destroy_workflow, action: :destroy
      define :update_workflow_settings, action: :update_settings
      define :control_workflow_memory, action: :control_memory
      define :master_control_workflow_memory, action: :master_control_memory
      define :duplicate_workflow, action: :duplicate, args: [:workflow_id]
      define :go_live, action: :go_live

      define :create_from_template, action: :create_from_template, args: [:template]
      define :master_create_from_template, action: :master_create_from_template, args: [:template]
      define :keep_template, action: :keep_template
      define :drop_template_try, action: :drop_template_try
    end

    resource MishkaAutomation.DurableRecord

    resource MishkaAutomation.Run do
      define :start_run, action: :start
      define :get_run, action: :read, get_by: :id
      define :list_runs, action: :read
      define :cancel_run, action: :cancel
      define :start_run_from, action: :start_from, args: [:run_id]
    end

    resource MishkaAutomation.StepRun do
      define :list_step_runs, action: :read
    end

    resource MishkaAutomation.Effect
    resource MishkaAutomation.StepCheck
    resource MishkaAutomation.CheckPack
    resource MishkaAutomation.Finding
    resource MishkaAutomation.MemoryStat

    resource MishkaAutomation.Branch do
      define :list_branches, action: :read
      define :list_branches_of_gate, action: :of_gate, args: [:gate_id]
    end

    resource MishkaAutomation.Wait do
      define :list_waits, action: :read
      define :answer_wait, action: :answer, args: [:answer]
      define :deck_waiting, action: :deck_waiting
      define :deck_answered, action: :deck_answered
      define :deck_expired, action: :deck_expired
      define :give_card, action: :give, args: [:to_id]
      define :take_back_card, action: :take_back
      define :level_requests, action: :level_requests
      define :put_level_evidence, action: :put_evidence, args: [:line]
    end

    resource MishkaAutomation.Version do
      define :get_version, action: :read, get_by: :id
      define :list_versions, action: :for_workflow, args: [:workflow_id]
    end

    resource MishkaAutomation.WorkflowDraft do
      define :save_draft_as, action: :save_as
      define :named_drafts, action: :for_workflow, args: [:workflow_id]
      define :replace_named_draft, action: :replace, args: [:draft]
      define :fork_draft, action: :fork, args: [:draft_id, :workflow_id]
      define :discard_draft, action: :destroy
    end

    resource MishkaAutomation.RunEvent do
      define :run_journal, action: :journal, args: [:run_id]
      define :step_log, action: :of_step, args: [:step_run_id]
      define :run_events_after, action: :after_seq, args: [:run_id, :seq]
    end

    resource MishkaAutomation.Settings.LimitsForm
    resource MishkaAutomation.Settings.JobsForm
    resource MishkaAutomation.Settings.StandInForm
    resource MishkaAutomation.Settings.Switches
    resource MishkaAutomation.Hub.RuleForm
    resource MishkaAutomation.Settings.SecretForm
    resource MishkaAutomation.Settings.ChannelTestForm
    resource MishkaAutomation.Settings.ProviderKeyForm
    resource MishkaAutomation.Settings.ProviderLimitsForm
    resource MishkaAutomation.Settings.ProviderModelForm
    resource MishkaAutomation.Settings.UseForJobForm
    resource MishkaAutomation.ProviderCatalogModel
    resource MishkaAutomation.LessonRow
    resource MishkaAutomation.PeopleRow
    resource MishkaAutomation.People.HoldersForm
    resource MishkaAutomation.People.HoldersSearch
    resource MishkaAutomation.Settings.SiteForm
    resource MishkaAutomation.Settings.SitesForm

    resource MishkaAutomation.Decisions.AnswerForm
    resource MishkaAutomation.Decisions.GiveForm
    resource MishkaAutomation.Decisions.RejectForm
    resource MishkaAutomation.Decisions.ChangesForm
    resource MishkaAutomation.Decisions.RulesForm
    resource MishkaAutomation.Decisions.DeckForm
    resource MishkaAutomation.Learning.PromptPick

    resource MishkaAutomation.RunExport do
      define :make_run_export, action: :make
      define :get_run_export, action: :read, get_by: :id
    end

    resource MishkaAutomation.BulkWork
    resource MishkaAutomation.BulkRow

    resource MishkaAutomation.LedgerExport do
      define :make_ledger_export, action: :make
      define :get_ledger_export, action: :read, get_by: :id
    end

    resource MishkaAutomation.Alert do
      define :create_alert, action: :create
      define :get_alert, action: :read, get_by: :id
    end

    resource MishkaAutomation.LogExport do
      define :make_log_export, action: :make
      define :get_log_export, action: :read, get_by: :id
    end

    resource MishkaAutomation.Connection do
      define :create_connection, action: :create
      define :get_connection, action: :read, get_by: :id
      define :get_connection_by_slug, action: :by_slug, args: [:slug], get?: true
      define :list_connections, action: :read
      define :update_connection, action: :update
      define :destroy_connection, action: :destroy
      define :list_sendable_connections, action: :sendable
      define :sign_connection, action: :sign, args: [:run_id, :name, :url]
      define :connection_used, action: :used, args: [:refused]
      define :test_connection, action: :test
    end

    resource MishkaAutomation.ModelProvider do
      define :create_model_provider, action: :create
      define :get_model_provider_by_slug, action: :by_slug, args: [:slug], get?: true
      define :list_model_providers, action: :read
      define :update_model_provider, action: :update
      define :destroy_model_provider, action: :destroy
    end

    resource MishkaAutomation.ModelProviderKey do
      define :add_model_provider_key, action: :add
      define :remove_model_provider_key, action: :remove
    end

    resource MishkaAutomation.Model do
      define :add_model, action: :add
      define :update_model, action: :update
      define :remove_model, action: :remove
    end

    resource MishkaAutomation.ModelJob do
      define :set_model_job, action: :set
      define :clear_model_job, action: :clear
      define :list_model_jobs, action: :read
    end

    resource MishkaAutomation.Skill do
      define :create_skill, action: :create
      define :new_skill_version, action: :new_version
      define :skill_go_live, action: :go_live, args: [:number]
      define :skill_go_back, action: :go_back, args: [:number, :reason]
      define :discard_skill_draft, action: :discard_draft
      define :turn_skill_off, action: :turn_off, args: [:off_reason]
      define :turn_skill_on, action: :turn_on
      define :remove_skill, action: :destroy
      define :list_site_skills, action: :for_site
    end

    resource MishkaAutomation.SkillCategory do
      define :add_skill_category, action: :create, args: [:name]
      define :rename_skill_category, action: :rename, args: [:name]
      define :remove_skill_category, action: :destroy
      define :list_skill_categories, action: :for_site
    end

    resource MishkaAutomation.SkillCategoryOrder do
      define :arrange_skill_categories, action: :save
    end

    resource MishkaAutomation.SkillVersion
    resource MishkaAutomation.SkillFile
    resource MishkaAutomation.SkillUse

    resource MishkaAutomation.ChannelAccount
    resource MishkaAutomation.ChannelSocket
    resource MishkaAutomation.ChannelRoom
    resource MishkaAutomation.ChannelEvent
    resource MishkaAutomation.ChannelDelivery
    resource MishkaAutomation.ChannelIdentity
    resource MishkaAutomation.ChannelLinkCode
    resource MishkaAutomation.ChannelCard
    resource MishkaAutomation.Channels.Page.KeysForm
    resource MishkaAutomation.Channels.Page.RolesForm
    resource MishkaAutomation.Channels.Practice.SayForm
    resource MishkaAutomation.Channels.Practice.PortalForm

    resource MishkaAutomation.Channel do
      define :create_channel, action: :create
      define :list_channels, action: :read
      define :update_channel, action: :update
      define :destroy_channel, action: :destroy
    end

    resource MishkaAutomation.ConnectionCall do
      define :record_connection_call, action: :record
    end

    resource MishkaAutomation.RefusedStreak
    resource MishkaAutomation.StartCount
    resource MishkaAutomation.Arrival
    resource MishkaAutomation.AnswerChange

    resource MishkaAutomation.PromptShadow do
      define :start_shadow, action: :start, args: [:workflow_id, :step_id]
      define :stop_shadow, action: :stop
    end

    resource MishkaAutomation.PromptShadowAnswer
    resource MishkaAutomation.LessonEvidence
    resource MishkaAutomation.LessonReview

    resource MishkaAutomation.VersionShare do
      define :start_share, action: :start, args: [:workflow_id]
      define :pass_share_over, action: :pass_over, args: [:workflow_id]
      define :take_share_back, action: :take_back, args: [:why]
    end

    resource MishkaAutomation.GatheredEvent
    resource MishkaAutomation.GatheredItem

    resource MishkaAutomation.Usage
    resource MishkaAutomation.UsageDay

    resource MishkaAutomation.PriceList do
      define :refresh_prices, action: :refresh
    end

    resource MishkaAutomation.SpendHold
    resource MishkaAutomation.AgentTurn
    resource MishkaAutomation.AssistantMessage

    resource MishkaAutomation.Budget do
      define :set_budget, action: :set
      define :master_set_budget, action: :master_set
      define :change_budget, action: :change
      define :master_change_budget, action: :master_change
      define :remove_budget, action: :remove
      define :master_remove_budget, action: :master_remove
      define :list_budgets, action: :read
    end

    resource MishkaAutomation.Receipt do
      define :get_receipt, action: :get_by_receipt_id, args: [:receipt_id]
      define :recent_receipts, action: :recent
      define :master_recent_receipts, action: :master_recent
      define :purge_receipts, action: :purge
    end

    resource MishkaAutomation.ReceiptCount

    resource MishkaAutomation.ConnectionChange

    resource MishkaAutomation.BlockRule do
      define :block_step, action: :create, args: [:pattern, :why]
    end

    resource MishkaAutomation.TriggerChange

    resource MishkaAutomation.ToolChange do
      define :change_tool, action: :record
      define :close_hub_sites, action: :closed_sites, args: [:site_ids, :reason]
      define :set_hub_open_limits, action: :open_limits, args: [:limits, :reason]
      define :switch_hub_group, action: :hub_group, args: [:group, :off]
    end

    resource MishkaAutomation.ScriptSitesChange do
      define :change_script_sites, action: :record, args: [:language, :site_ids]
    end

    resource MishkaAutomation.MemoryWorkflow
    resource MishkaAutomation.MemoryFailure
    resource MishkaAutomation.MemoryNode
    resource MishkaAutomation.StepTypeField
    resource MishkaAutomation.StepTypeHook
    resource MishkaAutomation.StepTypeWorkflow

    resource MishkaAutomation.MemoryAction do
      define :control_site_memory, action: :control_site, args: [:kind]
      define :control_node_memory, action: :control_node, args: [:kind, :node]
      define :control_node_cap, action: :control_node_cap, args: [:cap]
      define :control_memory_sites, action: :control_sites, args: [:site_ids]
      define :list_memory_actions, action: :read
    end

    resource MishkaAutomation.StepTypeSwitch do
      define :turn_step_type_off, action: :turn_off, args: [:key, :reason]
      define :turn_step_type_on, action: :turn_on, args: [:key]
    end

    resource MishkaAutomation.StepType.Page.TryForm

    resource MishkaAutomation.Workflow.Page.SettingsForm
    resource MishkaAutomation.Workflow.Page.LowerForm
    resource MishkaAutomation.Workflow.Page.PublishForm
    resource MishkaAutomation.Workflow.Page.MemoryCapForm
    resource MishkaAutomation.Workflow.Page.MemoryLimitsForm
    resource MishkaAutomation.Settings.NodeCapForm
    resource MishkaAutomation.Settings.OpenLimitsForm
    resource MishkaAutomation.Workflow.Page.AskForm
    resource MishkaAutomation.Workflow.Page.RaiseForm
    resource MishkaAutomation.Workflow.Page.OwnRuleForm
    resource MishkaAutomation.Trust.RecordForm
    resource MishkaAutomation.Trust.ExpiryForm
    resource MishkaAutomation.Trust.BudgetForm
    resource MishkaAutomation.Trust.LedgerSearch
    resource MishkaAutomation.Library.Search
    resource MishkaAutomation.Library.SourcePick
    resource MishkaAutomation.Library.CategoryMoveForm
    resource MishkaAutomation.Library.SkillForm
    resource MishkaAutomation.Library.SkillTrialForm
    resource MishkaAutomation.Library.SkillVersionForm
    resource MishkaAutomation.Workflow.Page.LowerManyForm
    resource MishkaAutomation.Workflow.Page.MoveForm

    # Projects page: "Add people" of a project's People
    resource MishkaAutomation.Project.PeopleForm

    # People: "Give access", "Add a role" and a role's Edit
    resource MishkaAutomation.People.AccessForm
    resource MishkaAutomation.People.Search
    resource MishkaAutomation.People.ProjectPick

    resource MishkaAutomation.LevelChange do
      define :level_history, action: :of_workflow, args: [:workflow_id]
      define :level_ledger, action: :ledger
    end

    resource MishkaAutomation.Trigger do
      define :list_triggers, action: :of_workflow, args: [:workflow_id]
      define :add_trigger, action: :add
      define :edit_trigger, action: :edit
      define :switch_trigger, action: :switch, args: [:on]
      define :remove_trigger, action: :remove
      define :bring_back_trigger, action: :bring_back
      define :fire_trigger, action: :fire, args: [:trigger]
      define :send_trigger_test, action: :send_test
      define :signal_triggers, action: :signal, args: [:name]
    end

    resource MishkaAutomation.Signal do
      define :signal_log, action: :log
      define :store_refused_signal, action: :refused
    end

    resource MishkaAutomation.Triggers.TriggerForm
    resource MishkaAutomation.Triggers.DefaultsForm

    resource MishkaAutomation.SavedTemplate do
      define :usable_templates, action: :usable
      define :master_usable_templates, action: :master_usable
      define :save_template, action: :save_from_workflow
      define :master_save_template, action: :master_save_from_workflow
      define :rename_saved_template, action: :rename
      define :master_rename_saved_template, action: :master_rename
      define :refresh_saved_template, action: :refresh
      define :master_refresh_saved_template, action: :master_refresh
      define :destroy_saved_template, action: :destroy
      define :master_destroy_saved_template, action: :master_destroy
    end

    resource MishkaAutomation.TemplateFeature do
      define :feature_template, action: :feature, args: [:key]
      define :unfeature_template, action: :unfeature, args: [:key]
      define :master_feature_template, action: :master_feature, args: [:key, :site_id]
      define :master_unfeature_template, action: :master_unfeature, args: [:key, :site_id]
      define :featured_templates, action: :featured
    end

    resource MishkaAutomation.Template.Page.AnswersForm
    resource MishkaAutomation.Template.Page.UseForm
    resource MishkaAutomation.Template.Page.SiteForm
    resource MishkaAutomation.HubClient
    resource MishkaAutomation.HubKey
    resource MishkaAutomation.HubCall
    resource MishkaAutomation.HubClaim
    resource MishkaAutomation.HubServer
    resource MishkaAutomation.HubOperationRow
    resource MishkaAutomation.HubSignIn
    resource MishkaAutomation.HubDoor
    resource MishkaAutomation.Hub.Page.ScopeForm
    resource MishkaAutomation.Hub.Page.ServerKeyForm
    resource MishkaAutomation.Hub.Page.ServerLimitsForm
    resource MishkaAutomation.Hub.Page.LongResultsForm
    resource MishkaAutomation.Hub.Page.TakeOffForm
    resource MishkaAutomation.Hub.Page.ToolArgs
    resource MishkaAutomation.Hub.Page.ToolSiteForm
    resource MishkaAutomation.Knowledge.Page.NoteEditForm
    resource MishkaAutomation.Knowledge.Page.NoteMoveForm
    resource MishkaAutomation.Knowledge.Page.CaptureForm
    resource MishkaAutomation.Knowledge.Page.CapturePlaceForm
    resource MishkaAutomation.Coding.Eval.TaskCaseForm
    resource MishkaAutomation.Knowledge.Eval.CaseForm
    resource MishkaAutomation.Evals.Page.SettingsForm
    resource MishkaAutomation.Evals.Page.SuiteForm
    resource MishkaAutomation.Evals.Page.WhenForm
    resource MishkaAutomation.Evals.Page.WorkflowCaseForm
    resource MishkaAutomation.Evals.Page.ImportForm
    resource MishkaAutomation.Evals.Page.JudgeForm
    resource MishkaAutomation.Evals.Page.MarkForm
    resource MishkaAutomation.Evals.Page.CheckForm
    resource MishkaAutomation.Evals.Page.PackCheckForm
    resource MishkaAutomation.Evals.Page.PackForm
    resource MishkaAutomation.Learning.PromptForm
    resource MishkaAutomation.Learning.ShadowForm
    resource MishkaAutomation.Learning.ShareForm
    resource MishkaAutomation.Evals.Page.AnywayForm
    resource MishkaAutomation.Evals.Page.WrongForm
    resource MishkaAutomation.Evals.Page.TrialForm
    resource MishkaAutomation.Evals.Page.CaseModelForm
    resource MishkaAutomation.Evals.Page.Search
    resource MishkaAutomation.Evals.Page.ChecksSearch
    resource MishkaAutomation.Evals.Page.ChecksPick
    resource MishkaAutomation.Bots.Search
    resource MishkaAutomation.Bots.Page.AddForm
    resource MishkaAutomation.Bots.Page.ItemAnswerForm
    resource MishkaAutomation.Bots.Page.ItemRewordForm
    resource MishkaAutomation.Bots.Page.ItemAwayForm
    resource MishkaAutomation.Bots.Page.ItemGiveForm
    resource MishkaAutomation.Bots.Page.ItemLaterForm
    resource MishkaAutomation.Bots.Page.LeadForm
    resource MishkaAutomation.Bots.Page.LevelLowerForm
    resource MishkaAutomation.Bots.Page.LevelAskForm
    resource MishkaAutomation.Bots.Page.MailSearch
    resource MishkaAutomation.Bots.Page.BotMoveForm
    resource MishkaAutomation.Bots.Page.MemoryGiveForm
    resource MishkaAutomation.Bots.Page.SignalGiveForm
    resource MishkaAutomation.Bots.Page.SkillGiveForm
    resource MishkaAutomation.Bots.Page.TeamEndForm
    resource MishkaAutomation.Bots.Page.TeamForm
    resource MishkaAutomation.Bots.Page.ToolGiveForm
    resource MishkaAutomation.Knowledge.Page.EmbeddingForm
    resource MishkaAutomation.Knowledge.Page.RerankerForm
    resource MishkaAutomation.Knowledge.Page.VoiceForm
    resource MishkaAutomation.Knowledge.Page.ShareAskForm
    resource MishkaAutomation.Knowledge.Page.ShareApproveForm
    resource MishkaAutomation.HubOAuthCode
    resource MishkaAutomation.HubOAuthToken
    resource MishkaAutomation.HubOAuthConsent
    resource MishkaAutomation.HubOAuthClient
    resource MishkaAutomation.HubMcp
    resource MishkaAutomation.HubRule
    resource MishkaAutomation.HubSiteRule
    resource MishkaAutomation.HubRowRule
    resource MishkaAutomation.HubMcpPerson
  end

  @doc """
  Sends the named signal `name` on `site_id`: every trigger of the site that listens on it gets a
  `:hear` job with `payload` and `event_id` (`opts`), and so starts its workflow (the Trigger's
  `:signal` action, `MishkaAutomation.Resources.Actions.SignalTriggers`). For another extension or
  a step; to send one on a telemetry event or a PubSub message with no code, list a bridge
  (`MishkaAutomation.Triggers.Bridges`). Answers how many triggers were queued.
  """
  @spec signal(String.t(), String.t(), map(), keyword()) :: non_neg_integer()
  defdelegate signal(site_id, name, payload \\ %{}, opts \\ []),
    to: MishkaAutomation.Resources.Actions.SignalTriggers

  @doc """
  Every module of a plugin kind (`:step_types`, `:templates`, ... `MishkaAutomation.Plugins`),
  the core's first, then those other extensions add on the kind's event.
  """
  @spec plugins(MishkaAutomation.Plugins.kind()) :: [module()]
  defdelegate plugins(kind), to: MishkaAutomation.Plugins, as: :all

  @doc ~s[The module of a plugin kind with `key` (`"http"`, `"my_extension.ping"`), or `:error`.]
  @spec plugin(MishkaAutomation.Plugins.kind(), String.t()) :: {:ok, module()} | :error
  defdelegate plugin(kind, key), to: MishkaAutomation.Plugins, as: :fetch

  @doc """
  What a page shows for every module of a plugin kind: its key, label, summary and settings
  module, to draw a choice and its form.
  """
  @spec plugin_infos(MishkaAutomation.Plugins.kind()) :: [MishkaAutomation.Plugins.info()]
  defdelegate plugin_infos(kind), to: MishkaAutomation.Plugins, as: :infos

  @doc """
  Asks a model one question for an extension and waits for its answer: a prompt with its values,
  a schema when a typed answer is wanted, the site, the person who asks and what it is for
  (`MishkaAutomation.AI.Ask` lists the fields). The site's model, keys and budgets are used, and
  the call counts in the site's spend:

      {:ok, %{answer: %{"tag" => "news"}}} =
        MishkaAutomation.ask(%{
          site_id: site.id,
          actor: user,
          prompt: "Give this text one tag.\n\n<<<text\n{{input.text}}\ntext>>>",
          values: %{text: body},
          schema: [%{name: "tag"}]
        })

  The extension must check itself that the person may ask: no Automation permission is asked of
  them. The question's hidden draft lives in the site's oldest project, so its cost counts in that
  project's budget too.

  `{:error, :not_available}` when Automation or its AI part is off on the site, or has no model
  there; `{:error, :timeout}`; else `{:error, reason}` with a sentence for a person, or the errors
  of a question that is not right. `MishkaAutomation.Ask.available?/2` says beforehand whether to
  show a button.
  """
  @spec ask(map()) :: {:ok, map()} | {:error, term()}
  defdelegate ask(request), to: MishkaAutomation.Ask
end
