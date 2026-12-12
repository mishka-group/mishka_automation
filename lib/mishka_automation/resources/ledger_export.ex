# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LedgerExport do
  @moduledoc """
  A CSV file of the level history (#37, #168: "Export" on the Trust page's History), made the way
  a log export is (`MishkaAutomation.LogExport`): `:make` keeps what History is kept to on the
  page (the kind `kind`, the words `q`, one workflow `workflow_id`), counts the entries it will
  hold (one query) and is refused with "There is nothing to export." when there is none, so no row
  is kept. Then its `:build` job (AshOban, queue `automation`) writes the file as its maker (read
  again with their permissions, `MishkaAutomation.Engine.Actor`, a master as the admin of the
  export's site when it has one), 500 entries at a time (`MishkaAutomation.Trust.LedgerFile`),
  and tells them in the bell, "The level history is exported", with its link.

  The maker's page follows `MishkaAutomation.Topics.ledger_export/1`: `"progress"` after each 500
  entries, then `"build"` (`state` `:ready`, or `:failed` when no entry is left) or `"fail"` (the
  job failed for good). Neither carries the file.

  The file holds what the person reads on the page: a site user's site, a master's picked site,
  or every site for a master on All sites (`site_id` nil), with a `site` column then. A site user
  asks only in their own site.

  A file is kept 7 days: every hour the `:sweep` trigger deletes the ones that are older. Only the
  person who asked reads it (the core's `MishkaCmsCoreWeb.DownloadController` serves it,
  `MishkaAutomation.Trust.LedgerFile.file/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_ledger_export, :made]` once a file is written, with the
      measurements `:entries` and `:bytes`, and the metadata `:site_id`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [MishkaAutomation.Resources.Fragments.PersonalFile],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub]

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
      index [:site_id], where: "site_id IS NOT NULL", all_tenants?: true
      index [:user_id], all_tenants?: true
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
        worker_priority(2)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :fail
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_module_name(MishkaAutomation.Engine.Workers.BuildLedgerExport)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.BuildLedgerExport)
      end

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
      description "The triggers' read: every site's files when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :make do
      description "Asks for a CSV file of the level history as the person reads it; its `:build` job writes it."
      primary? true
      accept [:kind, :q, :workflow_id, :by_itself]
      change relate_actor(:user)
      change set_attribute(:expires_at, &MishkaAutomation.Trust.LedgerFile.expires_at/0)
      change MishkaAutomation.Resources.Changes.MakeLedgerExport
    end

    update :build do
      description "The background job writes the file as its maker and tells them."
      require_atomic? false
      transaction? false
      change MishkaAutomation.Resources.Changes.MakeLedgerExport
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
    policy action(:make) do
      authorize_if {AccessPermissions, permissions: @areas}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:ledger_export"

    publish :build, [:id], transform: &MishkaAutomation.LedgerExport.ended/1
    publish :fail, [:id], transform: &MishkaAutomation.LedgerExport.ended/1
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :kind, :string do
      public? true
      constraints max_length: 20
      description "The kind of entry the file keeps to (`raised`, `refused`…); nil: every kind."
    end

    attribute :q, :string do
      public? true
      constraints max_length: 120
      description "The words the entries were found by."
    end

    attribute :by_itself, :string do
      public? true
      constraints max_length: 20

      description "Only the drops nobody made since the start of this period (`today`, `this_month`); nil: every entry."
    end

    attribute :workflow_id, :uuid do
      public? true
      description "Only this workflow's entries; nil: every workflow."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :making
      constraints one_of: [:making, :ready, :failed]
    end

    attribute :count, :integer do
      public? true
      description "How many entries the file holds: counted when asked, written by its job."
    end

    attribute :body, :binary, description: "The file."
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  @doc "What the maker's page hears when the job ends: never the file."
  @spec ended(Ash.Notifier.Notification.t()) :: map()
  def ended(%{data: export}), do: %{id: export.id, state: export.state, count: export.count}
end
