# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bulk.Words do
  @moduledoc """
  What a person reads about a bulk action over workflows: what it changed, said the same whether the
  page did it at once or a work in the background did (`MishkaAutomation.BulkWork`), how far a work
  is, and what it left as it was.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.BulkWork

  @doc """
  What the action `kind` did to `count` workflows. `params` are its answers: the `"level"` of
  `:lower_level`, the name of the `"project"` of `:move`.
  """
  @spec changed(MishkaAutomation.Bulk.kind(), non_neg_integer(), map()) :: String.t()
  def changed(kind, count, params \\ %{})

  def changed(:run_now, count, _params),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} run started.}}\n* {{{$count} runs started.}}",
        count: count
      )

  def changed(:pause, count, _params),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} workflow is paused.}}\n* {{{$count} workflows are paused.}}",
        count: count
      )

  def changed(:resume, count, _params),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} workflow is on.}}\n* {{{$count} workflows are on.}}",
        count: count
      )

  def changed(:archive, count, _params),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} workflow was archived.}}\n* {{{$count} workflows were archived.}}",
        count: count
      )

  def changed(:unarchive, count, _params),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} workflow is back in the list.}}\n* {{{$count} workflows are back in the list.}}",
        count: count
      )

  def changed(:lower_level, count, %{"level" => level}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow is at level {$level} or lower now.}}\n* {{{$count} workflows are at level {$level} or lower now.}}",
        count: count,
        level: level
      )

  def changed(:move, count, params),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow moved to {$project}.}}\n* {{{$count} workflows moved to {$project}.}}",
        count: count,
        project: params["project"]
      )

  @doc "What `work` did, once it ended, and how many workflows its Undo brought back live."
  @spec done(BulkWork.t()) :: String.t()
  def done(%{done: 0}), do: gettext("Nothing was changed.")

  def done(work),
    do: said([changed(work.kind, work.done, work.params), live_again(work.live_again)])

  defp live_again(count) when is_integer(count) and count > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 is live again, as before.}}\n* {{{$count} are live again, as before.}}",
        count: count
      )

  defp live_again(_none), do: nil

  @doc """
  What `work` left as it was, and what its Undo brought back paused though it was live; nil when
  there is neither.
  """
  @spec left(BulkWork.t()) :: String.t() | nil
  def left(work) do
    case said([stays_paused(work.stays_paused), as_it_was(work.left)]) do
      "" -> nil
      text -> text
    end
  end

  @doc "How many workflows `left/1` speaks of."
  @spec left_count(BulkWork.t()) :: non_neg_integer()
  def left_count(%{left: left, stays_paused: count}) when is_integer(count), do: left + count
  def left_count(%{left: left}), do: left

  defp said(sentences), do: sentences |> Enum.reject(&is_nil/1) |> Enum.join(" ")

  defp stays_paused(count) when is_integer(count) and count > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 stays paused, as it could not go live again.}}\n* {{{$count} stay paused, as they could not go live again.}}",
        count: count
      )

  defp stays_paused(_none), do: nil

  defp as_it_was(0), do: nil

  defp as_it_was(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow was left as it was.}}\n* {{{$count} workflows were left as they were.}}",
        count: count
      )

  @doc "What `work` is doing now."
  @spec doing(BulkWork.t()) :: String.t()
  def doing(%{kind: kind, total: total}), do: doing(kind, total)

  defp doing(:run_now, total), do: gettext("Starting {$count} workflows", count: total)
  defp doing(:pause, total), do: gettext("Pausing {$count} workflows", count: total)
  defp doing(:resume, total), do: gettext("Turning {$count} workflows on", count: total)
  defp doing(:archive, total), do: gettext("Archiving {$count} workflows", count: total)
  defp doing(:unarchive, total), do: gettext("Bringing {$count} workflows back", count: total)

  defp doing(:lower_level, total),
    do: gettext("Lowering the level of {$count} workflows", count: total)

  defp doing(:move, total), do: gettext("Moving {$count} workflows", count: total)

  @doc "How far `work` is."
  @spec so_far(BulkWork.t()) :: String.t()
  def so_far(%{left: 0} = work),
    do: gettext("{$done} of {$total} done.", done: work.done, total: work.total)

  def so_far(work),
    do:
      gettext("{$done} of {$total} done, {$left} left as they were.",
        done: work.done,
        total: work.total,
        left: work.left
      )
end
