# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Beside do
  @moduledoc """
  The answers of the version that is live, for the draft a publish tries (#332): the newest one of each
  example, whichever run gave it, as long as the models were sent the same then as now. A model that was
  changed since leaves none, so the live version is asked again.
  """

  require Ash.Query

  alias MishkaAutomation.{EvalResult, EvalRun, EvalSuite}

  # How many runs back an answer is looked for.
  @back 50

  @typedoc "The newest run found, and the answer of each example with the tries of its run (`run_tries`)."
  @type t :: {String.t() | nil, %{optional(String.t()) => map()}}

  @doc """
  The answers of `suite`'s examples by a version whose models were sent `marks`
  (`c:MishkaAutomation.Evals.Subject.fingerprints/2`). Two reads; with `whole: true` each comes with its
  tries, and `only` names the examples.
  """
  @spec answers(EvalSuite.t(), map() | nil, keyword()) :: t()
  def answers(suite, marks, opts \\ [])
  def answers(_suite, nil, _opts), do: {nil, %{}}

  def answers(suite, marks, opts) do
    case runs(suite, marks) do
      [] -> {nil, %{}}
      [newest | _older] = runs -> {newest.id, results(runs, suite, opts)}
    end
  end

  defp runs(suite, marks) do
    EvalRun
    |> Ash.Query.filter(
      suite_id == ^suite.id and state in [:done, :apart] and
        fragment("?->'steps' = ?", about, ^marks)
    )
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@back)
    |> Ash.Query.select([:id, :tries])
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
  end

  defp results(runs, suite, opts) do
    tries = Map.new(runs, &{&1.id, &1.tries})

    EvalResult
    |> Ash.Query.filter(
      run_id in ^Map.keys(tries) and not is_nil(case_id) and state != :no_result
    )
    |> named(opts[:only])
    |> Ash.Query.deselect(if(opts[:whole], do: [], else: [:tries]))
    |> Ash.Query.distinct(:case_id)
    |> Ash.Query.distinct_sort(inserted_at: :desc)
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
    |> Map.new(&{&1.case_id, Map.put(&1, :run_tries, tries[&1.run_id])})
  end

  defp named(query, nil), do: query
  defp named(query, ids), do: Ash.Query.filter(query, case_id in ^ids)
end
