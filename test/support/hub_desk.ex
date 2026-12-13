# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubDesk do
  @moduledoc """
  A test help desk whose actions declare their rules for agents (#193, stage 5) with
  `MishkaAutomation.Hub.AgentRules`: tickets kept in ETS, so the suite needs no table.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.HubDesk.Ticket
  end
end

defmodule MishkaAutomation.Test.HubDesk.Ticket do
  @moduledoc """
  A ticket of one site. `:close` is a person's (its line "Close a ticket"), `:escalate` asks
  first, `:wipe` never runs for an agent, and `:close_all` is a generic action that closes a
  ticket from inside, handing its context on as the door's actions do. A master's bypass would
  let everything through, so the rules must come before it.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubDesk,
    otp_app: :mishka_automation_hub_desk,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [MishkaAutomation.Hub.AgentRules]

  agent_rules do
    rule :close, :person, line: "Close a ticket"
    rule :escalate, :ask
    rule :wipe, :never
  end

  actions do
    defaults [:read]

    create :open do
      accept [:site_id, :title]
    end

    update :close do
      change set_attribute(:closed, true)
    end

    update :escalate do
      change set_attribute(:escalated, true)
    end

    destroy :wipe

    action :close_all, :integer do
      argument :id, :uuid, allow_nil?: false

      run fn input, context ->
        ticket = Ash.get!(__MODULE__, input.arguments.id, Ash.Context.to_opts(context))

        case ticket
             |> Ash.Changeset.for_update(:close, %{}, Ash.Context.to_opts(context))
             |> Ash.update() do
          {:ok, _closed} -> {:ok, 1}
          {:error, error} -> {:error, error}
        end
      end
    end
  end

  policies do
    bypass actor_attribute_equals(:site_id, nil) do
      authorize_if always()
    end

    policy always() do
      authorize_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :title, :string, allow_nil?: false, public?: true
    attribute :closed, :boolean, default: false, public?: true
    attribute :escalated, :boolean, default: false, public?: true
  end
end

defmodule MishkaAutomation.Test.Hooks.HubDeskTools do
  @moduledoc "The test help desk's `\"hub:tools\"` plugin: a read and its three ruled actions."
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

  alias MishkaAutomation.Test.HubDesk.Ticket

  @needs ["admin:dashboard:automation:project"]

  @impl true
  def call(%{tools: tools} = data), do: {:reply, %{data | tools: tools ++ tools()}}

  @doc "What it declares."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "hub_desk:ticket:read",
        resource: Ticket,
        action: :read,
        default: :alone,
        needs: @needs
      },
      %{
        name: "hub_desk:ticket:close",
        resource: Ticket,
        action: :close,
        default: :alone,
        needs: @needs
      },
      %{
        name: "hub_desk:ticket:escalate",
        resource: Ticket,
        action: :escalate,
        default: :alone,
        needs: @needs
      },
      %{
        name: "hub_desk:ticket:wipe",
        resource: Ticket,
        action: :wipe,
        default: :alone,
        needs: @needs
      },
      %{
        name: "hub_desk:ticket:close_all",
        resource: Ticket,
        action: :close_all,
        default: :alone,
        needs: @needs
      }
    ]
end
