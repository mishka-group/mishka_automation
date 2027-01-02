# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Story do
  @moduledoc """
  What a draft does now, as the numbered lines an answer of the assistant opens with (#446):

  ```text
  Starts when a webhook is called
  1. Look for bad words · Classify · 2 answers go on
       If bad words: 2. Send the alert
       If it ends with "clean" or it is not sure: the run ends here
  2. Send the alert · Notify
  ```

  It is read from the builder's document alone, so no line of it is a model's. The order is the one a run
  takes: from each start along the pipes, each step once, and a group nothing leads to is left out, since
  the Audit says it. Each line names its `part` (a `step`, a `group` or a `pipe`) and its `level`.

  A branch with exactly two ways of which one leads on may have been read the wrong way round, so its line
  has `turn`, the words of the other way: `%{"step" => id, "to" => outcome}`, or `%{"pipe" => id}` for a
  condition.

  The lines are kept in a row with the answer and read by agents, so they are plain text.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3, unmark: 1]

  alias MishkaAutomation.Builder.WhatChanged
  alias MishkaAutomation.{PipeKind, Plugins, StepType}
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomationWeb.Builder.{Document, Helpers, Library}
  alias MishkaCmsBuilder.Graph

  @most 12

  @typedoc "One line, with text keys as a row keeps it."
  @type line :: %{required(String.t()) => String.t() | non_neg_integer() | map()}

  @doc "The most lines an answer shows; the last one then says how many steps are left."
  @spec most() :: pos_integer()
  def most, do: @most

  @doc "The lines of the builder's `document`, or none for one with no step."
  @spec of(struct()) :: [line()]
  def of(document) do
    draft = Document.to_draft(document)
    groups = Map.new(draft["groups"] || [], &{&1["key"], &1})
    pipes = pipes(draft)
    starts = Draft.starts(draft)
    begins = begins(starts, draft)
    order = walk(begins, pipes, [])

    ctx = %{
      document: document,
      groups: groups,
      pipes: Enum.group_by(pipes, & &1.data["from"]),
      steps: Map.new(draft["steps"] || [], &{&1["id"], &1})
    }

    ctx = Map.put(ctx, :numbers, order |> Enum.flat_map(&steps_in(&1, ctx)) |> numbered())

    case map_size(ctx.numbers) do
      0 -> []
      _some -> starts |> Enum.map(&start(&1, ctx)) |> Kernel.++(lines(order, ctx)) |> cut()
    end
  end

  # Where a start's run begins when no pipe says so is its first group with a step.
  defp begins(starts, draft) do
    alone = Draft.alone(draft)

    for %{group: group} when is_binary(group) <- starts,
        key <- if(alone && alone.start == group, do: [group, alone.begins], else: [group]),
        do: key
  end

  defp pipes(draft) do
    ids = get_in(draft, ["metadata", "pipe_ids"]) || []
    for {id, pipe} <- Enum.zip(ids, draft["pipes"] || []), do: %{id: id, data: pipe}
  end

  # The groups in the order a run reaches them, each once.
  defp walk([], _pipes, seen), do: Enum.reverse(seen)

  defp walk([group | rest], pipes, seen) do
    case group in seen do
      true ->
        walk(rest, pipes, seen)

      false ->
        next = for %{data: %{"from" => ^group, "to" => to}} <- pipes, do: to
        walk(next ++ rest, pipes, [group | seen])
    end
  end

  defp steps_in(group, ctx) do
    for member <- Graph.members(ctx.document, group),
        id = Helpers.field(member, :id),
        step <- if(is_map_key(ctx.groups, id), do: steps_in(id, ctx), else: [id]),
        is_map_key(ctx.steps, step),
        do: step
  end

  defp numbered(ids), do: ids |> Enum.uniq() |> Enum.with_index(1) |> Map.new()

  defp start(%{group: group, trigger: trigger}, ctx) do
    line(
      %{"group" => group},
      0,
      said(gettext_noop("Starts: {$start}"), start: WhatChanged.start_words(trigger)),
      %{"start" => true}
    )
    |> then(&if(is_map_key(ctx.groups, group), do: &1, else: %{&1 | "part" => %{}}))
  end

  defp lines(order, ctx) do
    order
    |> Enum.zip(tl(order) ++ [nil])
    |> Enum.flat_map(fn {group, next} -> group(group, 0, ctx) ++ ways(group, next, ctx) end)
  end

  defp group(id, level, ctx) do
    group = ctx.groups[id]
    members = for member <- Graph.members(ctx.document, id), do: Helpers.field(member, :id)
    inside = steps_in(id, ctx)

    case group["mode"] do
      mode when mode in [nil, "", "in_order"] or inside == [] ->
        Enum.flat_map(members, &member(&1, level, ctx))

      mode ->
        says =
          said(gettext_noop("{$group}, {$mode}:"),
            group: name(group),
            mode: Document.mode_label(mode)
          )

        [
          line(%{"group" => id}, level, says)
          | Enum.flat_map(members, &member(&1, level + 1, ctx))
        ]
    end
  end

  defp member(id, level, ctx) do
    case ctx do
      %{groups: %{^id => _group}} -> group(id, level, ctx)
      %{steps: %{^id => step}} -> [line(%{"step" => id}, level, titled(step, ctx))]
      _the_trigger -> []
    end
  end

  defp titled(step, ctx),
    do:
      numbered(step, ctx) <> " · " <> unmark(Library.line(step, Document.answerers(ctx.document)))

  defp numbered(step, ctx), do: "#{ctx.numbers[step["id"]]}. #{name(step)}"

  # What comes after the last step of a group: nothing is said of the one plain pipe to the next line.
  defp ways(group, next, ctx) do
    last = ctx.steps[List.last(steps_in(group, ctx))]
    pipes = ctx.pipes[group] || []

    case pipes do
      [%{data: %{"to" => ^next} = pipe}] when next != nil ->
        if plain?(pipe, last), do: [], else: told(pipes, last, ctx)

      _several ->
        told(pipes, last, ctx)
    end
  end

  defp plain?(pipe, last), do: said_when(pipe, last) == nil

  defp told(pipes, last, ctx) do
    Enum.map(pipes, &way(&1, pipes, last, ctx)) ++ ends(pipes, last)
  end

  defp way(%{id: id, data: pipe}, pipes, last, ctx) do
    target = target(pipe["to"], ctx)

    says =
      case {said_when(pipe, last), back?(pipe, last)} do
        {nil, _back?} -> said(gettext_noop("Then {$step}"), step: target)
        {at, true} -> said(gettext_noop("{$when}: back to {$step}"), when: at, step: target)
        {at, false} -> said(gettext_noop("{$when}: {$step}"), when: at, step: target)
      end

    line(%{"pipe" => id}, 1, says, turn(id, pipe, pipes, last))
  end

  defp target(group, ctx) do
    case steps_in(group, ctx) do
      [first | _more] -> numbered(ctx.steps[first], ctx)
      [] -> name(ctx.groups[group])
    end
  end

  # The badge the canvas draws on the pipe, or nil for one that is always taken.
  defp said_when(pipe, last) do
    case kind(pipe, last) do
      {:ok, module} -> with("" <> badge <- module.badge(pipe, %{labels: %{}}), do: unmark(badge))
      :error -> nil
    end
  end

  defp back?(pipe, last) do
    case kind(pipe, last) do
      {:ok, module} -> PipeKind.back?(module)
      :error -> false
    end
  end

  defp kind(pipe, last),
    do: Plugins.fetch(:pipe_kinds, PipeKind.read_kind(pipe, failures(last)))

  defp failures(%{"type" => type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> StepType.failures(Plugins.values(module))
      :error -> []
    end
  end

  defp failures(_no_step), do: []

  # The good ways of the last step that no pipe takes, while another leads on.
  defp ends(pipes, last) do
    followed = for pipe <- pipes, do: pipe.data["on"]

    with %{"id" => id} <- last,
         [_one | _more] = good <- good(last),
         true <- Enum.any?(followed, &(&1 in good)),
         false <- Enum.any?(pipes, &plain?(&1.data, last)),
         [_open | _rest] = open <- good -- followed do
      says =
        said(gettext_noop("When {$endings}: the run ends there"),
          endings: open |> PipeKind.endings() |> unmark()
        )

      [line(%{"step" => id}, 1, says)]
    else
      _all_followed -> []
    end
  end

  defp good(%{"type" => type} = step) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> StepType.outcomes(module, step["settings"]) -- failures(step)
      :error -> []
    end
  end

  # Two ways, one of which leads on: the other is what the wish may have meant.
  defp turn(id, %{"condition" => %{} = condition}, [_one], _last) when condition != %{},
    do: %{"turn" => %{"pipe" => id}}

  defp turn(_id, %{"on" => on}, pipes, %{"id" => step} = last) when is_binary(on) do
    followed = for pipe <- pipes, do: pipe.data["on"]

    case named(last) do
      [_one, _other] = two -> turned(two -- followed, on in two, step)
      _more_or_fewer -> %{}
    end
  end

  defp turn(_id, _pipe, _pipes, _last), do: %{}

  defp turned([other], true, step), do: %{"turn" => %{"step" => step, "to" => other}}
  defp turned(_none_or_both, _on_one, _step), do: %{}

  # The ways a person named in the step's settings, such as two labels, else those of its type.
  defp named(%{"type" => type} = step) do
    with {:ok, module} <- Plugins.fetch(:step_types, type) do
      case good(step) -- module.info().outcomes do
        [] -> good(step)
        named -> named
      end
    end
  end

  defp name(nil), do: ""
  defp name(part), do: part["name"] || part["id"] || part["key"]

  defp line(part, level, says, more \\ %{}),
    do: Map.merge(%{"part" => part, "level" => level, "says" => says}, more)

  defp cut(lines) when length(lines) <= @most, do: lines

  defp cut(lines) do
    {shown, left} = Enum.split(lines, @most - 1)

    case Enum.count(left, &(&1["level"] == 0 or is_map_key(&1["part"], "step"))) do
      0 ->
        shown

      steps ->
        says =
          said(
            gettext_noop(
              ".input {$count :number}\n.match $count\none {{and 1 more step}}\n* {{and {$count} more steps}}"
            ),
            count: steps
          )

        shown ++ [line(%{}, 0, says)]
    end
  end

  defp said(sentence, bindings), do: plain("default", sentence, bindings)
end
