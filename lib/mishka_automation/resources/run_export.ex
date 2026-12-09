# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunExport do
  @moduledoc """
  A file of runs a person asked for on the Runs page (#29): one line for each run of a time range,
  as CSV or JSON lines, with the column groups they chose (`MishkaAutomation.Run.Export`).

  Today is made at once, in `:make`: the browser downloads the file and the bell keeps its link.
  The last 7 and 30 days, tens of thousands of runs on a busy site, are made in the background:
  `:make` keeps the request (`making`) and queues the `:build` job (AshOban trigger, queue
  `automation`), which makes the file as the person who asked and tells them in the bell, "Your
  export is ready", with the link (`MishkaCmsCore.Notify`). With no run in those days it keeps no
  file (`failed`, a count of 0) and the bell says so.

  A file is kept 7 days: every hour the `:sweep` trigger deletes the ones that are older. Only the
  person who asked reads it (the core's `MishkaCmsCoreWeb.DownloadController` serves it, `MishkaAutomation.Run.Export.file/1`), with the runs
  they could read when it was made: one site's, or every site's for a master on All sites
  (`site_id` nil).

  ## Telemetry

    * `[:mishka_cms, :automation_export, :made]` once a file is made, with the measurements `:runs`
      and `:bytes`, and the metadata `:range`, `:format` and `:site_id`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas [
    "admin:dashboard:automation:run",
    "admin:api:automation:run",
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow"
  ]

  postgres do
    table "mishka_automation_run_exports"
    repo Application.compile_env!(:mishka_cms_core, :repo)
    migration_defaults columns: ~S|["steps"]|

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
    end

    custom_indexes do
      index [:expires_at], all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :build do
        action :build
        read_action :engine_read
        where expr(state == :making)
        queue(:automation)
        worker_priority(3)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :fail
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_module_name(MishkaAutomation.Engine.Workers.BuildExport)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.BuildExport)
      end

      trigger :sweep do
        action :sweep
        read_action :engine_read
        where expr(expires_at < now())
        queue(:automation)
        worker_priority(3)
        scheduler_cron("17 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.SweepExport)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.SweepExport)
      end
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :export_runs
      end

      source do
        actions do
          create :make
          update :build
          read :read
        end
      end

      layout do
        notice :later do
          position {:after_group, :file}
          type :warning

          content fn ->
            dgettext(
              "mishka_gervaz",
              "The file is made in the background and a link is sent to you when it is ready."
            )
          end

          show_when fn state ->
            MishkaAutomationWeb.FormState.value(state, :range, "today") in ["week", "month"]
          end
        end
      end

      groups do
        group :file do
          fields [:range, :format, :columns]
        end
      end

      fields do
        field :range, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Today"), "today"},
              {dgettext("mishka_gervaz", "The last 7 days"), "week"},
              {dgettext("mishka_gervaz", "The last 30 days"), "month"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Which runs") end
          end
        end

        field :format, :segmented do
          options fn ->
            [
              {dgettext("mishka_gervaz", "CSV"), "csv"},
              {dgettext("mishka_gervaz", "JSON lines"), "jsonl"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Format") end
          end
        end

        field :columns, :multi_select do
          options &MishkaAutomation.Run.Export.options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "With") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Make the file") end
          loading_label fn -> dgettext("mishka_gervaz", "Making it…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The triggers' read: every site's exports when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :make do
      description "Asks for a file of runs: made at once for today, in the background for 7 and 30 days."
      primary? true
      accept [:range, :format, :columns]
      change relate_actor(:user)
      change set_attribute(:expires_at, &MishkaAutomation.Run.Export.expires_at/0)
      change Changes.MakeExport
    end

    update :build do
      description "The background job makes the file of a 7- or 30-day export and tells its maker."
      require_atomic? false
      transaction? false
      change Changes.MakeExport
    end

    update :fail do
      description "The background job failed for good."
      require_atomic? false
      change set_attribute(:state, :failed)
    end

    destroy :sweep do
      description "A file older than 7 days is deleted."
      require_atomic? false
    end
  end

  policies do
    bypass [action([:engine_read, :build, :fail, :sweep]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:engine_read, :build, :fail, :sweep]) do
      forbid_if always()
    end

    policy action(:make) do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action(:read) do
      authorize_if expr(user_id == ^actor(:id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :range, :atom do
      allow_nil? false
      public? true
      default :today
      constraints one_of: [:today, :week, :month]
    end

    attribute :format, :atom do
      allow_nil? false
      public? true
      default :csv
      constraints one_of: [:csv, :jsonl]
    end

    attribute :columns, {:array, :string} do
      allow_nil? false
      public? true
      default ["steps"]

      description "The column groups the file holds beside a run's own (`MishkaAutomation.Run.Export.groups/0`)."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :making
      constraints one_of: [:making, :ready, :failed]
    end

    attribute :count, :integer, public?: true, description: "How many runs the file holds."
    attribute :body, :binary, description: "The file."
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false, public?: true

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
  end
end
