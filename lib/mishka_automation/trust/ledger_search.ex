# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.LedgerSearch do
  @moduledoc """
  "Search the ledger…" on Trust and budgets (#37), as mishka_gervaz declares it: one text box.

  It is never saved. What is typed is handed to the page as `{:trust_ledger_q, text}` (`typed/2`,
  the form's `on_validate` hook, run in the page's process), and the page reads the ledger with it
  (`MishkaAutomation.LevelChange`'s `q`). The page opens it with `q`, the words in its address.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :trust_ledger_search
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
            label fn -> dgettext("mishka_gervaz", "Search the ledger") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the ledger…") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Trust.LedgerSearch.typed/2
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
  The form's `on_validate` hook: the words typed are sent to the page as `{:trust_ledger_q, text}`.
  The params stay as they are.
  """
  @spec typed(map(), map()) :: map()
  def typed(%{"form" => %{"q" => text}} = params, _state) when is_binary(text) do
    send(self(), {:trust_ledger_q, String.slice(text, 0, 120)})
    params
  end

  def typed(params, _state), do: params
end
