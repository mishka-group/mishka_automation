# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run do
  @moduledoc """
  One run of a workflow, the record the Runs, One run and Overview pages read (ADR 0004). It is
  pinned to the `MishkaAutomation.Version` it started on (or, for a sandbox run of a draft, keeps
  the draft it ran), so a later publish never changes a run in flight.

  ## States

  `held` (a trigger fired while the workflow had `max_parallel_runs` runs going, or older held
  runs; it waits for a slot), `queued` (made, waiting for the engine), `running`, `waiting` (for a
  person or a timer, in a `MishkaAutomation.Wait`), `succeeded`, `failed`, `cancelled`. The engine
  moves a run through them; a person starts one and cancels one.

  ## Held runs

  Every trigger fire is its own run (`MishkaAutomation.Resources.Actions.Fire`). A workflow runs
  at most `max_parallel_runs` at once, counting runs queued, running or waiting, and its site at
  most its "Runs at once on this site" (`MishkaAutomation.Settings.Defaults.at_once/1`), counting
  runs queued or running, since a waiting run holds no job (sandbox runs count for neither); a
  fire or a run by hand over either, or while older held runs of the workflow wait, is made
  `held`, and `held_for` says which limit holds it (`:workflow` or `:site`). A trigger's start over
  the workflow's starts a minute waits the same way (`:per_minute`), for its minute, and only so
  many of a workflow's triggers' starts wait, for so long (`MishkaAutomation.Triggers.Waiting`).
  A start whose steps surely need a tool that is off waits too (`:needs`,
  `MishkaAutomation.Engine.Needs`), and one that words from outside started over a limit of their door waits for a
  person or the next day (`:guard`, `MishkaAutomation.Resources.Fragments.RunGuard`).
  A run by hand waits for no minute. When a run ends or
  starts to wait it emits `:run_ended`, and `:release_held` starts the
  oldest held runs of its site while their workflow and the site have free slots (`:release`),
  under the same lock the fire takes (`MishkaAutomation.Resources.Actions.ReleaseHeld`). Every
  five minutes `:release_all_held` does the same for every site, so a lost signal only delays
  them. Held
  runs of an archived workflow are cancelled; those of a paused one wait until it is turned on
  again. A run a person starts outside the
  sandbox waits its turn the same way (`MishkaAutomation.Resources.Changes.StartRun`).
  On the same `:run_ended`, a run that has ended stops the runs its "Run another workflow" steps
  started that still go (`:stop_children`, `MishkaAutomation.Resources.Actions.StopChildren`), so
  a child never outlives its parent.

  ## Starts

  A workflow may have several starts, each one trigger and its line of steps. A run begins at one
  of them (`start_key`: its trigger's, the one `:start` names, or the main one) and walks only
  that start's line (`MishkaAutomation.Resources.Changes.StartRun`); a step reads it as
  `trigger.start`. A run started again from a step keeps it.

  ## The engine

  Starting a run queues its `:advance` job (AshOban trigger `:advance`, queue `automation`, one
  job per run), which runs it as far as it goes (`MishkaAutomation.Engine.Advance`). A wait that
  ends emits `:wait_ended` (`MishkaAutomation.Engine.Signals`); the run listens with `:wake`, which
  queues the job again. Every five minutes the trigger's scheduler queues a job for a run that is
  queued or running and has none, so a run a crashed node left behind goes on: one query over
  every site (`:engine_read`, keyset on `id` through a partial index on live runs), each job with
  its run's site. A run that waits while no wait and no group of its own is open (`left_waiting`)
  fails with that reason at the same pace, through a partial index on the runs that go on: a wait's end wakes its
  run in one transaction, so only a restored or changed database, or an older engine, leaves one.
  Once a run has ended, `:forget_pieces` (every ten minutes, at a low priority)
  deletes its Jido.Durable records (`MishkaAutomation.Engine.DurableCleanup`).
  `:advance`, `:progress` and `:fail`
  are the engine's own: only AshOban's private context passes their policy. `:wake` runs only as the listener of `:wait_ended`.
  `:spare_waiting` and `:spare_held` are the engine's too, run by an ended card and an ended budget
  wait (`Changes.EmitWaitEnded`); no person may call them.

  ## Who may do what

  Starting a run needs the `runner` role in its workflow's project; stopping one needs its
  workflow's owner or the `publisher` role (#57: the owner, who manages the project, a master), and
  keeps who stopped it (`stopped_by`); reading needs `viewer` (`MishkaAutomation.Resources.Checks.ProjectRole`). A master and a person holding all of
  Automation hold every role. Every read, `:read_any` included, and every change keeps a site user
  to their own site's runs. The person who starts a run is kept as its actor; the engine's
  steps act as them.

  Every change is broadcast in mishka_gervaz's realtime shape, `automation:run:created|updated|destroyed`
  for every site and `automation:run:<site_id>:created|updated|destroyed` for one (a run is
  destroyed only with its workflow, `:drop_with_workflow`; the Workflows list reads the
  run's workflow row again on them), and on `automation:run:<id>` for one run's page.

  ## A trial of an eval suite

  An example of a workflow's suite runs as a run too (`:try_example`, `trial_of_id`,
  `MishkaAutomation.Evals.Trial`), in the sandbox, of a hidden copy of the workflow. It is not one of
  the workflow's runs: nobody reads it, it has no number, its changes are told on its own topic
  alone, and it is deleted as it ends.

  ## On every create and stop

    * A run starts only on a site whose Automation is on (#31,
      `MishkaAutomation.Resources.Validations.SiteOn`); runs that are going are left alone.
    * A run a trigger started says so (`MishkaAutomation.Resources.Changes.PutTriggerStart`): its
      `started_by_kind` is the trigger type's and its `started_by_label` the trigger's title.
    * A run a person stops says so in its journal
      (`MishkaAutomation.Resources.Changes.JournalCancelled`); the engine writes every other line
      (`MishkaAutomation.Engine.Lines`).
    * A run that fails, or the first run made `held` while none of its workflow's runs waits,
      tells its workflow's owner, in the bell and by email when the workflow says so (`MishkaAutomation.Resources.Notifiers.TellOwner`); its start and its end
      are entries of the core's activity log (`MishkaAutomation.Activity`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [GuardedStruct.AshResource, AshOban],
    notifiers: [Ash.Notifier.PubSub, MishkaAutomation.Resources.Notifiers.TellOwner],
    fragments: [
      MishkaAutomation.Resources.Fragments.RunAdmin,
      MishkaAutomation.Resources.Fragments.RunNumber,
      MishkaAutomation.Resources.Fragments.RunSpend,
      MishkaAutomation.Resources.Fragments.RunsAdmin,
      MishkaAutomation.Resources.Fragments.RunPage,
      MishkaAutomation.Resources.Fragments.RunWake,
      MishkaAutomation.Resources.Fragments.RunNeeds,
      MishkaAutomation.Resources.Fragments.RunGuard
    ]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Limits
  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.{InRun, Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @run_areas ["admin:dashboard:automation:run", "admin:api:automation:run"]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @doc "Whether a change of the run is told on its site's topics: never for a trial of an eval suite."
  @spec listed?(Ash.Notifier.Notification.t()) :: boolean()
  def listed?(%{data: %{trial_of_id: nil}}), do: true
  def listed?(_trial), do: false

  postgres do
    table "mishka_automation_runs"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    # No default in the database: it would say of every run made before the column that it began
    # as the column was added.
    migration_defaults started_at: "nil"

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :version, on_delete: :nilify
      reference :started_by, on_delete: :nilify
      reference :stopped_by, on_delete: :nilify
      reference :restarted_from, on_delete: :nilify
      reference :parent_run, on_delete: :nilify
    end

    custom_indexes do
      index [:restarted_from_id], where: "restarted_from_id IS NOT NULL", all_tenants?: true
      index [:started_by_id], where: "started_by_id IS NOT NULL", all_tenants?: true
      index [:stopped_by_id], where: "stopped_by_id IS NOT NULL", all_tenants?: true
      index [:version_id], where: "version_id IS NOT NULL", all_tenants?: true
      index [:site_id, :state]
      index [:started_by_id, :inserted_at]

      # the runs a run's "Run another workflow" steps started, read on its page
      index [:parent_run_id], where: "parent_run_id IS NOT NULL", all_tenants?: true

      # the runs of a range (the tiles' counts, `MishkaAutomation.Run.List.run_counts/3`), and
      # those that started or ended in the Control room's last two minutes
      index [:inserted_at]
      index [:finished_at]

      # a workflow's newest run (`latest_run_state`) is one backward step of this index, with no
      # site before the workflow: the aggregate's subquery names only the workflow
      index [:workflow_id, :inserted_at], all_tenants?: true

      # the runs of a workflow that wait their turn, oldest first, and those it started in the last
      # minute (`MishkaAutomation.Triggers.Waiting`)
      index [:workflow_id, :id],
        name: "mishka_automation_runs_held_index",
        where: "state = 'held'",
        all_tenants?: true

      index [:workflow_id, :started_at], all_tenants?: true

      index [:id],
        name: "mishka_automation_runs_live_id_index",
        where: "state IN ('queued', 'running')",
        all_tenants?: true

      # the runs that go on, of every site: the tiles of now and the ones left waiting
      index [:state, :id],
        name: "mishka_automation_runs_going_index",
        where: "state IN ('held', 'queued', 'running', 'waiting')",
        all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true

    dynamic_field :input, doc: "The run's input, checked by the workflow's input shape."

    field :reason, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=120])"
  end

  oban do
    triggers do
      trigger :advance do
        action :advance
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state in [:queued, :running])
        queue(:automation_runs)
        scheduler_queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(5)
        backoff(:exponential)
        timeout &Limits.job_timeout/1
        on_error :fail
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_opts(unique: MishkaAutomation.Resources.Changes.EnqueueAdvance.one_job())
        worker_module_name(MishkaAutomation.Engine.Workers.Advance)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.Advance)
      end

      # a wait's end wakes its run in one transaction; this ends the runs something else left behind
      trigger :left_waiting do
        action :left_waiting
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(left_waiting)
        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        timeout &Limits.job_timeout/1
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_opts(unique: MishkaAutomation.Resources.Changes.EnqueueAdvance.one_job())
        worker_module_name(MishkaAutomation.Engine.Workers.LeftWaiting)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.LeftWaiting)
      end

      trigger :forget_pieces do
        action :forget_pieces
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state in [:succeeded, :failed, :cancelled] and is_nil(pieces_forgotten_at))
        queue(:automation)
        worker_priority(3)
        scheduler_cron("*/10 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        timeout &Limits.job_timeout/1
        worker_module_name(MishkaAutomation.Engine.Workers.ForgetPieces)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.ForgetPieces)
      end

      # Queued with the run's end (`MishkaAutomation.Resources.Changes.Advance`) and apart from the engine's work, as
      # it asks a model. Asked once: a lesson is worth no second question.
      trigger :teach do
        action :teach
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state in [:succeeded, :failed] and not sandbox and is_nil(trial_of_id) and
                  mode == :durable
              )

        queue(:knowledge_eval)
        scheduler_queue(:automation)
        scheduler_cron(false)
        worker_priority(5)
        lock_for_update?(false)
        max_attempts(1)
        timeout &Limits.job_timeout/1
        worker_module_name(MishkaAutomation.Engine.Workers.Teach)
      end
    end

    scheduled_actions do
      schedule :release_all_held, "*/5 * * * *" do
        action :release_all_held
        queue(:automation)
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.Engine.Workers.ReleaseHeld)
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The `:advance` trigger's read: every site's runs in one query when no tenant is given (its scheduler), one site's when it is (its worker)."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :read_any do
      description "Reads runs of any site: the runs of the workflows a list shows, for a master on All sites."
      multitenancy :bypass
    end

    create :start do
      description "Starts a run of a workflow of the person's own site by hand, with its input, optionally in the sandbox."
      primary? true
      accept [:workflow_id, :input, :sandbox, :reason, :stand_ins]

      argument :draft, :boolean do
        default false

        description "Runs the workflow's draft, not its live version: the builder's Preview. Sandbox only."
      end

      argument :start_key, :string do
        constraints max_length: 40

        description "The key of the start it begins at (`MishkaAutomation.Workflow.Trigger`); the main one when empty."
      end

      argument :file_id, :uuid do
        description "A file of the site's media library, picked on the form, for a workflow whose input takes one (a field of the format `file`)."
      end

      argument :ask_people, :boolean do
        default false

        description "A sandbox run asks the person who started it on a card only they see, for each step that asks a person and has no answer of its own, and waits for it; otherwise the sandbox answers such a step itself."
      end

      validate {TenantContext, require_master: false}

      validate {TenantIsolation,
                field: :workflow_id,
                resource: MishkaAutomation.Workflow,
                message: dgettext_noop("errors", "Workflow not found or not of your site.")}

      change set_attribute(:started_by_kind, :person)
      change relate_actor(:started_by, allow_nil?: true)
      change Changes.HubStart
      change Changes.StartRun
      change Changes.EnqueueAdvance
    end

    create :keep_memory do
      description "The engine keeps one memory run as a row, already ended (`MishkaAutomation.Memory`): one in `sample_every`, and the first failures of a minute."

      accept [
        :workflow_id,
        :version_id,
        :input,
        :data,
        :state,
        :start_key,
        :started_by_kind,
        :error,
        :steps_done,
        :finished_at,
        :level_at_start
      ]

      change set_attribute(:mode, :memory)
    end

    create :try_example do
      description "Runs an example of an eval suite as a safe trial of the workflow it tests: the suite's run's own (`MishkaAutomation.Evals.Trial`)."
      accept [:workflow_id, :input, :stand_ins, :trial_of_id]

      argument :start_key, :string do
        constraints max_length: 40

        description "The key of the start it begins at; the main one when empty."
      end

      argument :seconds, :integer do
        allow_nil? false
        constraints min: 1

        description "How long it may take, whatever its workflow's own limit."
      end

      validate present(:trial_of_id)
      validate {TenantContext, require_master: false}
      change set_attribute(:sandbox, true)
      change set_attribute(:started_by_kind, :person)
      change relate_actor(:started_by, allow_nil?: true)
      change Changes.StartRun
      change Changes.TrialRun
      change Changes.EnqueueAdvance
    end

    create :master_start do
      description "Starts a run of a workflow of the site `site_id` (the workflow's) by hand: a master."
      accept [:workflow_id, :input, :sandbox, :reason, :stand_ins, :site_id]

      argument :draft, :boolean do
        default false

        description "Runs the workflow's draft, not its live version: the builder's Preview. Sandbox only."
      end

      argument :start_key, :string do
        constraints max_length: 40

        description "The key of the start it begins at (`MishkaAutomation.Workflow.Trigger`); the main one when empty."
      end

      argument :file_id, :uuid do
        description "A file of the site's media library, picked on the form, for a workflow whose input takes one (a field of the format `file`)."
      end

      argument :ask_people, :boolean do
        default false

        description "A sandbox run asks the person who started it on a card only they see, for each step that asks a person and has no answer of its own, and waits for it; otherwise the sandbox answers such a step itself."
      end

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite

      validate {TenantIsolation,
                field: :workflow_id,
                resource: MishkaAutomation.Workflow,
                message: dgettext_noop("errors", "Workflow not found or not of your site.")}

      change set_attribute(:started_by_kind, :person)
      change relate_actor(:started_by, allow_nil?: true)
      change Changes.HubStart
      change Changes.StartRun
      change Changes.EnqueueAdvance
    end

    update :advance do
      description "The engine's job: runs the run as far as it goes (MishkaAutomation.Engine.Advance). A run that ended meanwhile stays as it ended."
      require_atomic? false
      change filter(expr(state in [:queued, :running]))
      change set_attribute(:state, :running)
      emit MishkaAutomation.Engine.Signals, :run_ended, dynamic?: true
      change Changes.Advance
    end

    update :release do
      description "A slot of its workflow and of its site is free: the held run is queued, with its time limit from now and its workflow's level of now."
      require_atomic? false
      accept [:deadline_at, :level_at_start]
      change filter(expr(state == :held))
      change set_attribute(:state, :queued)
      change set_attribute(:held_for, nil)
      change set_attribute(:needs, [])
      change set_attribute(:started_at, &DateTime.utc_now/0)
      change Changes.EnqueueAdvance
    end

    update :too_old do
      description "A trigger's start waited as long as it may and never began: it is cancelled, and can be run again by hand from its page."
      argument :reason, :string, allow_nil?: false, constraints: [max_length: 500]
      change filter(expr(state == :held))
      change set_attribute(:state, :cancelled)
      change set_attribute(:error, arg(:reason))
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      change set_attribute(:pieces_forgotten_at, &DateTime.utc_now/0)
    end

    action :release_held do
      description "A run ended (`:run_ended`): the oldest held runs of its site start while their workflow and the site have free slots."
      argument :signal, MishkaAutomation.Engine.Signals.RunEnded, allow_nil?: false
      run MishkaAutomation.Resources.Actions.ReleaseHeld
    end

    action :stop_children do
      description "A run ended (`:run_ended`): the runs its \"Run another workflow\" steps started that still go are stopped (`MishkaAutomation.Resources.Actions.StopChildren`)."
      argument :signal, MishkaAutomation.Engine.Signals.RunEnded, allow_nil?: false
      run MishkaAutomation.Resources.Actions.StopChildren
    end

    action :end_work do
      description "A run was stopped (`:run_cancelled`): the jobs that still run its steps are ended, and what its model calls held of the budgets is given back (`MishkaAutomation.Resources.Actions.EndWork`)."
      argument :signal, MishkaAutomation.Engine.Signals.RunCancelled, allow_nil?: false
      run MishkaAutomation.Resources.Actions.EndWork
    end

    action :release_all_held do
      description "The safety net, every five minutes: the oldest held runs of the site start while their workflow and the site have free slots."
      run MishkaAutomation.Resources.Actions.ReleaseHeld
    end

    update :progress do
      description "The engine's progress after each step, while the run goes."
      require_atomic? false
      change filter(expr(state in [:queued, :running, :waiting]))
      accept [:data, :current_step_id, :steps_done]
    end

    update :ask do
      description "A step inside one of its branches asks a person: the run shows it waits for one."
      change set_attribute(:asked, true)
    end

    update :wake do
      description "A wait ended (`:wait_ended`): the run goes on, with the answer for its step."
      require_atomic? false
      argument :step_id, :string, allow_nil?: false
      argument :visit, :integer, allow_nil?: false
      argument :payload, :map
      validate attribute_equals(:state, :waiting)
      change filter(expr(state == :waiting))
      change set_attribute(:state, :running)
      change Changes.PutResume
      change {Changes.EnqueueAdvance, successor: true}
    end

    update :spare_waiting do
      description "A person's card of this run ended and waiting does not count: its limit moves by the time it waited."
      require_atomic? false
      argument :seconds, :integer, allow_nil?: false, constraints: [min: 0]
      change Changes.SpareWaiting
    end

    update :spare_held do
      description "A budget wait of this run ended: its time limit is again as far away as when the wait began."
      accept [:deadline_at]
    end

    update :forget_pieces do
      description "Its Jido.Durable records are deleted once it has ended (`MishkaAutomation.Engine.DurableCleanup`)."
      require_atomic? false
      transaction? false
      change Changes.ForgetPieces
    end

    update :teach do
      description "Has the lesson writer read what the checks of an ended run had repaired (`MishkaAutomation.Learning.RunRepairs`): the engine's own."
      require_atomic? false
      accept []

      change after_transaction(fn _changeset, result, _context ->
               with {:ok, run} <- result, do: MishkaAutomation.Learning.RunRepairs.teach(run)
               result
             end)
    end

    destroy :drop_with_workflow do
      description "Deletes it with its workflow, so open pages hear it go: only the workflow's delete calls it (`MishkaAutomation.Resources.Changes.DropRuns`)."
    end

    update :forget_again do
      description "A piece of this ended run finished after its Durable records were deleted: they are deleted once more."
      require_atomic? false
      change set_attribute(:pieces_forgotten_at, nil)
      change Changes.ForgetAgain
    end

    update :fail do
      description "The job failed for good: the run fails with its error, and its journal says so. A run that ended meanwhile stays as it ended."
      require_atomic? false
      change filter(expr(state in [:queued, :running, :waiting]))
      argument :error, :term
      change set_attribute(:state, :failed)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      change Changes.PutError

      emit MishkaAutomation.Engine.Signals, :run_ended,
        fields: [run_id: :id, workflow_id: :workflow_id]

      change after_action(fn _changeset, run, _context ->
               :ok = MishkaAutomation.Engine.Lines.run_ended(run, run.error)
               {:ok, run}
             end)
    end

    update :left_waiting do
      description "It waits and nothing it could wait for is open (`left_waiting`): the run fails and says so."
      require_atomic? false
      change filter(expr(left_waiting))
      change set_attribute(:state, :failed)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      change Changes.LeftWaiting

      emit MishkaAutomation.Engine.Signals, :run_ended,
        fields: [run_id: :id, workflow_id: :workflow_id]

      change after_action(fn _changeset, run, _context ->
               :ok = MishkaAutomation.Engine.Lines.run_ended(run, run.error)
               {:ok, run}
             end)
    end

    update :cancel do
      description "Stops a run that has not finished; its open waits close."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :reason, :string, constraints: [max_length: 500]
      change Changes.StopOnce
      change set_attribute(:state, :cancelled)
      change set_attribute(:error, arg(:reason))
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      emit MishkaAutomation.Engine.Signals, :run_cancelled, fields: [run_id: :id]

      emit MishkaAutomation.Engine.Signals, :run_ended,
        fields: [run_id: :id, workflow_id: :workflow_id]
    end

    update :master_cancel do
      description "Stops a run that has not finished; its open waits close, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :reason, :string, constraints: [max_length: 500]
      change Changes.StopOnce
      change set_attribute(:state, :cancelled)
      change set_attribute(:error, arg(:reason))
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      emit MishkaAutomation.Engine.Signals, :run_cancelled, fields: [run_id: :id]

      emit MishkaAutomation.Engine.Signals, :run_ended,
        fields: [run_id: :id, workflow_id: :workflow_id]
    end
  end

  policies do
    bypass [action_type(:read), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    bypass [action_type(:read), signal_in(MishkaAutomation.Engine.Signals, :wait_ended)] do
      authorize_if always()
    end

    bypass [action(:wake), signal_in(MishkaAutomation.Engine.Signals, :wait_ended)] do
      authorize_if always()
    end

    bypass [
      action([
        :advance,
        :progress,
        :ask,
        :forget_pieces,
        :forget_again,
        :teach,
        :fail,
        :left_waiting,
        :release_all_held,
        :keep_memory
      ]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    bypass [
      action([:release_held, :stop_children]),
      signal_in(MishkaAutomation.Engine.Signals, :run_ended)
    ] do
      authorize_if always()
    end

    bypass [action(:end_work), signal_in(MishkaAutomation.Engine.Signals, :run_cancelled)] do
      authorize_if always()
    end

    policy action([:engine_read, :try_example]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if expr(is_nil(trial_of_id))
    end

    policy action([
             :advance,
             :progress,
             :ask,
             :spare_waiting,
             :spare_held,
             :forget_pieces,
             :forget_again,
             :teach,
             :drop_with_workflow,
             :wake,
             :fail,
             :left_waiting,
             :release,
             :too_old,
             :needs_missing,
             :needs_met,
             :guard_over,
             :release_held,
             :stop_children,
             :end_work,
             :release_all_held,
             :keep_memory
           ]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @areas ++ @run_areas}
    end

    policy action_type([:create, :update, :destroy, :action]) do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action([:start_from, :master_start_from]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end

    policy action([:start, :master_start, :start_from, :master_start_from]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :runner, through: [:workflow]}
    end

    policy action([:let_begin, :master_let_begin]) do
      forbid_if InRun
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :runner, through: [:workflow]}
    end

    policy action([:cancel, :master_cancel]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if expr(workflow.owner_id == ^actor(:id))
      authorize_if {ProjectRole, role: :publisher, through: [:workflow]}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:run"

    publish_all :create, [[nil, :site_id], "created"], filter: &__MODULE__.listed?/1
    publish_all :update, [[nil, :site_id], "updated"], filter: &__MODULE__.listed?/1
    publish_all :destroy, [[nil, :site_id], "destroyed"], filter: &__MODULE__.listed?/1
    publish_all :update, [:id]
  end

  changes do
    change MishkaAutomation.Resources.Changes.PutTriggerStart, on: [:create]

    change MishkaAutomation.Resources.Changes.JournalCancelled,
      on: [:update],
      where: [action_is([:cancel, :master_cancel])]
  end

  validations do
    validate MishkaAutomation.Resources.Validations.SiteOn, on: [:create]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :queued

      constraints one_of: [
                    :held,
                    :queued,
                    :running,
                    :waiting,
                    :succeeded,
                    :failed,
                    :cancelled,
                    :skipped
                  ]

      description "Where it stands; `skipped` is a trigger's start kept while its workflow skips its runs because a connection is refused (ADR 0020)."
    end

    attribute :sandbox, :boolean, allow_nil?: false, default: false, public?: true

    attribute :trial_of_id, :uuid do
      description "The workflow whose eval suite tries an example with this run (`MishkaAutomation.Evals.Trial`); nil for every other run. A trial is read by nobody and is on no list."
    end

    attribute :mode, :atom do
      allow_nil? false
      public? true
      default :durable
      constraints one_of: [:durable, :memory]

      description "How it ran: `:durable`, a run of rows and jobs, or `:memory`, a memory run kept as a sample after it ended (`MishkaAutomation.Memory`)."
    end

    attribute :started_by_kind, :atom do
      allow_nil? false
      public? true
      default :person

      constraints one_of: [
                    :person,
                    :bot,
                    :schedule,
                    :event,
                    :webhook,
                    :chat,
                    :signal,
                    :source,
                    :workflow
                  ]
    end

    attribute :reason, :string, public?: true, description: "Why, as the person wrote it."

    attribute :held_for, :atom do
      public? true
      constraints one_of: [:workflow, :site, :per_minute, :needs, :guard]

      description "What holds a held run: its workflow's runs at once, its site's, the starts a minute of its workflow's triggers, or something its steps need that is missing (`needs`), or a limit on words from outside (`guard`); nil once it starts."
    end

    attribute :started_at, :utc_datetime_usec do
      public? true
      default &DateTime.utc_now/0

      description "When it began: as it was made, or once its turn came; empty while it waits its turn."
    end

    attribute :input, :map, allow_nil?: false, default: %{}, public?: true

    attribute :signal_depth, :integer do
      allow_nil? false
      default 0
      public? true
      constraints min: 0

      description "The run's place in a chain of workflows that start each other: 0 when a person, a schedule or an outside call started it, one more than the run before it when a \"Send a signal\" step or a CMS event that run caused did (`MishkaAutomation.StepType.Signal`, `MishkaAutomation.Engine.Origin`)."
    end

    attribute :stand_ins, :map do
      allow_nil? false
      default %{}
      public? true

      description ~S|A sandbox run's stand-in answers: a step id to `%{"outcome" => ..., "output" => ...}`, or `%{"mode" => "ask"}` for a person's step its starter answers on a card ("Ask me"), answered in that step's place (`MishkaAutomation.Engine.Sandbox`).|
    end

    attribute :data, :map do
      allow_nil? false
      default %{}
      public? true
      description "What its steps answered so far: `steps.<id>.outcome` and `.output`."
    end

    attribute :definition, :map do
      public? true

      description "The draft a sandbox run of a never-published workflow ran; nil when pinned to a version."
    end

    attribute :level_at_start, :integer do
      allow_nil? false
      default 1
      public? true

      description "Its workflow's level when it began, for a held run when it was let go. A step goes by the workflow's level of now when that is lower."
    end

    attribute :steps_done, :integer, allow_nil?: false, default: 0, public?: true
    attribute :steps_total, :integer, allow_nil?: false, default: 0, public?: true
    attribute :piece, :integer, allow_nil?: false, default: 0, public?: true
    attribute :current_step_id, :string, public?: true

    attribute :start_key, :string do
      allow_nil? false
      public? true
      default "trigger"
      constraints max_length: 40

      description "The key of the start it began at: its trigger's (`trigger.start` to a step); it walks that start's line."
    end

    attribute :asked, :boolean, allow_nil?: false, default: false, public?: true

    attribute :warned, :boolean do
      allow_nil? false
      default false
      public? true

      description "Whether it ended well with a warning: its last step wrote one, or it or a branch of it ended on an outcome nothing follows. The engine writes it as the run ends."
    end

    attribute :error, :string, public?: true
    attribute :finished_at, :utc_datetime_usec, public?: true

    attribute :pieces_forgotten_at, :utc_datetime_usec,
      public?: true,
      description: "When its Jido.Durable records were deleted, after it ended."

    attribute :deadline_at, :utc_datetime_usec,
      public?: true,
      description:
        "When its time limit passes (`MishkaAutomation.Settings.Defaults.run_limit/2`); nil for no limit."

    attribute :waiting_counts, :boolean,
      allow_nil?: false,
      default: true,
      public?: true,
      description:
        "Whether time waiting for a person counts against its limit (`automation.runs.count_waiting`); when not, each answered or expired card moves `deadline_at` by the time it waited."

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

    belongs_to :version, MishkaAutomation.Version do
      public? true
      read_action :read_any
    end

    belongs_to :started_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    has_many :step_runs, MishkaAutomation.StepRun, public?: true
    has_many :waits, MishkaAutomation.Wait, public?: true

    has_many :hub_calls, MishkaAutomation.HubCall do
      description "The tool calls it made through the MCP hub's door: its agent steps', its scripts'."
    end

    has_many :branches, MishkaAutomation.Branch, public?: true
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :wait_ended, :wake, get_by: [id: :run_id], inputs: [:step_id, :visit, :payload]
      on :run_ended, :release_held, delivery: {AshOban.Signals, queue: :automation}
      on :run_ended, :stop_children, delivery: {AshOban.Signals, queue: :automation}
      on :run_cancelled, :end_work, delivery: {AshOban.Signals, queue: :automation}
    end
  end

  calculations do
    calculate :left_waiting,
              :boolean,
              expr(
                state == :waiting and
                  not exists(waits, state == :open and is_nil(branch_id)) and
                  not exists(
                    step_runs,
                    is_nil(branch_id) and not is_nil(join_step_id) and is_nil(closed_at)
                  )
              ) do
      public? false

      description "Whether it waits while nothing it could wait for is open: no wait and no group of its own."
    end

    calculate :held_by_check?,
              :boolean,
              expr(
                exists(
                  waits,
                  purpose == :review and fragment("?->>'review' = 'checks'", decision)
                )
              ) do
      public? false

      description "Whether a check of one of its steps held it for a person, whatever they answered."
    end

    calculate :current_step_name,
              :string,
              expr(
                fragment(
                  "(SELECT s ->> 'name' FROM jsonb_array_elements(COALESCE(?, ?) -> 'steps') AS s WHERE s ->> 'id' = ? LIMIT 1)",
                  definition,
                  version.definition,
                  current_step_id
                )
              ) do
      public? true
      description "The name of the step it is at, from the definition it runs."
    end
  end
end
