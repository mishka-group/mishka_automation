# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trigger do
  @moduledoc """
  One thing that may start a run of a workflow (#15, #56): a schedule, a webhook, a CMS event, a
  named signal, or a type another extension adds (`MishkaAutomation.TriggerType`). A trigger is a
  live row outside the workflow's versions: switching it off works at once, with no publish.

  ## The builder's triggers and the rows

  The draft's `triggers` are designed in the builder; the first is the main start. Each time the
  workflow goes live (`:publish`, `:restore`), each one is copied onto its own row with
  `from_draft: true` (`MishkaAutomation.Resources.Changes.SyncTriggers`), known by `start_key`, the
  trigger's own key (the main one's is `"trigger"`), so moving or renaming the group it starts in
  keeps the row and its secret: made the first time, then its type and settings follow the draft, while its
  switch, its secret and when it last fired stay; a start that left the draft gets `removed_at`.
  The Triggers tab edits those rows only through the builder; it can switch them off. Every other
  row is added on the Triggers tab, has no `start_key`, and is never touched by a publish. A draft that
  was never published has no row from the builder yet, and nothing fires for a workflow that is not
  active (`MishkaAutomation.Resources.Changes.StartRun` refuses it).

  ## How each fires

    * `schedule`: every minute AshOban's `:tick` scheduler reads, over every site at once
      (`:engine_read`), the rows whose `next_at` has come, and each job fires its row once
      (`MishkaAutomation.Resources.Changes.Tick`), then moves `next_at` on.
    * `event`: the tap Automation adds to the CMS event while an active row names it
      (`MishkaAutomation.Triggers.Taps`, kept by `:listened` and `:listen_all`) checks the site
      in memory, then `MishkaAutomation.Triggers.Events.heard/3` runs `:signal`, which queues the
      `:hear` job of each row of the site that listens on it, with the event's id and data.
    * `webhook`: `MishkaAutomationWeb.WebhookController` checks the call and fires the row.
    * `signal`: `MishkaAutomation.signal/4` runs `:signal`, which queues `:hear` on each row with
      that name (`MishkaAutomation.Resources.Actions.SignalTriggers`).

  An `event` or a `webhook` that gathers (`gather` in its settings, #344) fires nothing for what it
  hears: each event is one row, and its `:gather` job starts one run over many of them
  (`MishkaAutomation.Triggers.Gather`).

  Each one fires through `:fire` (`MishkaAutomation.Resources.Actions.Fire`), which starts the
  run with `MishkaAutomation.start_run` only and stores one `MishkaAutomation.Signal`.
  `:send_test` sends a sandbox run as the person on the Triggers tab, and hands the stored signal
  back in the record's metadata (`:signal`); the row itself is not written, so nothing is
  broadcast.

  ## Who may do what

  The workflow area opens it; reading needs the `viewer` role in the workflow's project, and
  adding, changing, switching and removing need `publisher`, since a trigger acts on the live
  workflow (`MishkaAutomation.Resources.Checks.ProjectRole`). A master and a person holding all
  of Automation hold every role. `:send_test` needs `runner`, as starting a run by hand does; the
  run it starts holds the person's own rights. `:tick`, `:hear`, `:gather`, `:sync`, `:follow`, `:fired`,
  `:fire` and `:signal` are the engine's: only AshOban's private context passes them. Each of a
  person's actions has a master twin (`:master_add`, `:master_edit`, `:master_switch`,
  `:master_remove`, `:master_bring_back`, `:master_send_test`) run with no tenant on the
  workflow's site, as Blog's are (`MishkaAutomation.Scope`).

  A webhook's secret is kept sealed (`MishkaAutomation.Triggers.Secret`) in `secret`, which no page
  reads; its first eight characters are `secret_hint`. `:add` hands the whole secret back once, in
  the record's metadata (`:secret`). `:new_secret` (a publisher, `:master_new_secret` for a master)
  replaces it: the old address and signature stop at once, the new secret is handed back once
  the same way, and the change is a line of the activity log (`MishkaAutomation.TriggerChange`).

  A person who may change Automation's settings may trust a signed webhook (`:trust`, `:untrust`, their master twins): what
  it sends counts as the site's own (`MishkaAutomation.Guard.Trusted`). Each turn is a line of the same log.

  Every change is broadcast on `automation:trigger:<workflow_id>` (`MishkaAutomation.Topics.triggers/1`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, GuardedStruct.AshResource],
    notifiers: [
      Ash.Notifier.PubSub,
      MishkaAutomation.Resources.Notifiers.ListenedEvents,
      MishkaAutomation.Resources.Notifiers.MemoryNotices
    ]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.{Actions, Changes, Validations}
  alias MishkaAutomation.Resources.Checks.{InRun, Master, ProjectRole}
  alias MishkaAutomation.Resources.Validations.WorkflowNotArchived
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @settings ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  postgres do
    table "mishka_automation_triggers"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :created_by, on_delete: :nilify
      reference :trusted_by, on_delete: :nilify
    end

    identity_wheres_to_sql one_per_start: "from_draft = true"

    custom_indexes do
      index [:created_by_id], where: "created_by_id IS NOT NULL", all_tenants?: true
      index [:trusted_by_id], where: "trusted_by_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], all_tenants?: true
      index [:site_id, :type]

      index [:next_at],
        name: "mishka_automation_triggers_due_index",
        where: "type = 'schedule' AND \"on\" AND removed_at IS NULL AND next_at IS NOT NULL",
        all_tenants?: true
    end
  end

  oban do
    scheduled_actions do
      schedule :listen_all, "@reboot" do
        action :listen_all
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Triggers.Workers.ListenAll)
      end

      schedule :follow_zone, "@reboot" do
        action :follow_zone
        queue(:automation)
        max_attempts(3)
        worker_opts(unique: [period: :infinity, states: [:available, :scheduled, :retryable]])
        worker_module_name(MishkaAutomation.Triggers.Workers.FollowZone)
      end
    end

    triggers do
      trigger :tick do
        action :tick
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                type == "schedule" and on == true and is_nil(removed_at) and not is_nil(next_at) and
                  next_at <= now()
              )

        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Triggers.Workers.Tick)
        scheduler_module_name(MishkaAutomation.Triggers.Schedulers.Tick)
      end

      trigger :hear do
        action :hear
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(on == true and is_nil(removed_at))
        queue(:automation)
        scheduler_cron(false)
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Triggers.Workers.Hear)
      end

      trigger :gather do
        action :gather
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(type in ["event", "webhook"])
        queue(:automation)
        scheduler_cron(false)
        lock_for_update?(false)
        max_attempts(3)
        worker_opts(unique: MishkaAutomation.Triggers.Gather.one_job())
        worker_module_name(MishkaAutomation.Triggers.Workers.Gather)
      end
    end
  end

  guardedstruct do
    auto_wire true

    dynamic_field :settings,
      doc:
        "Its type's settings, built and checked by the type's settings module (`MishkaAutomation.TriggerType`)."
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The `:tick` scheduler's read: every site's triggers in one query when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :of_workflow do
      description "One workflow's triggers that were not removed: the builder's first, then the rest as they were added."
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id) and is_nil(removed_at))
      prepare build(sort: [from_draft: :desc, inserted_at: :asc])
    end

    read :listening do
      description "The triggers of a site that start on one CMS event or named signal: switched on, not removed, of a live workflow."
      argument :type, :string, allow_nil?: false
      argument :name, :string, allow_nil?: false

      filter expr(
               type == ^arg(:type) and on == true and is_nil(removed_at) and
                 workflow.state == :active and
                 fragment(
                   "coalesce(? ->> 'event', ? ->> 'name') = ?",
                   settings,
                   settings,
                   ^arg(:name)
                 )
             )
    end

    read :listened do
      description "The CMS event triggers that start a run: switched on, not removed, of a live workflow; one site's, or every site's when no tenant is given (`MishkaAutomation.Triggers.Taps`)."
      multitenancy :allow_global

      filter expr(
               type == "event" and on == true and is_nil(removed_at) and workflow.state == :active
             )
    end

    action :listen_all do
      description "Hands every site's CMS events to every node's taps, once a node starts (`MishkaAutomation.Triggers.Taps.sync_all/0`)."

      run fn _input, _context -> MishkaAutomation.Triggers.Taps.sync_all() end
    end

    action :follow_zone do
      description "Works out the next time of what follows a site's time zone again, once it changed."

      argument :site_id, :uuid do
        description "The site whose time zone changed; nil for every site."
      end

      run MishkaAutomation.Resources.Actions.FollowZone
    end

    create :add do
      description "Adds a trigger to a workflow, on at once."
      primary? true
      accept [:workflow_id, :type, :settings, :dedupe]
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true

      validate {TenantIsolation,
                field: :workflow_id,
                resource: MishkaAutomation.Workflow,
                message: dgettext_noop("errors", "Workflow not found or not of your site.")}

      change relate_actor(:created_by, allow_nil?: true)
      change Changes.BuildTrigger
      change Changes.MayAnswer
    end

    create :master_add do
      description "Adds a trigger to a workflow of the site named, on at once: a master."
      accept [:site_id, :workflow_id, :type, :settings, :dedupe]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite

      validate {TenantIsolation,
                field: :workflow_id,
                resource: MishkaAutomation.Workflow,
                message: dgettext_noop("errors", "Workflow not found or not of your site.")}

      change relate_actor(:created_by, allow_nil?: true)
      change Changes.BuildTrigger
      change Changes.MayAnswer
    end

    update :edit do
      description "Changes what a trigger starts on; the builder's own trigger changes only in the builder."
      primary? true
      require_atomic? false
      accept [:type, :settings, :dedupe]
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true
      validate attribute_equals(:from_draft, false)
      change Changes.BuildTrigger
      change Changes.MayAnswer
      change {Changes.Trust, turn: :kept}
    end

    update :master_edit do
      description "Changes what a trigger starts on; the builder's own trigger changes only in the builder, on any site: a master."
      require_atomic? false
      accept [:type, :settings, :dedupe]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite
      validate attribute_equals(:from_draft, false)
      change Changes.BuildTrigger
      change Changes.MayAnswer
      change {Changes.Trust, turn: :kept}
    end

    update :switch do
      description "Switches a trigger on or off, at once."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true
      argument :on, :boolean, allow_nil?: false
      change set_attribute(:on, arg(:on))
      change Changes.BuildTrigger
      change Changes.MayAnswer
    end

    update :master_switch do
      description "Switches a trigger on or off, at once, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite
      argument :on, :boolean, allow_nil?: false
      change set_attribute(:on, arg(:on))
      change Changes.BuildTrigger
      change Changes.MayAnswer
    end

    update :remove do
      description "Removes a trigger; it can be brought back. The builder's own trigger is removed only in the builder."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true
      validate attribute_equals(:from_draft, false)
      change set_attribute(:removed_at, &DateTime.utc_now/0)
    end

    update :master_remove do
      description "Removes a trigger; it can be brought back. The builder's own trigger is removed only in the builder, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite
      validate attribute_equals(:from_draft, false)
      change set_attribute(:removed_at, &DateTime.utc_now/0)
    end

    update :bring_back do
      description "Brings back a removed trigger."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true
      change set_attribute(:removed_at, nil)
      change Changes.BuildTrigger
      change Changes.MayAnswer
      change {Changes.Trust, turn: :kept}
    end

    update :master_bring_back do
      description "Brings back a removed trigger, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite
      change set_attribute(:removed_at, nil)
      change Changes.BuildTrigger
      change Changes.MayAnswer
      change {Changes.Trust, turn: :kept}
    end

    update :new_secret do
      description "Gives a webhook trigger a new secret: the old address and signature stop at once, the whole new secret is handed back once (metadata `:secret`), and the change is kept in the activity log (`MishkaAutomation.TriggerChange`)."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true
      validate attribute_equals(:type, "webhook")

      metadata :secret, :string do
        allow_nil? false
      end

      change Changes.SecretReplaced
      change Changes.BuildTrigger
    end

    update :master_new_secret do
      description "Gives a webhook trigger a new secret, as `:new_secret` does, on any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite
      validate attribute_equals(:type, "webhook")

      metadata :secret, :string do
        allow_nil? false
      end

      change Changes.SecretReplaced
      change Changes.BuildTrigger
    end

    update :trust do
      description "Counts the words a signed webhook brings as the site's own: a person who may change Automation's settings."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true
      validate Validations.MayTrust
      change {Changes.Trust, turn: :on}
    end

    update :master_trust do
      description "Counts the words a signed webhook brings as the site's own, on any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite
      validate Validations.MayTrust
      change {Changes.Trust, turn: :on}
    end

    update :untrust do
      description "Takes the site's trust in a signed webhook back: a person who may change Automation's settings."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true
      change {Changes.Trust, turn: :off}
    end

    update :master_untrust do
      description "Takes the site's trust in a signed webhook back, on any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite
      change {Changes.Trust, turn: :off}
    end

    update :set_limits do
      description "Sets how much somebody outside the site may start through it in a day (`MishkaAutomation.Guard.Limits`); what is left out follows the site."
      require_atomic? false
      accept []
      argument :limits, :map, allow_nil?: false
      validate {TenantContext, require_master: false}
      validate WorkflowNotArchived, before_action?: true
      change Changes.TriggerLimits
    end

    update :master_set_limits do
      description "Sets how much somebody outside the site may start through it in a day, on any site: a master."
      require_atomic? false
      accept []
      argument :limits, :map, allow_nil?: false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate WorkflowNotArchived, before_action?: true
      change TenantFromSite
      change Changes.TriggerLimits
    end

    create :sync do
      description "The engine copies one of the draft's triggers onto its own row as the workflow goes live."
      accept [:workflow_id, :type, :settings, :from_draft, :start_key]
      change Changes.BuildTrigger
    end

    update :follow do
      description "The engine makes the builder's row follow its card again."
      require_atomic? false
      accept [:type, :settings, :removed_at]

      argument :untrust, :boolean do
        default false

        description "Its workflow went back to an earlier version: nobody trusts it until a person does again."
      end

      change Changes.BuildTrigger
      change {Changes.Trust, turn: :kept}
    end

    update :tick do
      description "A schedule's time came: it fires once, by its missed-time rule, and its next time is set."
      require_atomic? false
      transaction? false
      change Changes.Tick
    end

    update :hear do
      description "A CMS event or a named signal it listens on arrived: it fires with the event's id and data."
      require_atomic? false
      transaction? false
      argument :source, :string, constraints: [max_length: 40]
      argument :event_id, :string, constraints: [max_length: 200]
      argument :payload, :map

      argument :depth, :integer do
        constraints min: 0

        description "The run's place in a chain of workflows that start each other, by signals and CMS events (`MishkaAutomation.Engine.Origin`); nil for any other source."
      end

      argument :origin, :map do
        description "The run whose change fired the CMS event (`MishkaAutomation.Engine.Origin`); nil for a person's own change."
      end

      argument :touched, {:array, :map} do
        default []

        description "The marks of words from outside its data holds (`MishkaAutomation.Guard.Words`)."
      end

      argument :writer, :map do
        description "The signed-in visitor who did it (`MishkaAutomation.Guard.Limits.visitor/2`); nil for nobody."
      end

      argument :counted, :boolean do
        default false

        description "The day's limits counted it already: a memory start that runs durable instead."
      end

      argument :once, :boolean do
        default false

        description "The event id starts a run once whatever the trigger's `dedupe` (a signal step's outbox, `MishkaAutomation.Effect`)."
      end

      change Changes.Hear
    end

    update :gather do
      description "The engine starts its workflow over the events it gathered (`MishkaAutomation.Triggers.Gather`)."
      require_atomic? false
      transaction? false
      accept []

      argument :last_look, :boolean do
        default false
        description "The job only looks whether something came late; nothing found, none follows."
      end

      change Changes.GatherEvents
    end

    update :fired do
      description "The engine keeps when a trigger last fired and when it fires next."
      accept [:last_fired_at, :next_at]
    end

    update :deep_stopped do
      description "The engine adds the hops a tap refused for their depth to the day's count (`MishkaAutomation.Triggers.DeepStops`)."

      argument :count, :integer, allow_nil?: false, constraints: [min: 1]
      argument :at, :utc_datetime_usec, allow_nil?: false
      argument :on, :date, allow_nil?: false

      change atomic_update(
               :deep_stops,
               expr(
                 if deep_stopped_on == ^arg(:on) do
                   deep_stops + ^arg(:count)
                 else
                   ^arg(:count)
                 end
               )
             )

      change set_attribute(:deep_stopped_on, arg(:on))
      change set_attribute(:deep_stopped_at, arg(:at))
    end

    action :fire, :struct do
      description "Fires a trigger with what arrived: the checks, the start and the stored signal, under the workflow's lock."
      constraints instance_of: MishkaAutomation.Signal
      argument :trigger, :struct, allow_nil?: false, constraints: [instance_of: __MODULE__]
      argument :source, :string, constraints: [max_length: 40]
      argument :event_id, :string, constraints: [max_length: 200]
      argument :payload, :map
      argument :depth, :integer, constraints: [min: 0]
      argument :once, :boolean, default: false
      argument :writer, :map
      argument :counted, :boolean, default: false
      argument :origin, :map
      argument :touched, {:array, :map}, default: []
      run Actions.Fire
    end

    update :send_test do
      description "Sends a test of the trigger as the actor: a sandbox run of its workflow, stored as a test signal (metadata `:signal`); the row itself is not written."
      require_atomic? false
      validate {TenantContext, require_master: false}
      transaction? false
      accept []

      metadata :signal, :struct do
        allow_nil? false
        constraints instance_of: MishkaAutomation.Signal
      end

      change after_action(fn _changeset, trigger, context ->
               with {:ok, signal} <- Actions.Fire.send_test(trigger, context.actor) do
                 {:ok, Ash.Resource.put_metadata(trigger, :signal, signal)}
               end
             end)
    end

    update :master_send_test do
      description "Sends a test of the trigger as the actor: a sandbox run of its workflow, stored as a test signal (metadata `:signal`); the row itself is not written, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      transaction? false
      accept []

      metadata :signal, :struct do
        allow_nil? false
        constraints instance_of: MishkaAutomation.Signal
      end

      change after_action(fn _changeset, trigger, context ->
               with {:ok, signal} <- Actions.Fire.send_test(trigger, context.actor) do
                 {:ok, Ash.Resource.put_metadata(trigger, :signal, signal)}
               end
             end)
    end

    action :signal, :integer do
      description "Queues `:hear` on every trigger of the site listening on a named signal or a CMS event; answers how many."
      argument :type, :string, default: "signal", constraints: [match: ~r/^(signal|event)$/]
      argument :name, :string, allow_nil?: false
      argument :payload, :map, allow_nil?: false, default: %{}
      argument :event_id, :string, constraints: [max_length: 200]

      argument :depth, :integer do
        constraints min: 0

        description "The place in a chain of workflows of the run this starts: a \"Send a signal\" step sends one more than its run's, an event a run caused one more than the run's."
      end

      argument :origin, :map do
        description "The run whose change fired the CMS event (`MishkaAutomation.Engine.Origin`); nil for a person's own change and a \"Send a signal\" step's."
      end

      argument :touched, {:array, :map} do
        default []

        description "The marks of words from outside its data holds (`MishkaAutomation.Guard.Words`)."
      end

      argument :writer, :map do
        description "The signed-in visitor who did it (`MishkaAutomation.Guard.Limits.visitor/2`); nil for nobody."
      end

      run Actions.SignalTriggers
    end
  end

  policies do
    bypass [action_type(:read), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    bypass [
      action([
        :tick,
        :hear,
        :gather,
        :sync,
        :follow,
        :fired,
        :fire,
        :signal,
        :listen_all,
        :follow_zone
      ]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    policy action([
             :engine_read,
             :listening,
             :listened,
             :listen_all,
             :follow_zone,
             :tick,
             :hear,
             :gather,
             :sync,
             :follow,
             :fired,
             :fire,
             :signal
           ]) do
      forbid_if always()
    end

    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action([:set_limits, :master_set_limits]) do
      forbid_if InRun
      authorize_if always()
    end

    policy action([:trust, :master_trust, :untrust, :master_untrust]) do
      forbid_if InRun
      authorize_if {AccessPermissions, permissions: @settings}
    end

    policy action_type([:read, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end

    policy action([:send_test, :master_send_test]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :runner, through: [:workflow]}
    end

    policy action([
             :add,
             :master_add,
             :edit,
             :master_edit,
             :switch,
             :master_switch,
             :remove,
             :master_remove,
             :bring_back,
             :master_bring_back,
             :new_secret,
             :master_new_secret,
             :trust,
             :master_trust,
             :untrust,
             :master_untrust,
             :set_limits,
             :master_set_limits
           ]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher, through: [:workflow]}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:trigger"

    publish_all :create, [:workflow_id]
    publish_all :update, [:workflow_id], except: [:send_test, :master_send_test]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :type, :string do
      allow_nil? false
      public? true
      constraints max_length: 80, match: ~r/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)?$/
      description "The key of its `MishkaAutomation.TriggerType`."
    end

    attribute :title, :string do
      allow_nil? false
      public? true
      default ""
      constraints max_length: 200, allow_empty?: true
      description "Its title, from its type and settings (\"Every day at 02:00\")."
    end

    attribute :settings, :map do
      allow_nil? false
      public? true
      default %{}
      description "Its type's settings, as the type's settings module built them, string keys."
    end

    attribute :on, :boolean, allow_nil?: false, default: true, public?: true

    attribute :dedupe, :boolean do
      allow_nil? false
      public? true
      default true

      description "The same event twice starts one run: a repeated event id within the site's hours starts nothing."
    end

    attribute :from_draft, :boolean do
      allow_nil? false
      public? true
      default false
      description "One of the draft's triggers, copied here each time the workflow goes live."
    end

    attribute :start_key, :string do
      public? true
      constraints max_length: 40

      description "The key of the draft's trigger the row follows (`trigger` for the main one); a run it fires starts there. Empty on a row added on the Triggers tab, whose runs start at the main one."
    end

    attribute :secret, :string do
      sensitive? true

      description "A webhook's secret, sealed (`MishkaAutomation.Triggers.Secret`); never read by a page."
    end

    attribute :secret_hint, :string do
      public? true
      sensitive? true
      constraints max_length: 16

      description "The secret's first eight characters, the token of the webhook's address: the whole credential of a webhook that is not signed, so it is sensitive and never in an agent's answer."
    end

    attribute :trusted_at, :utc_datetime_usec do
      public? true

      description "Since when the site trusts it: words through it count as the site's own (`MishkaAutomation.Guard.Trusted`); nil: it does not."
    end

    attribute :limits, :map do
      allow_nil? false
      public? true
      default %{}

      description "Its own limits on words from outside by their names, and `writer_in`, where a webhook's call names its writer (`MishkaAutomation.Guard.Limits`); what is not in it follows the site."
    end

    attribute :last_fired_at, :utc_datetime_usec, public?: true
    attribute :next_at, :utc_datetime_usec, public?: true
    attribute :removed_at, :utc_datetime_usec, public?: true

    attribute :deep_stops, :integer do
      allow_nil? false
      default 0
      public? true
      constraints min: 0

      description "Hops of a chain of workflows a tap refused for their depth on `deep_stopped_on` (`MishkaAutomation.Triggers.DeepStops`)."
    end

    attribute :deep_stopped_on, :date do
      public? true
      description "The day of its site `deep_stops` counts."
    end

    attribute :deep_stopped_at, :utc_datetime_usec do
      public? true
      description "When a tap last refused a hop for its depth."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :workflow, MishkaAutomation.Workflow, allow_nil?: false, public?: true

    belongs_to :created_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end

    belongs_to :trusted_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who trusts it (`trusted_at`)."
    end

    has_many :gathered_events, MishkaAutomation.GatheredEvent
    has_many :start_counts, MishkaAutomation.StartCount

    has_many :runs, MishkaAutomation.Run do
      source_attribute :workflow_id
      destination_attribute :workflow_id
      filter expr(start_key == parent(start_key))
      description "The workflow's runs that began at this trigger's start."
    end
  end

  calculations do
    calculate :unmatched_today,
              :integer,
              {MishkaAutomation.Resources.Calculations.Today, of: :unmatched} do
      public? true
      description "Events that came today while its \"Only when\" did not hold."
    end
  end

  aggregates do
    max :last_run_at, :runs, :inserted_at do
      filter expr(sandbox == false)
      public? true

      description "When a run last began at this trigger's start, by hand or by the trigger; a try in the sandbox is none."
    end
  end

  identities do
    identity :one_per_start, [:workflow_id, :start_key] do
      where expr(from_draft == true)
      message dgettext_noop("errors", "Two of the workflow's triggers have one key.")
    end
  end
end
