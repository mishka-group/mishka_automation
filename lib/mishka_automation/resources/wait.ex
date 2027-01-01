# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Wait do
  @moduledoc """
  What a `MishkaAutomation.Run`, or one of its branches (`branch_id`), waits for, between two
  pieces (ADR 0004), a request to raise a workflow's level (`purpose: :level`, no run,
  `MishkaAutomation.Resources.Fragments.WaitLevel`), or an alert's card (`purpose: :alert`, no
  run, `MishkaAutomation.Alert.Deliver`; answering it or its end closes it, nothing more), an MCP
  hub call that asks first (`purpose: :hub`, no run, `MishkaAutomation.Hub.Call`; approved, the
  call runs on its caller's next look, a tried one in the window that asked; the person it asks answers it without the Decisions
  area, `MishkaAutomation.Resources.Checks.OwnHubCard`): a timer (`until`), a
  person's decision (`decision`: the prompt, who answers, the form, when it expires), room in a
  budget for its step's model call (`purpose: :budget`,
  `MishkaAutomation.Resources.Fragments.WaitBudget`), or the
  backoff before a failed step's next attempt (`purpose: :retry`). Its answer, or its time, wakes
  the run: it emits `:wait_ended` (`MishkaAutomation.Engine.Signals`), which the run listens to. `open` until then; `answered`,
  `expired` or `cancelled` after, or `taken_back` when the agent whose MCP hub call it is no longer
  needs the answer, or the window a person tried it in was closed (`:window_closed`). The card of such a call, or of a run's step that uses
  such tools only, is `cancelled` when the outside server of its tools is removed
  (`:server_removed`), and the run goes on without them.

  When its branch's gate closes it closes too, after commit (`:gate_closed`, delivered by
  `AshOban.Signals`, so a closing gate never waits for a wait row). When its run is cancelled it
  closes, as the listener of `:run_cancelled`
  (`MishkaAutomation.Engine.Signals`). A wait of kind `:subflow` waits for the run a "Run another
  workflow" step started (`child_run_id`, `MishkaAutomation.StepType.Subflow`): when that run
  ends, its `:run_ended` (delivered by `AshOban.Signals`, after commit) answers the wait with
  how it ended (`:child_ended`), and the waiting step wakes as after a person's answer. Only the engine opens one. A person answers a decision when it waits for them
  by the one rule of who may answer (`MishkaAutomation.Decisions.Audience`, the Wait's
  `waits_for` and `hub_lock` calculations, checked by `MishkaAutomation.Resources.Validations.MayAnswer`); a master answers, gives and takes back a
  card through `:master_answer`, `:master_give` and `:master_take_back`, with no tenant, on the
  card's site (`MishkaAutomation.Scope`). The engine queues a wait's `:expire` job for its own time as it opens it
  (`MishkaAutomation.Engine.Walk`), under the key of the piece that opened it, so a
  job that runs again opens no second wait (identity `:one_per_key`); every minute the `:expire` trigger's scheduler also ends
  the open waits whose time has come, of every site in one query (`:engine_read`, the tenant
  taken from each wait for its job), through a partial index on open waits' `until`. A wait's job
  queued for a later time never holds that sweep back: the trigger's jobs are one per wait only
  among those due or running, so a wait whose `until` moved earlier ends at its next look, and the
  later job finds it closed and cancels itself. Reading follows the run's project role, and an MCP
  hub call's card says its record's words only to who could open that record
  (`MishkaAutomation.Resources.Preparations.Veiled`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban, MishkaAutomation.Hub.AgentRules],
    fragments: [
      MishkaAutomation.Resources.Fragments.LevelRequestTable,
      MishkaAutomation.Resources.Fragments.SiteFilter,
      MishkaAutomation.Resources.Fragments.WaitLevel,
      MishkaAutomation.Resources.Fragments.RunRecordPolicies,
      # Track D
      MishkaAutomation.Resources.Fragments.WaitCard,
      MishkaAutomation.Resources.Fragments.WaitBudget,
      MishkaAutomation.Resources.Fragments.WaitNeeds,
      MishkaAutomation.Resources.Fragments.WaitOutside
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Checks.KnowledgeReach
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  postgres do
    table "mishka_automation_waits"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :branch, on_delete: :delete
      reference :child_run, on_delete: :nilify
      reference :answered_by, on_delete: :nilify
      # Track D
      reference :given_to, on_delete: :nilify
      reference :given_by, on_delete: :nilify
    end

    custom_indexes do
      index [:branch_id], where: "branch_id IS NOT NULL", all_tenants?: true
      index [:given_by_id], where: "given_by_id IS NOT NULL", all_tenants?: true
      index [:given_to_id], where: "given_to_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:site_id, :state]
      index [:answered_by_id], all_tenants?: true
      index [:run_id], all_tenants?: true

      # the open wait a run that ended wakes (`:open_of_child`)
      index [:child_run_id],
        name: "mishka_automation_waits_open_child_run_index",
        where: "state = 'open' AND child_run_id IS NOT NULL",
        all_tenants?: true

      # the waiting cards of one person's agents (`MishkaAutomation.Hub.AskedCard.person_gone/2`)
      index ["(decision ->> 'acts_as')"],
        name: "mishka_automation_waits_open_acts_as_index",
        where: "state = 'open' AND purpose = 'hub'",
        all_tenants?: true

      index [:until],
        name: "mishka_automation_waits_open_until_index",
        where: "state = 'open' AND until IS NOT NULL",
        all_tenants?: true

      index [:site_id, :inserted_at],
        name: "mishka_automation_waits_decision_index",
        where: "kind = 'decision'"

      # who a card names and whose sandbox try it is, found from the person's side
      # (`MishkaAutomation.Decisions.Audience.waited_by/2`)
      index [:asked],
        name: "mishka_automation_waits_asked_index",
        using: "gin",
        all_tenants?: true

      index ["(decision ->> 'sandbox_for')"],
        name: "mishka_automation_waits_sandbox_for_index",
        where: "(decision ->> 'sandbox_for') IS NOT NULL",
        all_tenants?: true

      # the newest answers first, so Answered lately stops at the few it shows
      index [:site_id, :state, :answered_at, :id],
        name: "mishka_automation_waits_answered_at_index"

      # Track D
      index [:remind_at],
        name: "mishka_automation_waits_open_remind_at_index",
        where: "state = 'open' AND remind_at IS NOT NULL",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :expire do
        action :expire
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :open and not is_nil(until) and until <= now())
        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(5)
        timeout &MishkaAutomation.Engine.Limits.job_timeout/1
        actor_persister(MishkaAutomation.Engine.Actor)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Engine.Workers.Expire)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.Expire)
      end

      # `:run_ended` answers these at once; this finds the ones whose signal was lost
      trigger :child_ended do
        action :child_ended
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(child_over)
        queue(:automation)
        scheduler_cron("* * * * *")
        max_attempts(5)
        timeout &MishkaAutomation.Engine.Limits.job_timeout/1
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_opts(unique: MishkaAutomation.Resources.Changes.EnqueueAdvance.one_job())
        worker_module_name(MishkaAutomation.Engine.Workers.ChildEnded)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.ChildEnded)
      end
    end
  end

  # What an agent may do through the MCP hub (#193): a decision is a person's.
  agent_rules do
    rule [:answer, :master_answer], :person, line: gettext_noop("Answer a decision card")
  end

  actions do
    defaults [:read]

    read :cards do
      description "Reads the site's waits (every site's on All sites): the open cards the Overview counts (`MishkaAutomation.Run.List.cards/3`) and a run's soonest card (`Run.card_until`), the Runs page's waiting tile."
      multitenancy :allow_global
    end

    read :engine_read do
      description "The triggers' read: every site's waits in one query when no tenant is given (its scheduler), one site's when it is (its worker)."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :open_of_run do
      description "A run's open waits, the ones `:run_cancelled` closes."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id) and state == :open)
    end

    read :open_of_child do
      description "The open wait of a \"Run another workflow\" step whose run has ended, while the run (or branch) that waits on it is parked: the one `:run_ended` answers. A child that only parked (it waits, too) is no end; a waiter not parked yet has it answered as it parks (`MishkaAutomation.Engine.Subflow.wake_ended/3`)."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(child_run_id == ^arg(:run_id) and child_over)

      pagination keyset?: true, required?: false
    end

    read :open_of_gate do
      description "The open waits of a gate's branches: the ones `:gate_closed` closes, after commit."
      argument :gate_id, :uuid, allow_nil?: false
      filter expr(branch.gate_id == ^arg(:gate_id) and state == :open)
      pagination keyset?: true, required?: false
    end

    create :open do
      description "The engine opens a wait when a step asks for one; refused once its run or its branch ended."

      accept [
        :run_id,
        :branch_id,
        :step_id,
        :visit,
        :kind,
        :purpose,
        :until,
        :decision,
        :key,
        :child_run_id,
        :held_by_id,
        :held_amount,
        :run_left_ms,
        :needs,
        :outside_key,
        :outside_for,
        :outside_type
      ]

      argument :held_workflow_id, :uuid,
        description: "The workflow whose step a check held, when that is why a person is asked."

      change MishkaAutomation.Resources.Changes.StillGoing

      emit MishkaAutomation.Engine.Signals, :check_held,
        values: [workflow_id: arg(:held_workflow_id)],
        where: [present(:held_workflow_id)]
    end

    create :open_level do
      description "Opens a level card: a request to raise a workflow one level (`Workflow :ask_level`), with no run."
      accept [:workflow_id, :decision, :title, :asked, :remind_at, :until]
      change set_attribute(:kind, :decision)
      change set_attribute(:purpose, :level)
      change set_attribute(:step_id, "level")
      change set_attribute(:card_class, "level")
    end

    create :open_alert do
      description "Opens an alert's decision card (`MishkaAutomation.Alert.Deliver`), with no run: answering it closes it."
      accept [:decision, :title, :asked, :until, :remind_at]
      change set_attribute(:kind, :decision)
      change set_attribute(:purpose, :alert)
      change set_attribute(:step_id, "alert")
      change set_attribute(:card_class, "alert")
    end

    create :open_hub do
      description "Opens an MCP hub call's card (`MishkaAutomation.Hub.Call`), with no run: the call runs once it is approved."
      accept [:decision, :title, :asked, :until, :remind_at, :acts_with]
      change set_attribute(:kind, :decision)
      change set_attribute(:purpose, :hub)
      change set_attribute(:step_id, "hub")
      change set_attribute(:card_class, "hub")
    end

    create :open_share do
      description "Opens a share request's card (`MishkaAutomation.Knowledge.ShareCard`), with no run: answering it decides the request."
      accept [:decision, :title, :asked, :remind_at]
      change set_attribute(:kind, :decision)
      change set_attribute(:purpose, :share)
      change set_attribute(:step_id, "share")
      change set_attribute(:card_class, "share")
    end

    create :open_cap do
      description "Opens the card that asks for a higher cap (`MishkaAutomation.Spend.CapCard`), with no run: answering it raises the cap."
      accept [:decision, :title, :asked, :until, :remind_at]
      change set_attribute(:kind, :decision)
      change set_attribute(:purpose, :cap)
      change set_attribute(:step_id, "cap")
      change set_attribute(:card_class, "cap")
    end

    create :open_extension do
      description "Opens the card an extension asks a person with (`MishkaAutomation.API.ask_person/1`), with no run: the extension hears the answer."
      accept [:decision, :title, :asked, :remind_at]
      change set_attribute(:kind, :decision)
      change set_attribute(:purpose, :extension)
      change set_attribute(:step_id, "extension")
      change set_attribute(:card_class, "extension")
    end

    update :answer do
      description "A person answers a decision; its run goes on."
      require_atomic? false
      validate {TenantContext, require_master: false}

      argument :answer, :map,
        allow_nil?: false,
        description:
          "An approval takes `answer`: approved, or rejected with a `note`. A question takes its filled-in form as `answer`. The card of a failed group takes `answer`: again, carry_on or stop, each with a `note` if there is one."

      argument :anyway, :string,
        constraints: [max_length: 500],
        description:
          "On a request to go up: why a master or the site's owner raises it with a line of its gate missing."

      validate attribute_equals(:state, :open)
      validate attribute_equals(:kind, :decision)
      validate MishkaAutomation.Resources.Validations.MayAnswer
      validate MishkaAutomation.Resources.Validations.SecurityChecked
      change MishkaAutomation.Resources.Changes.AsShown
      change MishkaAutomation.Resources.Changes.AnswerOnce
      change set_attribute(:state, :answered)
      change set_attribute(:answer, arg(:answer))
      change set_attribute(:answered_at, &DateTime.utc_now/0)
      change relate_actor(:answered_by, allow_nil?: true)
      emit MishkaAutomation.Engine.Signals, :wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :branch_wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :level_changed, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitWaitEnded
      change MishkaAutomation.Resources.Changes.LevelAnswered
      change MishkaAutomation.Resources.Changes.ShareAnswered
      change MishkaAutomation.Resources.Changes.CapAnswered
    end

    update :master_answer do
      description "A person answers a decision; its run goes on, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite

      argument :answer, :map,
        allow_nil?: false,
        description:
          "An approval takes `answer`: approved, or rejected with a `note`. A question takes its filled-in form as `answer`. The card of a failed group takes `answer`: again, carry_on or stop, each with a `note` if there is one."

      argument :anyway, :string,
        constraints: [max_length: 500],
        description:
          "On a request to go up: why a master or the site's owner raises it with a line of its gate missing."

      validate attribute_equals(:state, :open)
      validate attribute_equals(:kind, :decision)
      validate MishkaAutomation.Resources.Validations.MayAnswer
      validate MishkaAutomation.Resources.Validations.SecurityChecked
      change MishkaAutomation.Resources.Changes.AsShown
      change MishkaAutomation.Resources.Changes.AnswerOnce
      change set_attribute(:state, :answered)
      change set_attribute(:answer, arg(:answer))
      change set_attribute(:answered_at, &DateTime.utc_now/0)
      change relate_actor(:answered_by, allow_nil?: true)
      emit MishkaAutomation.Engine.Signals, :wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :branch_wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :level_changed, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitWaitEnded
      change MishkaAutomation.Resources.Changes.LevelAnswered
      change MishkaAutomation.Resources.Changes.ShareAnswered
      change MishkaAutomation.Resources.Changes.CapAnswered
    end

    update :reopen_share do
      description "A share card waits again after Undo took its answer back (`MishkaAutomation.Knowledge.ShareCard.reopen/2`): nothing of the answer is left, as `:undo_level_answer` leaves a level card."
      require_atomic? false
      accept [:remind_at]
      validate attribute_equals(:purpose, :share)
      validate attribute_equals(:state, :answered)
      change filter(expr(state == :answered))

      change fn changeset, _context ->
        Ash.Changeset.force_change_attributes(
          changeset,
          MishkaAutomation.Resources.Changes.UndoLevelAnswer.reopened()
        )
      end
    end

    update :agent_add_line do
      description "The agent that asked adds a line under its waiting MCP hub card (`MishkaAutomation.Hub.AskedCard`)."
      require_atomic? false
      argument :line, :string, allow_nil?: false, constraints: [max_length: 500]
      argument :agent, :string, constraints: [max_length: 160]
      change get_and_lock_for_update()
      change {MishkaAutomation.Resources.Changes.AgentOnCard, say: :line}
    end

    update :agent_take_back do
      description "The agent that asked takes its waiting MCP hub card back: it ends with its reason and nobody answers it any more (`MishkaAutomation.Hub.AskedCard`)."
      require_atomic? false
      argument :why, :string, allow_nil?: false, constraints: [max_length: 500]
      argument :agent, :string, constraints: [max_length: 160]
      change get_and_lock_for_update()
      change {MishkaAutomation.Resources.Changes.AgentOnCard, say: :back}
    end

    update :draw_again do
      description "The record a yes would change is not as the waiting MCP hub card shows it: the card says what changed, with the values of now, and its call is held to them (`MishkaAutomation.Hub.AskedCard`)."
      require_atomic? false
      argument :shown, :map, allow_nil?: false
      argument :call, :struct, constraints: [instance_of: MishkaAutomation.HubCall]
      argument :seen, :map, allow_nil?: false
      change get_and_lock_for_update()
      change {MishkaAutomation.Resources.Changes.AgentOnCard, say: :again}
    end

    update :server_removed do
      description "The outside server of the tools a yes would run was removed: they can't run any more, so the waiting card ends and its run, when it has one, goes on (`MishkaAutomation.Hub.AskedCard`)."
      require_atomic? false
      argument :server, :string, allow_nil?: false, constraints: [max_length: 160]
      change get_and_lock_for_update()
      change {MishkaAutomation.Resources.Changes.AgentOnCard, say: :gone}
      emit MishkaAutomation.Engine.Signals, :wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :branch_wait_ended, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitWaitEnded
    end

    update :person_gone do
      description "The person a yes would run the call as may use the hub no more: it can't run, so the waiting MCP hub card ends (`MishkaAutomation.Hub.AskedCard`)."
      require_atomic? false
      change get_and_lock_for_update()
      change {MishkaAutomation.Resources.Changes.AgentOnCard, say: :person_gone}
    end

    update :client_gone do
      description "The key or sign-in that asked was revoked or ran out: only it could fetch the answer, so the waiting MCP hub card ends (`MishkaAutomation.Hub.AskedCard`)."
      require_atomic? false

      argument :how, :string,
        allow_nil?: false,
        constraints: [match: ~r/\A(revoked|ended|sign_in)\z/]

      change get_and_lock_for_update()
      change {MishkaAutomation.Resources.Changes.AgentOnCard, say: :client_gone}
    end

    update :window_closed do
      description "The window a person tried the call in was closed: its answer has nowhere to show and nothing runs after it, so the waiting MCP hub card ends (`MishkaAutomation.Hub.TriedCard`)."
      require_atomic? false
      change get_and_lock_for_update()
      change {MishkaAutomation.Resources.Changes.AgentOnCard, say: :closed}
    end

    update :close do
      description "Its run was cancelled (`:run_cancelled`): it ends without waking anything."
      validate attribute_equals(:state, :open)
      change set_attribute(:state, :cancelled)

      change MishkaAutomation.Resources.Changes.OutsideClosed
    end

    update :withdraw do
      description "The extension that asked needs no answer any more: its waiting card ends, with why (`MishkaAutomation.API.withdraw/4`)."
      require_atomic? false
      argument :why, :string, constraints: [max_length: 500]
      change get_and_lock_for_update()
      validate attribute_equals(:state, :open)
      change MishkaAutomation.Resources.Changes.CardWithdrawn
    end

    update :child_ended do
      description "The run a \"Run another workflow\" step waits for has ended: the wait is answered with how it ended, and its run goes on."
      require_atomic? false
      validate attribute_equals(:state, :open)
      validate attribute_equals(:kind, :subflow)
      change filter(expr(state == :open))
      change set_attribute(:state, :answered)
      change set_attribute(:answered_at, &DateTime.utc_now/0)
      change MishkaAutomation.Resources.Changes.ChildEnded
      emit MishkaAutomation.Engine.Signals, :wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :branch_wait_ended, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitWaitEnded
    end

    update :expire do
      description "Its time came: a timer ends, a decision times out; its run goes on. A run or branch that ended meanwhile is not woken (`Changes.Expire`), and a card answered meanwhile keeps its answer."
      require_atomic? false
      validate attribute_equals(:state, :open)
      change filter(expr(state in [:open, :cancelled]))
      change set_attribute(:state, :expired)
      change MishkaAutomation.Resources.Changes.Expire
      emit MishkaAutomation.Engine.Signals, :level_changed, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :branch_wait_ended, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitWaitEnded
    end
  end

  policies do
    # In a run, no card that asks to share a note that is still one person's own.
    policy action([
             :document_cards,
             :deck_waiting,
             :deck_answered,
             :deck_expired,
             :deck_stopped,
             :answer,
             :master_answer
           ]) do
      authorize_if {KnowledgeReach, of: :card}
    end

    # The person whose agent made an MCP hub call answers its card (#176).
    bypass action(:answer) do
      authorize_if MishkaAutomation.Resources.Checks.OwnHubCard
    end

    # A person who may share notes answers a share request's card from Knowledge (#235).
    bypass action([:answer, :master_answer]) do
      authorize_if MishkaAutomation.Resources.Checks.ShareCard
    end

    # An editor's own cards (`:document_cards`): the read keeps only what the actor may answer.
    bypass action(:document_cards) do
      authorize_if actor_present()
    end

    # Track D: the Decisions page's deck and answers take the decision area or the workflow area;
    # the deck reads only what the actor may answer, and MayAnswer checks every answer.
    bypass action([
             :deck_waiting,
             :deck_answered,
             :deck_expired,
             :deck_stopped,
             :answer,
             :master_answer,
             :give,
             :master_give,
             :take_back,
             :master_take_back
           ]) do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: [
                      "admin:dashboard:automation:decision",
                      "admin:api:automation:decision",
                      "admin:dashboard:automation:workflow",
                      "admin:api:automation:workflow"
                    ]}
    end

    bypass [
      action([
        :engine_read,
        :open,
        :expire,
        :child_ended,
        :release,
        :release_held,
        :needs_met,
        :release_needing,
        :tell_outside,
        :remind,
        :count_cards
      ]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    bypass [
      action([:open_of_run, :close]),
      signal_in(MishkaAutomation.Engine.Signals, :run_cancelled)
    ] do
      authorize_if always()
    end

    bypass [
      action([:open_of_child, :child_ended]),
      signal_in(MishkaAutomation.Engine.Signals, :run_ended)
    ] do
      authorize_if always()
    end

    bypass [
      action([:open_of_gate, :close]),
      signal_in(MishkaAutomation.Engine.Signals, :gate_closed)
    ] do
      authorize_if always()
    end

    policy action([
             :engine_read,
             :open_of_gate,
             :open_of_child,
             :child_ended,
             :open,
             :open_level,
             :open_alert,
             :open_hub,
             :open_share,
             :open_cap,
             :open_extension,
             :reopen_share,
             :agent_add_line,
             :agent_take_back,
             :draw_again,
             :server_removed,
             :person_gone,
             :client_gone,
             :window_closed,
             :expire,
             :release,
             :release_held,
             :needs_met,
             :release_needing,
             :outside_done,
             :tell_outside,
             :close,
             :remind,
             :say_then,
             :count_waiting,
             :count_cards
           ]) do
      forbid_if always()
    end

    policy action([:answer, :master_answer]) do
      authorize_if always()
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:wait"

    publish_all :create, [:site_id, "changed"]
    publish_all :update, [:site_id, "changed"]
    publish_all :create, ["run", :run_id]
    publish_all :update, ["run", :run_id]
  end

  # A card says to each reader what they may open; what only the engine reads, and the reads of
  # level cards alone, are left as they are.
  preparations do
    prepare {MishkaAutomation.Resources.Preparations.Veiled,
             except: [
               :engine_read,
               :open_of_run,
               :open_of_child,
               :open_of_gate,
               :stale_level_requests,
               :level_requests,
               :master_level_requests,
               :request_rows,
               :master_request_rows
             ]}
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :step_id, :string, allow_nil?: false, public?: true
    attribute :visit, :integer, allow_nil?: false, default: 1, public?: true

    attribute :kind, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:timer, :decision, :subflow]

      description "`subflow`: it waits for the run a \"Run another workflow\" step started (`child_run_id`)."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :open
      constraints one_of: [:open, :answered, :expired, :cancelled, :taken_back]
    end

    attribute :purpose, :atom do
      allow_nil? false
      public? true
      default :step

      constraints one_of: [
                    :step,
                    :retry,
                    :level,
                    :level_gate,
                    :alert,
                    :review,
                    :hub,
                    :share,
                    :cap,
                    :extension,
                    :budget,
                    :needs,
                    :outside
                  ]

      description "`retry`: the backoff before a failed step's next attempt; `level`: a request to raise a workflow's level, with no run; `level_gate`: the level gate asks a person before a step runs; `alert`: an alert's decision card, with no run; `review`: a step's Guard asks a person to look at it, before it runs, at its result, or when it failed after its tries; `share`: a note asks to be shared wider (`MishkaAutomation.Knowledge.ShareCard`), with no run; `cap`: a budget or a model provider asks for a higher cap (`MishkaAutomation.Spend.CapCard`), with no run; `extension`: an extension asks a person (`MishkaAutomation.API.Card`), with no run; `budget`: a step's model call waits for room in a budget (`held_by_id`); `needs`: a step waits for something it cannot run without, such as a tool that is off (`needs`); `outside`: a step waits for something outside the run (`MishkaAutomation.Engine.Outside`)."
    end

    attribute :key, :string do
      public? true
      constraints max_length: 300

      description "The piece that opened it (`MishkaAutomation.Engine.Piece.durable_id/1`): a job that runs again finds it instead of opening a second."
    end

    attribute :until, :utc_datetime_usec, public?: true
    attribute :decision, :map, public?: true

    attribute :acts_with, {:array, :string} do
      sensitive? true
      select_by_default? false

      description "The permissions the person an MCP hub card acts as held when it was asked. Private: only the card's lock reads them, in the database (`MishkaAutomation.Decisions.Audience.hub_lock/1`)."
    end

    attribute :answer, :map, public?: true
    attribute :answered_at, :utc_datetime_usec, public?: true
    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :run, MishkaAutomation.Run, public?: true

    belongs_to :workflow, MishkaAutomation.Workflow do
      public? true
      read_action :read_any
      description "The workflow a level card asks to raise; nil on a run's wait."
    end

    belongs_to :branch, MishkaAutomation.Branch, public?: true

    belongs_to :child_run, MishkaAutomation.Run do
      public? true

      description "The run a \"Run another workflow\" step started and waits for (kind `:subflow`)."
    end

    belongs_to :answered_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :run_cancelled, :close, read_action: :open_of_run, args: [:run_id]

      on :run_ended, :child_ended,
        read_action: :open_of_child,
        args: [:run_id],
        delivery: {AshOban.Signals, queue: :automation}

      on :workflow_moved, :close_level_request,
        read_action: :stale_level_requests,
        args: [:workflow_id, workflow_level: :level, workflow_state: :state],
        inputs: [workflow_level: :level, workflow_state: :state]

      on :gate_closed, :close_of_gate,
        action: :close,
        read_action: :open_of_gate,
        args: [:gate_id],
        delivery: {AshOban.Signals, queue: :automation}
    end
  end

  calculations do
    calculate :child_over,
              :boolean,
              expr(
                kind == :subflow and state == :open and
                  child_run.state in [:succeeded, :failed, :cancelled] and
                  ((is_nil(branch_id) and run.state == :waiting) or
                     (not is_nil(branch_id) and branch.state == :waiting))
              ) do
      public? false

      description "Whether the run it waits for has ended while the run (or branch) that waits is parked: it is to be answered."
    end
  end

  identities do
    identity :one_per_key, [:key]
  end
end
