# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubLedger do
  @moduledoc """
  A test extension whose tools are derived from its resources (#200, ADR 0026): it declares its
  domain on the core's `"agent:actions"` event (`MishkaAutomation.Test.Hooks.HubLedgerActions`)
  and writes no tool by hand. Its records are kept in ETS, so the suite needs no table.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.HubLedger.Entry
    resource MishkaAutomation.Test.HubLedger.Book
    resource MishkaAutomation.Test.HubLedger.Shelf
  end
end

defmodule MishkaAutomation.Test.HubLedger.Entry do
  @moduledoc """
  An entry of one site, written as the CMS writes its resources: each site action has its
  `master_` twin, held to a master by the core's `TenantContext`, which runs with no tenant (a
  read that skips the tenant, a create that names its `site_id`). `made_by` says which of the two
  wrote it, and a master's change runs under the record's own site, as the core's do.
  `:master_archive` has no site twin, so only a master reaches it; `:touch` has no master twin,
  so a master runs it as a site user would, and it keeps the `site_id` of the actor that ran it, as
  an extension that reads `actor.site_id` sees it. Site users need the project permission.
  `secret` is sensitive: a call may write it and nothing an agent reads ever holds it (#201).
  `note` and the `loud_title` calculation are a master's alone (a field policy): anyone else
  reads them as forbidden fields. `titled` needs its `prefix` argument, and `broken` fails in its
  own code.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubLedger,
    otp_app: :mishka_automation_hub_ledger,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer],
    primary_read_warning?: false

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  field_policies do
    field_policy :* do
      authorize_if always()
    end

    field_policy [:note, :loud_title] do
      authorize_if actor_attribute_equals(:site_id, nil)
    end
  end

  actions do
    read :read do
      primary? true
      validate {TenantContext, require_master: false}
      description "Reads the site's entries."
    end

    read :master_read do
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      description "Reads every site's entries (masters)."
    end

    create :create do
      primary? true
      accept [:title, :status, :secret]
      validate {TenantContext, require_master: false}
      change set_attribute(:made_by, "site")
      description "Writes an entry on the site."
    end

    create :master_create do
      accept [:title, :status, :site_id]
      multitenancy :bypass
      validate present([:site_id])
      validate {TenantContext, require_master: true}
      change set_attribute(:made_by, "master")

      change fn changeset, _context ->
        Ash.Changeset.set_tenant(changeset, Ash.Changeset.get_attribute(changeset, :site_id))
      end

      description "Writes an entry on the site it names (masters)."
    end

    update :update do
      primary? true
      accept [:title, :status]
      validate {TenantContext, require_master: false}
      change set_attribute(:made_by, "site")
      description "Changes an entry of the site."
    end

    update :master_update do
      accept [:title, :status]
      multitenancy :bypass
      require_atomic? false
      validate {TenantContext, require_master: true}
      change set_attribute(:made_by, "master")

      change fn changeset, _context ->
        Ash.Changeset.set_tenant(changeset, changeset.data.site_id)
      end

      description "Changes an entry of any site (masters)."
    end

    destroy :destroy do
      primary? true
      validate {TenantContext, require_master: false}
      description "Removes an entry of the site."
    end

    destroy :master_destroy do
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      description "Removes an entry of any site (masters)."
    end

    update :master_archive do
      accept []
      multitenancy :bypass
      require_atomic? false
      validate {TenantContext, require_master: true}

      change fn changeset, _context ->
        Ash.Changeset.set_tenant(changeset, changeset.data.site_id)
      end

      change set_attribute(:status, "archived")
      description "Archives an entry of any site (masters only)."
    end

    update :touch do
      accept []
      require_atomic? false
      validate {TenantContext, require_master: false}

      change fn changeset, %{actor: actor} ->
        Ash.Changeset.force_change_attribute(changeset, :acted_in, actor.site_id)
      end

      description "Marks an entry with the site its actor acted in."
    end

    read :counted do
      description "Counted by a worker, never by an agent."
    end

    read :paged do
      description "The site's entries, answered only a page at a time."
      pagination offset?: true, required?: true
    end
  end

  policies do
    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: ["admin:dashboard:automation:project"]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :title, :string, allow_nil?: false, public?: true
    attribute :status, :string, default: "draft", public?: true
    attribute :made_by, :string, public?: true
    attribute :secret, :string, public?: true, sensitive?: true
    attribute :acted_in, :uuid, public?: true
    attribute :note, :string, public?: true
  end

  relationships do
    belongs_to :book, MishkaAutomation.Test.HubLedger.Book,
      public?: true,
      attribute_public?: false

    belongs_to :parent, MishkaAutomation.Test.HubLedger.Entry,
      public?: true,
      attribute_public?: false
  end

  calculations do
    calculate :loud_title, :string, expr(title <> "!"), public?: true

    calculate :titled, :string, expr(^arg(:prefix) <> title) do
      public? true
      argument :prefix, :string, allow_nil?: false
    end

    calculate :broken, :string, MishkaAutomation.Test.HubLedger.Broken, public?: true
  end
end

defmodule MishkaAutomation.Test.HubLedger.Broken do
  @moduledoc "A calculation whose own code fails, as a read that answers a field it cannot compute."
  use Ash.Resource.Calculation

  @impl true
  def calculate(_records, _opts, _context),
    do: raise(ArgumentError, "the ledger's secret is s3cr3t")
end

