# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.SourcePick do
  @moduledoc """
  The source select of the Library's Tools (#35, "All sources"), as mishka_gervaz declares it: the
  extensions that bring tools (`MishkaAutomation.Tools.sources/1`), each with its count.

  It is never saved. The source picked is handed to the page as `{:library_source, source}`
  (`picked/2`, the form's `on_validate` hook), which keeps it in its address and goes back to the
  first page of the table.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Tools

  mishka_gervaz do
    form do
      identity do
        name :library_source_pick
      end

      source do
        actions do
          create :pick
          read :read
        end

        access :update, false
      end

      fields do
        field :source, :select do
          options &MishkaAutomation.Library.SourcePick.options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Source") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Library.SourcePick.picked/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :pick do
      description "The source picked; nothing is saved."
      accept [:source]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :source, :string, public?: true, constraints: [max_length: 80]
  end

  @doc "The choices: every source, then each source with how many tools it brings."
  @spec options() :: [{String.t(), String.t()}]
  def options do
    sources = Tools.sources(Tools.all())

    [
      {dgettext("default", "All {$count} sources", count: length(sources)), "all"}
      | for({source, count} <- sources, do: {"#{source} · #{count}", source})
    ]
  end

  @doc "The form's `on_validate` hook: the source picked is sent to the page as `{:library_source, source}`."
  @spec picked(map(), map()) :: map()
  def picked(%{"form" => %{"source" => source}} = params, _state) when is_binary(source) do
    send(self(), {:library_source, source})
    params
  end

  def picked(params, _state), do: params
end
