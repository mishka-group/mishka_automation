# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.OpenLimitsForm do
  @moduledoc """
  The ceilings of the MCPs without sign-in in Settings, MCPs without sign-in (#188 stage 7, ADR
  0024): calls a minute of one address on every open MCP of a server, of every address on a
  server, on one site, and the most an admin may give one open MCP for one address and for all
  (`MishkaAutomation.Hub.OpenLimits`). Empty takes what it ships with. Only a master may save it
  (`MishkaAutomation.set_hub_open_limits/3`, which keeps the change as a line of the activity
  log); anyone else is refused and nothing is kept.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :hub_open_limits
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :ceilings do
          fields [:opened, :node_address, :node, :site, :each_most, :mcp_most, :reason]
        end
      end

      fields do
        field :opened, :hidden

        field :node_address, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "One address on a server") end
            placeholder fn -> dgettext("mishka_gervaz", "60") end
          end
        end

        field :node, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Every address on a server") end
            placeholder fn -> dgettext("mishka_gervaz", "3000") end
          end
        end

        field :site, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Every open MCP of one site") end
            placeholder fn -> dgettext("mishka_gervaz", "600") end
          end
        end

        field :each_most, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "The most one address may have on one MCP") end
            placeholder fn -> dgettext("mishka_gervaz", "120") end
          end
        end

        field :mcp_most, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "The most one MCP may take") end
            placeholder fn -> dgettext("mishka_gervaz", "1200") end
          end
        end

        field :reason, :text do
          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:opened, :node_address, :node, :site, :each_most, :mcp_most, :reason]
      manual MishkaAutomation.Settings.OpenLimitsForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What was kept when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :node_address, :integer, public?: true, constraints: [min: 1, max: 10_000]
    attribute :node, :integer, public?: true, constraints: [min: 1, max: 100_000]
    attribute :site, :integer, public?: true, constraints: [min: 1, max: 50_000]
    attribute :each_most, :integer, public?: true, constraints: [min: 1, max: 1200]
    attribute :mcp_most, :integer, public?: true, constraints: [min: 1, max: 12_000]
    attribute :reason, :string, public?: true, constraints: [max_length: 500]
  end
end

defmodule MishkaAutomation.Settings.OpenLimitsForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.OpenLimitsForm` for every site, as a master, through
  `MishkaAutomation.set_hub_open_limits/3`. Anyone else is refused and nothing is saved.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Hub.OpenLimits
  alias MishkaAutomation.Meanwhile

  @names [:node_address, :node, :site, :each_most, :mcp_most]

  @impl true
  def create(changeset, _opts, %{actor: %{site_id: nil} = actor}) do
    typed = Map.new(@names, &{&1, Ash.Changeset.get_attribute(changeset, &1)})
    opened = Ash.Changeset.get_attribute(changeset, :opened)
    reason = Ash.Changeset.get_attribute(changeset, :reason)

    with {:ok, limits} <- Meanwhile.mine(opened, typed, OpenLimits.ceilings(nil)),
         {:ok, _line} <- MishkaAutomation.set_hub_open_limits(limits, reason, actor: actor) do
      {:ok, struct(changeset.resource, Map.merge(limits, %{id: Ash.UUID.generate()}))}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
