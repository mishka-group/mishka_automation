# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.InWords do
  @moduledoc """
  A workflow's draft as a person reads it on a decision card (`MishkaAutomation.Hub.DryRun.writes/4`):

      InWords.pairs(draft, site_id)
      #=> [
      #=>   {"Starts", "Every night at 02:00"},
      #=>   {"Steps", ["Read the page (Use a CMS tool)", "Tell the owner (Notify)"]},
      #=>   {"Tools it uses", ["runtime:page:read"]},
      #=>   {"Problems", "Pick who is told."}
      #=> ]

  How it starts is in its trigger type's own words, each step has its name and its type's, in the
  order of the groups they stand in, and the problems are those the Builder shows
  (`MishkaAutomation.Resources.Changes.Draft.problems/2`). A part with nothing to say is left out,
  but a workflow with no step says so. No ids, and no query of its own.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3, unmark: 1]

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Changes.{Draft, PutStepTypes}
  alias MishkaAutomation.Workflow

  @doc "The parts of `draft` in words, as the pairs a card says them by, see the moduledoc."
  @spec pairs(map(), String.t() | nil) :: [{String.t(), String.t() | [String.t()]}]
  def pairs(draft, site_id) when is_map(draft) do
    [
      {gettext("Starts"), starts(draft)},
      {gettext("Steps"), steps(draft)},
      {gettext("Tools it uses"), PutStepTypes.tools(draft)},
      {gettext("Problems"), problems(draft, site_id)}
    ]
    |> Enum.reject(fn {_name, said} -> said in [[], ""] end)
  end

  defp starts(draft),
    do: draft |> Workflow.Draft.starts() |> Enum.map_join("; ", &start(&1.trigger))

  defp start(trigger) do
    with type when is_binary(type) <- trigger["type"],
         {:ok, module} <- Plugins.fetch(:trigger_types, type) do
      module.title(trigger["settings"] || %{})
    else
      _unknown -> plain("default", gettext_noop("By hand"), [])
    end
  end

  defp steps(draft) do
    places =
      draft
      |> list("groups")
      |> Enum.map(& &1["key"])
      |> Enum.with_index()
      |> Map.new()

    draft
    |> list("steps")
    |> Enum.sort_by(&Map.get(places, &1["group"], map_size(places)))
    |> Enum.map(&step/1)
    |> case do
      [] -> plain("default", gettext_noop("none yet"), [])
      steps -> steps
    end
  end

  defp step(step) do
    type = step["type"]
    label = label(type)

    case step["name"] do
      name when is_binary(name) and name not in ["", label] -> "#{name} (#{label})"
      _none -> label
    end
  end

  defp label(type) do
    case is_binary(type) && Plugins.fetch(:step_types, type) do
      {:ok, module} -> module.info().label
      _unknown -> to_string(type)
    end
  end

  defp problems(draft, site_id),
    do:
      draft
      |> Draft.problems(site_id)
      |> Enum.map(&unmark(&1["message"]))
      |> Enum.uniq()
      |> Enum.join(" ")

  defp list(draft, key),
    do: draft[key] |> List.wrap() |> Enum.filter(&is_map/1)
end
