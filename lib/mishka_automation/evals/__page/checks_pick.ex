# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.ChecksPick do
  @moduledoc """
  The picker that keeps a list of Checks and learning to one check, pack, workflow or step, as mishka_gervaz
  declares it: searchable, a page at a time. The section hands it `defaults`: `key`, the parameter of the
  address it sets, and `choices`, `{words, value}` pairs.

  It is never saved. What is picked goes into the page's address (`picked/2`, the form's `on_validate`
  hook, `{:checks_go, changes}` of `MishkaAutomationWeb.Checks.Section`). A Lua script never reaches it.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource, AshLua.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Page.ChecksPick

  mishka_gervaz do
    form do
      identity do
        name :checks_pick
      end

      source do
        actions do
          create :pick
          read :read
        end

        access :update, false
      end

      fields do
        field :pick, :select do
          mode :search
          page_size 15
          options &ChecksPick.options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Show only") end
            placeholder fn -> dgettext("mishka_gervaz", "Type to search") end
            empty_text fn -> dgettext("mishka_gervaz", "Nothing matches") end
          end
        end
      end

      hooks do
        on_validate &ChecksPick.picked/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  lua do
    expose? false
  end

  actions do
    defaults [:read]

    create :pick do
      description "What was picked; nothing is saved."
      accept [:pick]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :pick, :string, public?: true, constraints: [max_length: 200]
  end

  @doc "The choices the section handed in `defaults` (`choices`)."
  @spec options(map()) :: [{String.t(), String.t()}]
  def options(state), do: (Map.get(state, :defaults) || %{}) |> Map.get(:choices, [])

  @doc "The form's `on_validate` hook: the page keeps its list to what was picked."
  @spec picked(map(), map()) :: map()
  def picked(%{"form" => %{"pick" => pick}} = params, %{defaults: %{key: key}})
      when is_binary(pick) and pick != "" do
    send(self(), {:checks_go, %{key => pick}})
    params
  end

  def picked(params, _state), do: params
end
