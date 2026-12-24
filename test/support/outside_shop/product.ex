# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.Catalogue do
  @moduledoc "The shop's Ash domain: its products."

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource OutsideShop.Product
  end
end

defmodule OutsideShop.Product do
  @moduledoc """
  A product of one site, whose `:restock` is the shop's action for workflows, agents and the MCP
  hub (#356): `OutsideShop.Product.Actions` names the domain, and every action of it is a tool with
  this resource's own policies. Kept in ETS, so a test needs no table.
  """

  use Ash.Resource,
    domain: OutsideShop.Catalogue,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  actions do
    defaults [:read]

    create :create do
      primary? true
      accept [:name, :stock]
    end

    update :restock do
      description "Adds what came in to a product's stock"
      require_atomic? false
      argument :by, :integer, allow_nil?: false, constraints: [min: 1]

      change fn changeset, _context ->
        by = Ash.Changeset.get_argument(changeset, :by) || 0
        Ash.Changeset.change_attribute(changeset, :stock, changeset.data.stock + by)
      end
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: ["admin:dashboard:shop:product"]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :stock, :integer, allow_nil?: false, default: 0, public?: true
    attribute :site_id, :uuid, allow_nil?: false, public?: true
  end
end

defmodule OutsideShop.Product.Actions do
  @moduledoc "The hook that hands the shop's actions to whoever runs tools."

  use MishkaCmsCore.Agent.Actions,
    domains: [OutsideShop.Catalogue],
    prefix: "shop",
    group: "content"
end
