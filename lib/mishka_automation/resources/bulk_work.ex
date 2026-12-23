# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BulkWork do
  @moduledoc """
  One bulk action over more workflows than a page changes at once (#143), done in the background:
  who asked for it, what it does (`kind`, `params`), how far it is (`total`, `done`, `left`) and
  whether it still works. Its workflows are rows of their own (`MishkaAutomation.BulkRow`), each
  `waiting`, `done`, `left` with the reason, or `not_reached` when it was stopped first.
  `MishkaAutomation.Bulk` is the way in.

  ## How it goes on

  `:begin` keeps the work and its rows and queues its `:go` job. The job claims the work (`beat_at`)
  and does one row after the other (`MishkaAutomation.Bulk.Walk`): each row is one transaction that
  holds the work's own count, so a row is done and counted or neither, and nothing is lost or done
  twice when the server stops in the middle. A work nobody holds (`beat_at` nil, or older than two
  minutes: its server is gone) is taken up by the trigger, each minute.

  ## Stop, Go on and Undo

  `:stop` ends it after the row it is at: the rows it had not reached are `not_reached`, counted in
  `left`. `:go_on` puts exactly those back in their places and works on, for an undo that was stopped
  as for any other work, until its person closes it or takes it back. `:undo` is a new
  work over the rows this one did, and only those, with the action that takes `kind` back; a work
  is undone once (`undo_of_id` is unique). The Undo of an archive puts each workflow back in the
  state it had, live again too (`MishkaAutomation.Workflow.PutBack`): `live_again` counts those, and
  `stays_paused` the ones that could not go live, each with its reason.

  ## Who

  Only the person who asked reads, stops, closes or undoes it. Each row is written as that person,
  read again with the permissions they hold at that moment, under the workflow's own policies.

  A work is kept 7 days, then `:sweep` deletes it with its rows.

  ## Telemetry

    * `[:mishka_cms, :automation_bulk, :row]` after each row, with the measurement `:count` (`1`)
      and the metadata `:work_id`, `:workflow_id`, `:kind` and `:outcome` (`:done` or `:left`).
    * `[:mishka_cms, :automation_bulk, :finished]` once a work ends, with the measurements `:total`,
      `:done` and `:left` and the metadata `:work_id`, `:kind`, `:state`, `:site_id` and `:user_id`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias AshOban.Checks.AshObanInteraction
  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.OwnRow
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  postgres do
    table "mishka_automation_bulk_works"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
      reference :undo_of, on_delete: :delete
    end

    custom_indexes do
      index [:site_id], where: "site_id IS NOT NULL", all_tenants?: true
      index [:user_id, :inserted_at], all_tenants?: true
      index [:state], where: "state = 'working'", all_tenants?: true
      index [:inserted_at], all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :go do
        action :go
        read_action :engine_read
        where expr(state == :working and (is_nil(beat_at) or beat_at < ago(2, :minute)))
        queue(:automation)
        worker_priority(2)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(1)
        timeout &MishkaAutomation.Engine.Limits.job_timeout/1
        worker_opts(unique: MishkaAutomation.Bulk.one_job())
        worker_module_name(MishkaAutomation.Engine.Workers.GoBulk)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.GoBulk)
      end

      trigger :sweep do
        action :sweep
        read_action :engine_read
        where expr(inserted_at < ago(7, :day))
        queue(:automation)
        worker_priority(3)
        scheduler_cron("37 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.SweepBulk)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.SweepBulk)
      end
    end
  end

  actions do
    defaults [:read]

    read :open do
      description "The person's own bulk works they have not closed, of every site: the ones that work, then the newest."
      multitenancy :bypass
      filter expr(is_nil(closed_at))
      # As text: working, stopped, done.
      prepare build(sort: [state: :desc, inserted_at: :desc, id: :desc], limit: 3)
      prepare build(load: [:not_reached, :live_again, :stays_paused])
    end

    read :engine_read do
      description "The triggers' read: every site's works when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :begin do
      description "Does one action to many workflows in the background, as the person who asks."
      primary? true
      accept [:kind, :params]

      argument :workflow_ids, {:array, :uuid} do
        allow_nil? false
        constraints min_length: 1

        description "The workflows, in the order they are done. One the person may not read is not taken."
      end

      change relate_actor(:user)
      change Changes.BulkBegin
    end

    create :undo do
      description "Takes a finished bulk work back: only the workflows it changed."
      accept [:undo_of_id]
      change relate_actor(:user)
      change Changes.BulkBegin
    end

    update :stop do
      description "Ends it after the row it is at; the rows it had not reached are left as they were."
      require_atomic? false
      accept []
      change filter(expr(state == :working))
      change set_attribute(:state, :stopped)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      change atomic_update(:left, expr(total - done))
      change Changes.BulkStopped
    end

    update :go_on do
      description "Works on after a stop: the rows it had not reached wait for their turn again."
      require_atomic? false
      accept []
      change filter(expr(state == :stopped and is_nil(closed_at)))
      change set_attribute(:state, :working)
      change set_attribute(:finished_at, nil)
      change set_attribute(:beat_at, nil)
      change set_attribute(:tries, 0)
      change Changes.BulkGoOn
    end

    update :close do
      description "Takes a finished work off its person's page."
      accept []
      change filter(expr(state != :working))
      change set_attribute(:closed_at, &DateTime.utc_now/0)
    end

    update :go do
      description "The background job claims the work and does its rows until none waits."
      require_atomic? false
      transaction? false
      accept []

      change filter(expr(state == :working and (is_nil(beat_at) or beat_at < ago(2, :minute))))

      change set_attribute(:beat_at, &DateTime.utc_now/0)
      change atomic_update(:tries, expr(tries + 1))
      change Changes.BulkGo
    end

    update :rest do
      description "The job hands the work on to its next one."
      accept []
      change set_attribute(:beat_at, nil)
    end

    update :row_done do
      description "The job counts one workflow changed; nothing of it is written once the work is stopped."
      accept []
      change filter(expr(state == :working))
      change atomic_update(:done, expr(done + 1))
      change set_attribute(:tries, 0)
      change set_attribute(:beat_at, &DateTime.utc_now/0)
    end

    update :row_left do
      description "The job counts one workflow left as it was."
      accept []
      change filter(expr(state == :working))
      change atomic_update(:left, expr(left + 1))
      change set_attribute(:tries, 0)
      change set_attribute(:beat_at, &DateTime.utc_now/0)
    end

    update :finish do
      description "The job has done every row."
      accept []
      change filter(expr(state == :working))
      change set_attribute(:state, :done)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    destroy :sweep do
      description "A work older than 7 days is deleted with its rows."
      require_atomic? false
    end
  end

  policies do
    bypass [
      action([:engine_read, :go, :rest, :row_done, :row_left, :finish, :sweep]),
      AshObanInteraction
    ] do
      authorize_if always()
    end

    policy action([:engine_read, :go, :rest, :row_done, :row_left, :finish, :sweep]) do
      forbid_if always()
    end

    policy action([:read, :open, :stop, :go_on, :close]) do
      authorize_if {OwnRow, by: [:user_id]}
    end

    policy action([:begin, :undo]) do
      authorize_if {AccessPermissions, permissions: @areas}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :kind, :atom do
      allow_nil? false
      public? true

      constraints one_of: [
                    :run_now,
                    :pause,
                    :resume,
                    :archive,
                    :unarchive,
                    :lower_level,
                    :move
                  ]

      description "What it does to each workflow."
    end

    attribute :params, :map do
      allow_nil? false
      public? true
      default %{}

      description "What the action takes, as the person answered it: a reason, a level, a project."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :working
      constraints one_of: [:working, :stopped, :done]
    end

    attribute :total, :integer, allow_nil?: false, public?: true, default: 0
    attribute :done, :integer, allow_nil?: false, public?: true, default: 0
    attribute :left, :integer, allow_nil?: false, public?: true, default: 0

    attribute :tries, :integer do
      allow_nil? false
      default 0

      description "How often a job took it up since its last row, so a row that breaks the job is left out."
    end

    attribute :beat_at, :utc_datetime_usec,
      description: "When a job last did a row of it; nil while none holds it."

    attribute :finished_at, :utc_datetime_usec, public?: true
    attribute :closed_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      public? true
    end

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
    end

    belongs_to :undo_of, __MODULE__, public?: true
    has_many :rows, MishkaAutomation.BulkRow, destination_attribute: :work_id
  end

  aggregates do
    count :not_reached, :rows do
      public? true
      filter expr(state == :not_reached)
      multitenancy :bypass
      authorize? false
      description "The workflows a stop came before."
    end

    count :live_again, :rows do
      public? true
      filter expr(live_again)
      multitenancy :bypass
      authorize? false
      description "The workflows the Undo of an archive brought back live, as they were."
    end

    count :stays_paused, :rows do
      public? true
      filter expr(state == :done and not is_nil(why))
      multitenancy :bypass
      authorize? false

      description "The workflows the Undo of an archive brought back that could not go live again."
    end
  end

  identities do
    identity :one_undo, [:undo_of_id], all_tenants?: true
  end
end
