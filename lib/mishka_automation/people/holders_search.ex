# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.HoldersSearch do
  @moduledoc """
  "Search these people" in the window "Who has ..." of Settings, over a group of more people than it
  shows at first, as mishka_gervaz declares it: one text box, never saved. What is typed is handed to the
  page as `{:holders_q, text}` (`typed/2`, the form's `on_validate` hook).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource, AshLua.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :holders_search
      end

      source do
        actions do
          create :search
          read :read
        end

        access :update, false
      end

      fields do
        field :q, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Search these people") end
            placeholder fn -> dgettext("mishka_gervaz", "Search a name or a site") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.People.HoldersSearch.typed/2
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

    create :search do
      description "The words typed; nothing is saved."
      accept [:q]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :q, :string, public?: true, constraints: [max_length: 120]
  end

  @doc "The form's `on_validate` hook: sends the page the words typed, the params as they are."
  @spec typed(map(), map()) :: map()
  def typed(%{"form" => %{"q" => text}} = params, _state) when is_binary(text) do
    send(self(), {:holders_q, String.slice(text, 0, 120)})
    params
  end

  def typed(params, _state), do: params
end
