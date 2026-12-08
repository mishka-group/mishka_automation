# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.Search do
  @moduledoc """
  "Search steps, tools and skills…" on the Library (#35), as mishka_gervaz declares it: one text
  box for the whole page.

  It is never saved. What is typed is handed to the page as `{:library_q, text}` (`typed/2`, the
  form's `on_validate` hook, run in the page's process), and the page filters its step types,
  tools and skills with it. The page opens it with `q`, the words in its address.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :library_search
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
            label fn -> dgettext("mishka_gervaz", "Search the library") end
            placeholder fn -> dgettext("mishka_gervaz", "Search steps, tools and skills…") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Library.Search.typed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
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

  @doc """
  The form's `on_validate` hook: the words typed are sent to the page as `{:library_q, text}`.
  The params stay as they are.
  """
  @spec typed(map(), map()) :: map()
  def typed(%{"form" => %{"q" => text}} = params, _state) when is_binary(text) do
    send(self(), {:library_q, String.slice(text, 0, 120)})
    params
  end

  def typed(params, _state), do: params
end
