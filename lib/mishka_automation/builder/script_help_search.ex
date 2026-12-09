# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.ScriptHelpSearch do
  @moduledoc """
  The search box of the Builder's Lua help (`MishkaAutomationWeb.Builder.ScriptHelp`): a gervaz
  form whose save keeps nothing, whose `on_validate` hook (`searched/2`) hands what was typed to
  the help named in its `defaults` (`notify: {module, id}`), which narrows its list as you type.
  Enter empties the box and the help lists everything again (`cleared/2`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :script_help_search
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :query, :text do
          max_length 80

          ui do
            label fn -> dgettext("mishka_gervaz", "Search the help") end
            placeholder fn -> dgettext("mishka_gervaz", "input, runs, log…") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Builder.ScriptHelpSearch.searched/2
        after_save &MishkaAutomation.Builder.ScriptHelpSearch.cleared/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc """
  The form's `on_validate` hook: sends what was typed to the help that drew the form, and hands
  the params back unchanged.
  """
  @spec searched(map(), map()) :: map()
  def searched(params, %{defaults: %{notify: {module, id}}}) do
    query = params |> Map.get("form", params) |> Map.get("query")
    Phoenix.LiveView.send_update(module, id: id, query: to_string(query))
    params
  end

  def searched(params, _state), do: params

  @doc """
  The form's `after_save` hook: Enter in the box saves the form, which then starts over empty, so
  the help shows its whole list again.
  """
  @spec cleared(struct(), map()) :: :ok
  def cleared(_record, state) do
    searched(%{"query" => ""}, state)
    :ok
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:query]
      manual MishkaAutomation.Builder.Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :query, :string, public?: true, constraints: [max_length: 80]
  end
end
