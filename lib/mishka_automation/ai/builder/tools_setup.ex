# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.ToolsSetup do
  @moduledoc """
  The Tools chip of a Let a model use tools step in the Builder (#266): the MCP hub's tools it may
  use, each running alone or asking a person first (`MishkaAutomationWeb.AI.Inspector.Picks`), saved
  as it is changed. It writes the step's `tools` and `ask_before` and nothing else.
  """
  use Ash.Resource, domain: MishkaAutomation.AI.Builder, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  alias MishkaAutomation.Builder.{AskSetup, SetupForm, Typed}
  alias MishkaAutomationWeb.AI.Inspector.Picks

  mishka_gervaz do
    form do
      identity do
        name :ai_tools_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :tools, Picks do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Tools it may use") end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:tools]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :tools, :map, public?: true
  end

  @impl SetupForm
  @doc "The step's tools and those that ask first, as one value the picker puts."
  def values(settings),
    do: %{tools: %{"tools" => names(settings["tools"]), "ask" => names(settings["ask_before"])}}

  @impl SetupForm
  def ops(id, %{"tools" => %{} = picked}, _defaults) do
    tools = names(picked["tools"])
    ask = Enum.filter(names(picked["ask"]), &(&1 in tools))
    [SetupForm.put(id, "tools", tools), SetupForm.put(id, "ask_before", ask)]
  end

  def ops(_id, _values, _defaults), do: []

  defp names(names),
    do: names |> List.wrap() |> Enum.filter(&(is_binary(&1) and &1 != "")) |> Enum.uniq()
end
