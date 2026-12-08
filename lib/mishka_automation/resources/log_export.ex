# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LogExport do
  @moduledoc """
  A CSV file of the Control room's log (#27, "Export the log"), made the way a ledger export is
  (`MishkaAutomation.LedgerExport`): `:make` keeps what the log is kept to on the page (the
  window's start `since`, `level`, `source`, the words `q`, `by`, one site of All sites
  `event_site_id`, and the box or run whose lines it shows: `run_id`, `workflow_id`,
  `project_id`, `started_by`) and makes the file at once, as the person who asks
  (`MishkaAutomation.Run.LogFile`). The page downloads it, and the bell keeps its link ("The log
  is exported", `MishkaCmsCore.Notify`).

  The file holds what the person reads in the log: a site user's site, a master's picked site, or
  every site for a master on All sites (`site_id` nil), with a `site` column then. A site user
  asks only in their own site.

  A file is kept 7 days: every hour the `:sweep` trigger deletes the ones that are older. Only the
  person who asked reads it (the core's `MishkaCmsCoreWeb.DownloadController` serves it,
  `MishkaAutomation.Run.LogFile.file/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_log_export, :made]` once a file is made, with the measurements
      `:lines` and `:bytes`, and the metadata `:site_id`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas [
    "admin:dashboard:automation:run",
    "admin:api:automation:run",
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow"
  ]

  postgres do
    table "mishka_automation_log_exports"
    repo Application.compile_env!(:mishka_cms_core, :repo)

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
      trigger :sweep do
        action :sweep
        read_action :engine_read
        where expr(expires_at < now())
        queue(:automation)
        worker_priority(3)
        scheduler_cron("29 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.SweepLogExport)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.SweepLogExport)
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The sweep's read: every site's files when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :make do
      description "Makes a CSV file of the log as the person reads it, kept as the page keeps it."
      primary? true

      accept [
        :since,
        :level,
        :source,
        :q,
        :by,
        :event_site_id,
        :run_id,
        :workflow_id,
        :project_id,
        :started_by
      ]

      change relate_actor(:user)
      change set_attribute(:expires_at, &MishkaAutomation.Run.LogFile.expires_at/0)
      change MishkaAutomation.Resources.Changes.MakeLogExport
    end

    destroy :sweep do
      description "A file older than 7 days is deleted."
      require_atomic? false
    end
  end

  policies do
    bypass [action([:engine_read, :sweep]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:engine_read, :sweep]) do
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

    attribute :since, :utc_datetime_usec do
      public? true
      description "The start of the log's window: only the lines since then."
    end

    attribute :level, :string do
      public? true
      constraints max_length: 10
      description "The lowest level the file keeps; nil: every level."
    end

    attribute :source, :string do
      public? true
      constraints max_length: 120
      description "The sources the file keeps, their words joined by commas; nil: every source."
    end

    attribute :q, :string do
      public? true
      constraints max_length: 120
      description "The words the lines were found by."
    end

    attribute :by, :string do
      public? true
      constraints max_length: 10
      description "`engine` or `person`: who did it; nil: anyone."
    end

    attribute :event_site_id, :uuid do
      public? true
      description "One site of a master's All sites; nil: every site the reader reads."
    end

    attribute :run_id, :uuid, public?: true, description: "Only this run's lines."
    attribute :workflow_id, :uuid, public?: true, description: "Only this workflow's lines."
    attribute :project_id, :uuid, public?: true, description: "Only this project's lines."

    attribute :started_by, :string do
      public? true
      constraints max_length: 20
      description "Only the lines of runs started this way (a run's `started_by_kind`)."
    end

    attribute :count, :integer, public?: true, description: "How many lines the file holds."
    attribute :body, :binary, description: "The file."
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false, public?: true

    create_timestamp :inserted_at, public?: true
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
