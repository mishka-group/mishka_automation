# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubShop do
  @moduledoc """
  A test shop whose buyers use the MCP hub (#180): one resource of purchases, each a buyer's own
  on one site, kept in ETS so the suite needs no table. It stands for a shop extension that sells
  files and licences: what the hub may hand a buyer, and what it never may.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.HubShop.Purchase
  end
end

defmodule MishkaAutomation.Test.HubShop.Purchase do
  @moduledoc """
  A purchase of a buyer on one site: what they bought, its download and its licence key.
  `:mine` reads the actor's own (the plain `:read`, no policy allows); `:refund` moves money back, and the actor's own policy allows it,
  so only the hub's groups keep it from a buyer's key; `:seed` makes one for a test.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubShop,
    otp_app: :mishka_automation_hub_shop,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  actions do
    defaults [:read]

    read :mine do
      filter expr(buyer_id == ^actor(:id))
    end

    create :seed do
      accept [:site_id, :buyer_id, :item, :download, :licence]
    end

    update :refund do
      change set_attribute(:refunded, true)
    end
  end

  policies do
    policy action(:seed) do
      authorize_if always()
    end

    policy action([:mine, :refund]) do
      authorize_if expr(buyer_id == ^actor(:id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :buyer_id, :uuid, allow_nil?: false, public?: true
    attribute :item, :string, allow_nil?: false, public?: true
    attribute :download, :string, public?: true
    attribute :licence, :string, public?: true
    attribute :refunded, :boolean, default: false, public?: true
  end
end

defmodule MishkaAutomation.Test.Hooks.HubShopTools do
  @moduledoc """
  The test shop's `"hub:tools"` plugin, plain maps as a shop that does not depend on Automation
  writes them: a buyer's own purchases in the `account` group, and a refund, which the group never
  offers because it changes something.
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

  @impl true
  def call(%{tools: tools} = data), do: {:reply, %{data | tools: tools ++ tools()}}

  @doc "What it declares."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "hub_shop.my_purchases",
        resource: MishkaAutomation.Test.HubShop.Purchase,
        action: :mine,
        group: "account",
        open_to: :site_user,
        summary: "The files and licences you bought"
      },
      %{
        name: "hub_shop.refund",
        resource: MishkaAutomation.Test.HubShop.Purchase,
        action: :refund,
        group: "account",
        open_to: :site_user,
        summary: "Refunds one of your purchases"
      }
    ]
end

defmodule MishkaAutomation.Test.Hooks.HubShopLateTools do
  @moduledoc """
  A tool the test shop adds later, after an MCP that holds the whole shop was made: the MCP
  offers it with no edit (ADR 0035).
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 55}

  @impl true
  def call(%{tools: tools} = data), do: {:reply, %{data | tools: tools ++ tools()}}

  @doc "What it declares."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "hub_shop.my_receipts",
        resource: MishkaAutomation.Test.HubShop.Purchase,
        action: :mine,
        group: "account",
        open_to: :site_user,
        summary: "The receipts of what you bought"
      }
    ]
end
