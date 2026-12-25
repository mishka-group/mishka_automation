# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Proposals do
  @moduledoc """
  A check for each kind of problem a person named while reading runs (#331).

  A rule is proposed only when the runs themselves show it: a value every run with the problem has too
  long, too short or not at all, and every good run does not. A run whose step wrote nothing because it never
  ran, or was refused before it did, shows nothing: no rule is read from it. Words are never guessed at, so it reads any
  language. For a length the bound is the longest (or the shortest) a good run had. What no rule shows is
  offered as a rule in the person's own words, which a judge reads
  (`MishkaAutomation.AI.Evals.Written`).

  `of/1` is the kinds with no check yet, `take/3` adds one to every example the suite made from a run, or
  notes that the person wants none.
  """

  require Ash.Query

  alias MishkaAutomation.{EvalCandidate, EvalCase, EvalSuite}
  alias MishkaAutomation.Evals.{Grader, OfRun, Provide}
  alias MishkaAutomation.Plugins

  @read 50
  @most 3

  @typedoc "One kind of problem: its words, how many runs had it, and the checks that would catch it."
  @type t :: %{problem: String.t(), runs: pos_integer(), checks: [map()]}

  @doc "The kinds of problem of `suite` with no check yet, the most frequent first. Two reads of its candidates and their runs."
  @spec of(EvalSuite.t()) :: [t()]
  def of(suite) do
    case marked(suite, :not_good) |> Enum.reject(& &1.checked) do
      [] -> []
      bad -> proposed(bad, marked(suite, :good))
    end
  end

  @doc "Whether `suite` has a kind of problem with no check yet. One read."
  @spec any?(EvalSuite.t()) :: boolean()
  def any?(suite) do
    EvalCandidate
    |> Ash.Query.filter(suite_id == ^suite.id and state == :not_good and not checked)
    |> Ash.exists?(tenant: suite.site_id, authorize?: false)
  end

  defp proposed(bad, good) do
    seen = OfRun.many(bad ++ good)
    fine = for candidate <- good, do: seen[candidate.id]

    bad
    |> Enum.group_by(& &1.problem, &seen[&1.id])
    |> Enum.map(fn {problem, wrong} ->
      %{problem: problem, runs: length(wrong), checks: checks(wrong, fine)}
    end)
    |> Enum.sort_by(&{-&1.runs, &1.problem})
  end

  defp marked(suite, state) do
    EvalCandidate
    |> Ash.Query.filter(suite_id == ^suite.id and state == ^state)
    |> Ash.Query.sort(marked_at: :desc)
    |> Ash.Query.limit(@read)
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
  end

  @doc """
  The checks that tell the outcomes `wrong` from the outcomes `fine`, as a case's `expect` keeps them:
  nothing without a good one to compare with.

      iex> out = &%{"steps" => %{"write" => %{"type" => "ai.extract", "output" => %{"title" => &1}}}}
      iex> [check] =
      ...>   MishkaAutomation.Evals.Proposals.checks([out.("A title that goes on and on")], [out.("Short")])
      iex> {check["check"], check["options"]}
      {"rule.length", %{"path" => "steps.write.output.title", "unit" => "letters", "most" => 5}}
      iex> MishkaAutomation.Evals.Proposals.checks([%{"steps" => %{}}], [out.("Short")])
      []
      iex> MishkaAutomation.Evals.Proposals.checks([out.("Short")], [])
      []
  """
  @spec checks([map()], [map()]) :: [map()]
  def checks(_wrong, []), do: []

  def checks(wrong, fine) do
    fine
    |> fields(Provide.step_types())
    |> Enum.flat_map(fn {id, field} ->
      wrong
      |> Enum.map(&value(&1, id, field))
      |> apart(Enum.map(fine, &value(&1, id, field)), "steps.#{id}.output.#{field}")
      |> List.wrap()
    end)
    |> Enum.sort_by(&(-&1.gap))
    |> Enum.take(@most)
    |> Enum.map(&%{"check" => &1.check, "options" => &1.options, "must" => true})
  end

  defp fields(outcomes, types) do
    for %{"steps" => steps} <- outcomes,
        {id, %{"type" => type, "output" => %{}} = step} <- Enum.sort(steps),
        type in types,
        {field, value} <- step |> OfRun.wrote() |> Enum.sort(),
        is_binary(value) or is_list(value),
        uniq: true,
        do: {id, field}
  end

  # `:none` while the step did not end, so nothing can be said of what it wrote.
  defp value(outcome, id, field) do
    case outcome["steps"][id] do
      %{"output" => output} when is_map(output) and output != %{} -> output[field]
      _not_run -> :none
    end
  end

  # `gap` says how far apart the two are, as a share of the bound: the clearest rule is offered first.
  defp apart(wrong, fine, path) do
    if :none in wrong or :none in fine, do: nil, else: bounded(wrong, fine, path)
  end

  defp bounded(wrong, fine, path) do
    {bad, good} = {Enum.map(wrong, &long/1), Enum.map(fine, &long/1)}

    cond do
      Enum.any?(fine, &empty?/1) -> nil
      Enum.all?(wrong, &empty?/1) -> needed(path)
      Enum.any?(wrong, &empty?/1) -> nil
      Enum.min(bad) > Enum.max(good) -> bound(path, "most", Enum.max(good), Enum.min(bad))
      Enum.max(bad) < Enum.min(good) -> bound(path, "least", Enum.min(good), Enum.max(bad))
      true -> nil
    end
  end

  defp needed(path),
    do: %{check: "rule.value", options: %{"path" => path, "op" => "not_empty"}, gap: 1.0}

  defp bound(path, bound, good, bad),
    do: %{
      check: "rule.length",
      options: %{"path" => path, "unit" => "letters", bound => good},
      gap: abs(bad - good) / max(bad, good)
    }

  defp empty?(value),
    do: value in [nil, [], ""] or (is_binary(value) and String.trim(value) == "")

  defp long(value) when is_binary(value), do: String.length(value)
  defp long(value) when is_list(value), do: length(value)
  defp long(_none), do: 0

  @doc "The checks of the suite's other examples the outcome `data` passes, each once: what \"Good\" may tick."
  @spec passed(EvalSuite.t(), map()) :: [map()]
  def passed(suite, data) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.Query.select([:expect])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@read)
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
    |> Enum.flat_map(& &1.expect)
    |> Enum.uniq_by(&{&1["check"], &1["options"]})
    |> Enum.filter(&passes?(&1, data, suite))
  end

  defp passes?(expected, data, suite) do
    with {:ok, grader} <- Plugins.fetch(:checks, expected["check"]),
         %{kind: :rule} <- Plugins.values(grader),
         {:ok, options} <- Grader.options(grader, expected["options"]) do
      grader.grade(%{data: data}, options, %{site_id: suite.site_id}).status == :pass
    else
      _none -> false
    end
  end

  @doc """
  Adds `check` to every example `suite` made of a run that has it not yet, and notes that the kind
  `problem` is seen to; with nil it only notes that. One read, one update an example, and one of the
  candidates.
  """
  @spec take(EvalSuite.t(), String.t(), map() | nil) :: :ok
  def take(suite, problem, check) do
    opts = [tenant: suite.site_id, authorize?: false]
    if check, do: added(suite, check, opts)

    %Ash.BulkResult{status: :success} =
      EvalCandidate
      |> Ash.Query.filter(suite_id == ^suite.id and state == :not_good and problem == ^problem)
      |> Ash.bulk_update(
        :checked,
        %{},
        opts ++ [strategy: :atomic, notify?: true, return_errors?: true]
      )

    :ok
  end

  defp added(suite, check, opts) do
    cases =
      EvalCase
      |> Ash.Query.filter(suite_id == ^suite.id and origin == :run)
      |> Ash.read!(opts)

    for %{expect: expect} = kase <- cases, not held?(expect, check) do
      kase
      |> Ash.Changeset.for_update(:expect_more, %{expect: expect ++ [check]}, opts)
      |> Ash.update!()
    end
  end

  defp held?(expect, check),
    do: Enum.any?(expect, &(&1["check"] == check["check"] and &1["options"] == check["options"]))
end
