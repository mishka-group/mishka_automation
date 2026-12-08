# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LedgerExport do
  @moduledoc """
  A CSV file of the ledger of levels (#37, "Export" on Trust and budgets), made the way a runs
  export is (`MishkaAutomation.RunExport`): `:make` keeps what the ledger is kept to on the page
  (`kind`, the words `q`, `alone`, `since`) and makes the file at once, as the person who asks
  (`MishkaAutomation.Trust.LedgerFile`). The page downloads it, and the bell keeps its link
  ("The ledger is exported", `MishkaCmsCore.Notify`).

  The file holds what the person reads on the page: a site user's site, a master's picked site,
  or every site for a master on All sites (`site_id` nil), with a `site` column then. A site user
  asks only in their own site.

  A file is kept 7 days: every hour the `:sweep` trigger deletes the ones that are older. Only the
  person who asked reads it (the core's `MishkaCmsCoreWeb.DownloadController` serves it,
  `MishkaAutomation.Trust.LedgerFile.file/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_ledger_export, :made]` once a file is made, with the
      measurements `:entries` and `:bytes`, and the metadata `:site_id`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  postgres do
    table "mishka_automation_ledger_exports"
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
        scheduler_cron("23 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.SweepLedgerExport)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.SweepLedgerExport)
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
      description "Makes a CSV file of the ledger as the person reads it, kept as the page keeps it."
      primary? true
      accept [:kind, :q, :alone, :since]
      change relate_actor(:user)
      change set_attribute(:expires_at, &MishkaAutomation.Trust.LedgerFile.expires_at/0)
      change MishkaAutomation.Resources.Changes.MakeLedgerExport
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

    attribute :kind, :atom do
      public? true
      constraints one_of: [:raised, :dropped, :refused]
      description "The kind of entry the file keeps to; nil: every kind."
    end

    attribute :q, :string do
      public? true
      constraints max_length: 120
      description "The words the entries were found by."
    end

    attribute :alone, :boolean do
      public? true
      allow_nil? false
      default false
      description "Only the drops nobody made."
    end

    attribute :since, :utc_datetime_usec do
      public? true
      description "Only the entries since then; nil: since the site began."
    end

    attribute :count, :integer, public?: true, description: "How many entries the file holds."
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
