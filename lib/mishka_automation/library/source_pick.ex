# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.SourcePick do
  @moduledoc """
  The source select of the Library's Tools (#35, "All sources"), as mishka_gervaz declares it: the
  sources of the tools the table lists (derived actions and the site's outside servers too), each
  with how many of its tools are offered, the ones the header counts, and how many the table lists
  when it is picked. The page hands them in the form's `defaults` as `sources`
  (`[{source, offered, listed}]`, from `MishkaAutomation.Tools.sources/1`), so the pick reads
  nothing itself.

  Beside it, `tq` finds a tool by its name (`automation:connection:test`, or a part of it such as
  `mark_all_read`).

  It is never saved. The source picked is handed to the page as `{:library_source, source}` and
  the name typed as `{:library_tool_q, text}` (`picked/2`, the form's `on_validate` hook), which
  keeps each in its address (`source`, `tq`) and goes back to the first page of the table.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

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
          options &MishkaAutomation.Library.SourcePick.options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Source") end
          end
        end

        field :tq, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Find a tool") end
            placeholder fn -> dgettext("mishka_gervaz", "Find a tool by name…") end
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
      description "The source picked and the name typed; nothing is saved."
      accept [:source, :tq]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :source, :string, public?: true, constraints: [max_length: 80]
    attribute :tq, :string, public?: true, constraints: [max_length: 120]
  end

  @doc """
  The choices of the form `state`: every source, then each source the page handed in its
  `defaults` (`sources`, `[{source, offered, listed}]`) with how many of its tools are offered of
  the ones listed.
  """
  @spec options(map()) :: [{String.t(), String.t()}]
  def options(state) do
    sources =
      case state do
        %{defaults: %{sources: sources}} when is_list(sources) -> sources
        _none -> []
      end

    [
      {dgettext("default", "All {$count} sources", count: length(sources)), "all"}
      | for {source, offered, listed} <- sources do
          {dgettext("default", "{$source} · {$offered} offered of {$listed}",
             source: source,
             offered: offered,
             listed: listed
           ), source}
        end
    ]
  end

  @doc """
  The form's `on_validate` hook: the source picked is sent to the page as
  `{:library_source, source}`, the name typed as `{:library_tool_q, text}`.
  """
  @spec picked(map(), map()) :: map()
  def picked(%{"form" => form} = params, _state) when is_map(form) do
    if is_binary(form["source"]), do: send(self(), {:library_source, form["source"]})

    if is_binary(form["tq"]),
      do: send(self(), {:library_tool_q, String.slice(form["tq"], 0, 120)})

    params
  end

  def picked(params, _state), do: params
end
