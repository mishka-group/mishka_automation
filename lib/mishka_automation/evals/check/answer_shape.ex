# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.AnswerShape do
  @moduledoc """
  The rule "The answer has the shape of its good ones" (`rule.answer_shape`, #345): what the step
  `step` was answered by an outside service has the fields a person called good
  (`MishkaAutomation.Evals.AnswerShape`), each of its kind and none newly empty. It fails with every
  place it found, by its path; a new field passes and is named. An answer that never came (an outage, a
  refused call) fails the step before any check reads it, so this says nothing about it.

  It checks that the fields are there and of the right kind. It cannot tell a weight from a price.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.answer_shape",
    label: "The answer has the shape of its good ones",
    summary: "Every field a good answer had is there, of the same kind, and not newly empty.",
    runs_on: [:step],
    settings: MishkaAutomation.Evals.Check.AnswerShape.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.ChangedAnswers
  alias MishkaAutomation.Evals.{AnswerShape, Verdict}
  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Shapes

  @told 20

  @impl true
  def grade(%{data: data}, %{step: id, shape: shape}, context) do
    shape = Shapes.to_data(shape)

    case {get_in(data, ["steps", id]), AnswerShape.any?(shape)} do
      {nil, _any?} -> Read.missing(data, "steps." <> id)
      {_step, false} -> Verdict.skipped(gettext("No good answer is remembered yet."))
      {step, true} -> compared(shape, AnswerShape.answer(step["output"]), context)
    end
  end

  # A change is asked about once for the runs that wait for it (`ChangedAnswers`).
  @impl true
  def held(step, %{evidence: %{"mark" => mark}}, context),
    do: ChangedAnswers.held(step, mark, context)

  @impl true
  def answered(step, how, context), do: ChangedAnswers.answered(step, how, context)

  defp compared(shape, answer, context) do
    case AnswerShape.differences(shape, answer) do
      %{differences: [], new: []} ->
        Verdict.pass(gettext("It has every field of its good answers."))

      %{differences: [], new: new} ->
        Verdict.pass(
          gettext("It has every field of its good answers, and new ones: {$fields}.",
            fields: new |> Enum.take(@told) |> Enum.join(", ")
          ),
          evidence: %{new: Enum.take(new, @told)}
        )

      %{differences: found} ->
        changed(found, ChangedAnswers.mark(found), shape, context)
    end
  end

  defp changed(found, mark, shape, context) do
    case ChangedAnswers.let_through?(shape, mark, context) do
      true ->
        Verdict.pass(
          gettext(
            "The answer changed, and a person let this change through for the runs that waited."
          )
        )

      false ->
        Verdict.fail(
          gettext(
            ".input {$count :number}\n.match $count\none {{The answer changed at 1 field. A yes lets this change through for the runs of this workflow that wait already. Any other change asks again.}}\n* {{The answer changed at {$count} fields. A yes lets this change through for the runs of this workflow that wait already. Any other change asks again.}}",
            count: length(found)
          ),
          evidence: %{problems: found |> Enum.take(@told) |> Enum.map(&problem/1), mark: mark},
          measure: length(found)
        )
    end
  end

  defp problem(found), do: %{where: whole(found.path), said: said(found)}

  defp whole(""), do: gettext("The whole answer")
  defp whole(path), do: path

  @doc "One difference (`MishkaAutomation.Evals.AnswerShape.differences/2`) in words."
  @spec said(AnswerShape.difference()) :: String.t()
  def said(%{what: :missing, of: {all, all}}),
    do: gettext("it is missing, and every good answer had it")

  def said(%{what: :missing, of: {count, all}}),
    do:
      gettext("it is missing in {$count} of {$all}, and every good answer had it",
        count: count,
        all: all
      )

  def said(%{what: :kind, was: was, now: now}),
    do: gettext("it is now {$now}, and it was {$was}", now: kinds(now), was: kinds(was))

  def said(%{what: :empty}), do: gettext("it is empty, and it never was in a good answer")

  @doc "The kinds of a field in words."
  @spec kinds([String.t()]) :: String.t()
  def kinds([]), do: gettext("always empty")
  def kinds(kinds), do: Enum.map_join(kinds, gettext(" or "), &kind/1)

  defp kind("text"), do: gettext("a text")
  defp kind("number"), do: gettext("a number")
  defp kind("yes or no"), do: gettext("yes or no")
  defp kind("list"), do: gettext("a list")
  defp kind(_fields), do: gettext("a group of fields")

  @impl true
  def expects(%{shape: shape}) do
    case AnswerShape.any?(Shapes.to_data(shape)) do
      true -> gettext("The answer has every field of its good answers, each of its kind.")
      false -> gettext("No good answer is remembered yet, so it lets everything through.")
    end
  end
end

defmodule MishkaAutomation.Evals.Check.AnswerShape.Options do
  @moduledoc """
  The options of `MishkaAutomation.Evals.Check.AnswerShape`: the `step`, by its key, and the `shape` of
  its good answers as `MishkaAutomation.Evals.AnswerShape` writes it.
  """
  use GuardedStruct

  guardedstruct do
    field :step, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=120)"

    field :shape, map(),
      default: %{},
      derives: "validate(map)",
      doc: "The fields of the good answers: remembered in the Builder, never typed."
  end
end
