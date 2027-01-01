# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionChange do
  @moduledoc """
  One entry of a connection's history (#72, "What changed"; #15): it was added (`added`), its
  secret was replaced (`secret_replaced`), its settings changed (`changed`), it was tested
  (`tested`, with the test's `outcome`), paused (`paused`), resumed (`resumed`), trusted
  (`trusted`), not trusted any more (`untrusted`) or removed
  (`removed`). Each keeps who did it (`by`), when (`inserted_at`), the reason they gave
  (`reason`) and the connection's name at that moment, never its secret, sealed or not.

  A row is written only as the listener of `:connection_changed`
  (`MishkaAutomation.Engine.Signals`), inline in the connection's own action
  (`MishkaAutomation.Resources.Changes.ConnectionHistory`), so a change always leaves its row and
  a row is never written alone: `:record` passes only as that listener, and no person may call
  it. The history is append only (no update or destroy action) and outlives its connection:
  `connection_id` points at no row, so removing the connection keeps what happened to it.

  A person who holds the Automation settings area of the site reads its connections' history
  (`:of_connection`), the newest first; a master reads any site's (`:master_of_connection`), with
  the site a row belongs to (`site`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @kinds [
    :added,
    :secret_replaced,
    :changed,
    :tested,
    :paused,
    :resumed,
    :trusted,
    :untrusted,
    :removed
  ]
  @readers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  postgres do
    table "mishka_automation_connection_changes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:connection_id, :inserted_at]
      index [:by_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "Keeps one entry of a connection's history; only `:connection_changed` writes it."
      accept [:connection_id, :name, :kind, :reason, :outcome, :by_id]
    end

    read :of_connection do
      description "The history of one connection of the site, the newest first."
      argument :connection_id, :uuid, allow_nil?: false
      filter expr(connection_id == ^arg(:connection_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, offset?: true, required?: false
    end

    read :master_of_connection do
      description "The history of one connection of any site, the newest first: a master."
      argument :connection_id, :uuid, allow_nil?: false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      filter expr(connection_id == ^arg(:connection_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, offset?: true, required?: false
    end
  end

  policies do
    bypass [action(:record), signal_in(MishkaAutomation.Engine.Signals, :connection_changed)] do
      authorize_if always()
    end

    policy action(:record) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :connection_id, :uuid do
      allow_nil? false
      public? true
      description "The connection it happened to; it stays when the connection is removed."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 40
      description "The connection's name at that moment."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      constraints one_of: @kinds
    end

    attribute :reason, :string do
      public? true
      constraints max_length: 500, trim?: true
      description "Why, in the words of the person who did it; nil when none was asked."
    end

    attribute :outcome, :atom do
      public? true
      constraints one_of: [:answered, :refused, :failed]
      description "How a test ended; nil for every other entry."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who did it; nil when nobody did, or the account is gone."
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :connection_changed, :record
    end
  end

  calculations do
    calculate :by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :by} do
      public? true
      description "Who did it as the reader may see them, a master's included."
    end
  end

  @doc "The kinds of entry a connection's history keeps."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds
end
