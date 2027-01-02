# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Whole do
  @moduledoc """
  The whole draft an agent's call leaves (`workflows.apply`, #446). Each op is judged alone by
  `MishkaAutomation.Builder.AgentOp`; `judge/2` looks at what all of them made together, before any of
  it lands, and only at what this call brought about: a fault the draft had before is the Audit's
  (`MishkaAutomationWeb.Builder.Audit`).

  | What the call leaves | What happens |
  |---|---|
  | the start alone, its group empty and no pipe out of it, and one group nothing leads to | a pipe from the start to that group is added |
  | the same with two or more such groups | it lands, and the Audit names each group nothing leads to: only the agent knows which comes first, and one more pipe says it |
  | a new group with no step in it, beside new steps, that no pipe touches | it is left out |
  | the same with a pipe to or from it | the call is refused |
  | a step one of whose own outcomes leads on, and another that leads nowhere and is not in its `ends_on` | the call is refused: only the agent knows what the person wants then |

  A call that adds groups and no step fills them in its next one, so its empty groups stay.

  What is right and still worth saying is `left`, a sentence for the person: a step that reads all a
  webhook or a signal sends, whose fields nobody knows before it comes.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomationWeb.Builder.{Document, Helpers}
  alias MishkaCmsBuilder.Graph

  @whole_input ~r/\{\{\s*input\s*\}\}/
  @unknown_starts ~w(webhook signal)

  @typedoc "Something that is not done yet: the part it is about and the sentence for the person."
  @type left :: %{part: %{String.t() => String.t()}, says: String.t()}

  @doc """
  What the graph `later`, which a call's ops made of `before`, still needs: the ops, in an agent's own
  words, that make it whole, and what is `left` to say. Or the sentences that refuse the call.
  """
  @spec judge(Graph.t(), Graph.t()) ::
          {:ok, %{ops: [map()], left: [left()]}} | {:error, [String.t()]}
  def judge(before, later) do
    was = Document.to_draft(before)
    now = Document.to_draft(later)
    {touched, loose} = was |> empty(now) |> Enum.split_with(&touched?(&1, now))
    open = open_ends(now, later) -- open_ends(was, before)

    case Enum.map(touched, &unfilled/1) ++ Enum.map(open, &undecided/1) do
      [] ->
        joins = start(Draft.alone(was), Draft.alone(now), was)
        {:ok, %{ops: joins ++ dropped(loose), left: read_whole(now) -- read_whole(was)}}

      refused ->
        {:error, refused}
    end
  end

  # The start stood alone before, and with the same groups: no doing of this call.
  defp start(same, same, _was), do: []

  defp start(_was_alone, %{start: start, unled: [group]}, was) do
    # A pipe this call took away is not put back.
    case Enum.any?(list(was, "pipes"), &(&1["from"] == start and &1["to"] == group)) do
      true -> []
      false -> [%{"op" => "add_pipe", "from" => start, "to" => group}]
    end
  end

  defp start(_was_alone, _joined_or_several, _was), do: []

  # The groups this call added beside new steps that hold none, the ones inside another first.
  defp empty(was, now) do
    filled = Draft.filled(list(now, "groups"), list(now, "steps"))
    starts = now |> Draft.starts() |> Enum.map(& &1.group)

    case new(was, now, "steps", "id") do
      [] ->
        []

      _some ->
        was
        |> new(now, "groups", "key")
        |> Enum.reject(&(MapSet.member?(filled, &1["key"]) or &1["key"] in starts))
        |> Enum.sort_by(&(&1["parent"] in [nil, ""]))
    end
  end

  defp new(was, now, list, id) do
    had = was |> list(list) |> MapSet.new(& &1[id])
    now |> list(list) |> Enum.reject(&MapSet.member?(had, &1[id]))
  end

  defp touched?(%{"key" => key}, draft),
    do: Enum.any?(list(draft, "pipes"), &(key in [&1["from"], &1["to"]]))

  defp dropped(groups),
    do: for(%{"key" => key} <- groups, do: %{"op" => "remove_group", "group" => key})

  defp unfilled(%{"key" => key}),
    do:
      plain(
        "default",
        gettext_noop(
          "The group {$group} holds no step, so its pipe leads nowhere. Add its step in the same call, or leave out the group and its pipe."
        ),
        group: key
      )

  defp undecided({step, open}),
    do:
      plain(
        "default",
        gettext_noop(
          "{$step} also ends with {$open}, and nothing says what happens then. Add a pipe for each, or one of kind always for all of them, or name them in the step's ends_on when the run may end there."
        ),
        step: step,
        open: Enum.join(open, ", ")
      )

  # The step that decides is the last of its group: a pipe names one of its outcomes and none takes the
  # others.
  defp open_ends(draft, graph) do
    by_group = Enum.group_by(list(draft, "pipes"), & &1["from"], & &1["on"])

    for step <- list(draft, "steps"),
        {:ok, module} <- [Plugins.fetch(:step_types, step["type"])],
        [_one | _more] = own <- [StepType.own_outcomes(module, step["settings"])],
        taken = by_group[step["group"]] || [],
        Enum.any?(taken, &(&1 in own)) and not Enum.any?(taken, &(&1 in [nil, "", "ok"])),
        [_one | _more] = open <- [own -- (taken ++ (step["ends_on"] || []))],
        last?(graph, step),
        do: {step["id"], open}
  end

  defp last?(graph, %{"id" => id, "group" => group}) do
    case graph |> Graph.members(group) |> List.last() do
      nil -> false
      member -> Helpers.field(member, :id) == id
    end
  end

  defp read_whole(draft) do
    starts = for start <- Draft.starts(draft), do: start.trigger["type"]
    named? = match?(%{"fields" => [_one | _more]}, draft["inputs"])

    case Enum.any?(starts, &(&1 in @unknown_starts)) and not named? do
      true ->
        for step <- list(draft, "steps"),
            (step["settings"] || %{}) |> JSON.encode!() |> String.match?(@whole_input) do
          %{
            part: %{"step" => step["id"]},
            says:
              plain(
                "default",
                gettext_noop(
                  ~s("{$step}" reads all that is sent. If one field holds the text, say its name.)
                ),
                step: step["name"] || step["id"]
              )
          }
        end

      false ->
        []
    end
  end

  defp list(draft, key), do: draft[key] || []
end
