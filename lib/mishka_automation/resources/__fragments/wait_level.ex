# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WaitLevel do
  @moduledoc """
  A level card (#37, #56): a request to raise a workflow one level, kept as a decision wait with no
  run (`purpose: :level`, its `workflow`), so Decisions lists, reminds, gives and answers it as any
  other card. `MishkaAutomation.Resources.Changes.AskLevel` opens it.

    * `:level_requests` reads one site's open requests, the oldest first (`:master_level_requests`
      every site's, a master on All sites): the list "Asking to go up" of Trust and budgets. A
      viewer of the workflow's project reads them, as a run's cards are read.
    * `:put_evidence` (`:master_put_evidence`) puts one of the gate's lines a person records on
      the request, or takes it off the record (`off`): what was done or seen, when, by whom and a
      run or page that shows it, or for the expiry date the day the raise ends
      (`MishkaAutomation.Resources.Changes.PutEvidence`). A person who may raise levels or a
      publisher of the workflow's project does it, while the request is open.
    * Answering it (`:answer`) approves or refuses the raise
      (`MishkaAutomation.Resources.Changes.LevelAnswered`): only a person who may raise levels
      may, up to their ceiling (`MishkaAutomation.Resources.Validations.MayAnswer`,
      `MishkaAutomation.Workflow.Trust.ceiling/2`).
    * It closes by itself when it no longer fits its workflow: the workflow's level changed (a
      raise, a lower, a drop, a raise taken back) so it no longer stands at the level the request
      was asked from, or it was paused or archived (`:workflow_moved`, inline, read with
      `:stale_level_requests`, closed with `:close_level_request`). A raise taken back puts the
      workflow back at the level its request was asked from, so the request it opened again
      stays open. It also ends when nobody answered it in its site's `request_days`
      (`MishkaAutomation.Workflow.Trust.rule/1`): its `until`, which the `:expire` trigger sweeps.
      Either way the workflow's history keeps a `closed` or `expired` line
      (`MishkaAutomation.Resources.Changes.LevelRequestEnded`), and a new request may be asked.
    * `:undo_level_answer` (`:master_undo_level_answer`) takes the answer back, for the person
      who gave it and only for `MishkaAutomation.Workflow.Trust.undo_seconds/0` after: a raise
      goes back down, and the request is open again with its evidence; the ledger keeps the undo
      (`MishkaAutomation.Resources.Changes.UndoLevelAnswer`). Only a person who may raise levels
      runs it (the owner, a master, or a publisher with a ceiling), as only such a person answers it.

  It is the first of `MishkaAutomation.Wait`'s fragments, so its bypass for `:level_requests` is
  read before `MishkaAutomation.Resources.Fragments.RunRecordPolicies`, whose project check goes
  through a run a level card does not have.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  actions do
    read :level_requests do
      description "One site's open requests to go up, the oldest first."
      filter expr(purpose == :level and state == :open)
      prepare build(sort: [inserted_at: :asc, id: :asc])
    end

    read :master_level_requests do
      description "Every site's open requests to go up, the oldest first: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      filter expr(purpose == :level and state == :open)
      prepare build(sort: [inserted_at: :asc, id: :asc])
    end

    read :stale_level_requests do
      description "A workflow's open request to go up that no longer fits it: asked from another level than `workflow_level`, or the workflow is paused or archived (`workflow_state`). `:workflow_moved` closes it, so the read waits for an answer that is being given and leaves an answered one out."
      argument :workflow_id, :uuid, allow_nil?: false
      argument :workflow_level, :integer, allow_nil?: false
      argument :workflow_state, :atom, allow_nil?: false

      filter expr(
               purpose == :level and state == :open and workflow_id == ^arg(:workflow_id) and
                 (^arg(:workflow_state) in [:paused, :archived] or
                    fragment("(?->>'from')::integer", decision) != ^arg(:workflow_level))
             )

      prepare build(lock: :for_update)
      pagination keyset?: true, required?: false
    end

    update :close_level_request do
      description "Its workflow moved (`:workflow_moved`): the request closes, and the workflow's history says why."
      require_atomic? false
      argument :workflow_level, :integer, allow_nil?: false
      argument :workflow_state, :atom, allow_nil?: false
      validate attribute_equals(:purpose, :level)
      validate attribute_equals(:state, :open)
      change filter(expr(state == :open))
      change set_attribute(:state, :cancelled)
      emit MishkaAutomation.Engine.Signals, :level_changed, dynamic?: true
      change {MishkaAutomation.Resources.Changes.LevelRequestEnded, how: :closed}
    end

    update :put_evidence do
      description "Puts one line of a request's gate on record, or takes it off."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :line, :string, allow_nil?: false
      argument :text, :string, constraints: [max_length: 500]
      argument :at, :string, constraints: [max_length: 60]
      argument :by_id, :uuid
      argument :link, :string, constraints: [max_length: 120]
      argument :until, :utc_datetime_usec
      argument :off, :boolean, default: false
      validate {MishkaAutomation.Resources.Validations.SitePeople, field: :by_id}
      change MishkaAutomation.Resources.Changes.PutEvidence
    end

    update :master_put_evidence do
      description "Puts one line of a request's gate on record, or takes it off, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :line, :string, allow_nil?: false
      argument :text, :string, constraints: [max_length: 500]
      argument :at, :string, constraints: [max_length: 60]
      argument :by_id, :uuid
      argument :link, :string, constraints: [max_length: 120]
      argument :until, :utc_datetime_usec
      argument :off, :boolean, default: false
      validate {MishkaAutomation.Resources.Validations.SitePeople, field: :by_id}
      change MishkaAutomation.Resources.Changes.PutEvidence
    end

    update :undo_level_answer do
      description "Takes back the answer of a request to go up, for its answerer, a moment after: the request is open again."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate attribute_equals(:purpose, :level)
      validate attribute_equals(:state, :answered)
      change MishkaAutomation.Resources.Changes.UndoLevelAnswer
      emit MishkaAutomation.Engine.Signals, :level_changed, dynamic?: true
    end

    update :master_undo_level_answer do
      description "Takes back the answer of a request to go up, for its answerer, a moment after, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:purpose, :level)
      validate attribute_equals(:state, :answered)
      change MishkaAutomation.Resources.Changes.UndoLevelAnswer
      emit MishkaAutomation.Engine.Signals, :level_changed, dynamic?: true
    end
  end

  policies do
    bypass [
      action([:stale_level_requests, :close_level_request]),
      signal_in(MishkaAutomation.Engine.Signals, :workflow_moved)
    ] do
      authorize_if always()
    end

    bypass action(:level_requests) do
      forbid_unless {AccessPermissions, permissions: @areas}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end

    policy action([:undo_level_answer, :master_undo_level_answer]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}

      authorize_if expr(
                     exists(
                       workflow.project.members,
                       user_id == ^actor(:id) and not is_nil(raise_to)
                     )
                   )
    end

    policy action([:put_evidence, :master_put_evidence]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher, through: [:workflow]}
    end
  end
end