defmodule MishkaAutomation.Test.HubLedger.Book do
  @moduledoc """
  A book every site shares: a resource with no tenant, so only a master reaches it (as itself, or
  acting in a site). Its
  `entries` are the entries of the site a call acts on, each with its sensitive `secret`, and
  `master_entries` every site's, the master twin's relationship.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubLedger,
    otp_app: :mishka_automation_hub_ledger,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  actions do
    defaults [:read]
  end

  policies do
    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)

      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: ["admin:dashboard:automation:project"]}
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :name, :string, public?: true
  end

  relationships do
    has_many :entries, MishkaAutomation.Test.HubLedger.Entry, public?: true

    has_many :master_entries, MishkaAutomation.Test.HubLedger.Entry do
      public? true
      read_action :master_read
    end
  end
end

defmodule MishkaAutomation.Test.HubLedger.Shelf do
  @moduledoc """
  A shelf of one site, which no tool reads: the relationships and the counts an extension's own
  resource has beside the plain ones. `paged_entries` reads through an action that answers only
  pages, `master_entries` and the count of them refuse a tenant, and `above`, another shelf of the
  site, needs one.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubLedger,
    otp_app: :mishka_automation_hub_ledger,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  actions do
    defaults [:read]
  end

  policies do
    policy always() do
      authorize_if actor_present()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :name, :string, public?: true
    attribute :book_id, :uuid, public?: true
  end

  relationships do
    belongs_to :above, MishkaAutomation.Test.HubLedger.Shelf, public?: true

    has_many :entries, MishkaAutomation.Test.HubLedger.Entry do
      public? true
      source_attribute :book_id
      destination_attribute :book_id
    end

    has_many :paged_entries, MishkaAutomation.Test.HubLedger.Entry do
      public? true
      source_attribute :book_id
      destination_attribute :book_id
      read_action :paged
    end

    has_many :master_entries, MishkaAutomation.Test.HubLedger.Entry do
      public? true
      source_attribute :book_id
      destination_attribute :book_id
      read_action :master_read
    end
  end

  aggregates do
    count :entries_count, :entries, public?: true
    count :master_entries_count, :master_entries, public?: true
  end
end

defmodule MishkaAutomation.Test.Hooks.HubLedgerActions do
  @moduledoc """
  The test ledger's plugin on `"agent:actions"`: its domain, what is no tool skipped with its reason and
  the rules the hub carries (#200): removing an entry is a person's, and a change asks first when
  it sets `status` to `final`.
  """
  use MishkaCmsCore.Agent.Actions,
    domains: [MishkaAutomation.Test.HubLedger],
    group: "dev",
    skip: [
      {MishkaAutomation.Test.HubLedger.Entry, [:counted], "counted by a worker"},
      {MishkaAutomation.Test.HubLedger.Entry, [:paged], "read through a shelf"},
      {MishkaAutomation.Test.HubLedger.Shelf, :all, "read by the tests of include itself"}
    ],
    rules: [
      {MishkaAutomation.Test.HubLedger.Entry, :destroy, :person},
      {MishkaAutomation.Test.HubLedger.Entry, :update, {:ask, when: [status: ["final"]]}}
    ]
end

defmodule MishkaAutomation.Test.Hooks.HubLedgerTools do
  @moduledoc """
  A `"hub:tools"` plugin that writes one of the ledger's derived tools by hand: the hand-written
  entry wins, with its own summary and permission.
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

  @impl true
  def call(%{tools: tools} = data), do: {:reply, %{data | tools: tools ++ tools()}}

  @doc "What it declares."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "hub_ledger:entry:read",
        resource: MishkaAutomation.Test.HubLedger.Entry,
        action: :read,
        master_action: :master_read,
        summary: "The entries, as written by hand",
        group: "dev",
        needs: ["admin:dashboard:automation:project"]
      }
    ]
end

defmodule MishkaAutomation.Test.Hooks.HubLedgerOperations do
  @moduledoc """
  The ledger's hand-written operations on `"agent:operations"`, as an extension writes its own for
  their receipts: `update` and `destroy` under the names the derived maps of
  `MishkaAutomation.Test.Hooks.HubLedgerActions` also have, each with its rule (ADR 0026 point 2).
  """
  use MishkaCmsCore.Agent.Operation

  alias MishkaCmsCore.Agent.Operation

  @operations for action <- [:update, :destroy],
                  do:
                    Operation.new!(%{
                      name: "hub_ledger:entry:#{action}",
                      resource: MishkaAutomation.Test.HubLedger.Entry,
                      action: action,
                      master_action: :"master_#{action}",
                      visibility: ["admin:dashboard:automation:project"],
                      stages: [:dispatched, :action_committed],
                      required: [:action_committed]
                    })

  @impl MishkaCmsCore.Agent.Operation
  def operations, do: @operations
end

defmodule MishkaAutomation.Test.Hooks.HubManyTools do
  @moduledoc """
  A `"hub:tools"` plugin with two thousand reads of the ledger, to measure what building and
  searching a catalogue that large costs (#200).
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 80}

  @impl true
  def call(%{tools: tools} = data), do: {:reply, %{data | tools: tools ++ tools()}}

  @doc "What it declares."
  @spec tools() :: [map()]
  def tools,
    do:
      for(
        n <- 1..2_000,
        do: %{
          name: "hub_many:entry:read_#{n}",
          resource: MishkaAutomation.Test.HubLedger.Entry,
          action: :read,
          summary: "Reads the entries, copy #{n}",
          needs: ["admin:dashboard:automation:project"]
        }
      )
end
