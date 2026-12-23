# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeEval do
  @moduledoc """
  Knowledge's eval suite in a test of Automation, or of an extension that ships cases for its
  linked source on `"knowledge:eval:cases"` (`MishkaAutomation.Knowledge.Eval`): the site's suite
  read as a person (`suite!/2`), a case written by hand (`case!/3`), a run asked and run at once
  (`run!/2`), and what it gave (`results/1`, `assert_case/3`).

      import MishkaAutomation.Test.Knowledge
      import MishkaAutomation.Test.KnowledgeEval

      note = note!(memory, title: "Refund policy", text: "Refunds take 14 days.")
      index!(site)
      suite = suite!(site, reader)
      case!(suite, "refunds", question: "how long do refunds take", expect: [note])
      run = run!(suite)
      assert run.passing == 1
      assert_case(run, "refunds", rank: 1)

  An extension proves its plugin's cases the same way: `plug_in("knowledge:eval:cases", MyCases)`
  in an `async: false` test, then `run!/2` and `assert_case/3` by the names it ships. It is
  `MishkaAutomation.Test.Evals` in Knowledge's words.
  """

  alias MishkaAutomation.{EvalCase, EvalResult, EvalRun, EvalSuite, KnowledgeNote}
  alias MishkaAutomation.Knowledge.Eval
  alias MishkaAutomation.Test.Evals

  @check "knowledge.found_within"

  @doc """
  The Knowledge suite of `site`, made when it has none, reading as `reader` (a person); `opts`
  change its settings (`bar:`, `stops:`, `runs_on:`, `after_changes:`), as the system.
  """
  @spec suite!(map(), map(), keyword()) :: EvalSuite.t()
  def suite!(site, reader, opts \\ []),
    do: Evals.suite!(site, Eval.subject(), [{:reader, reader} | opts])

  @doc """
  A case of `suite` written by hand (`MishkaAutomation.EvalCase :add`), as the system: its
  `question:`, what it `expect:`s (notes, records, or maps of `note_id`, `title`, `slug`...),
  and `memory:`, `within:`, `held:` when given.
  """
  @spec case!(EvalSuite.t(), String.t(), keyword()) :: EvalCase.t()
  def case!(suite, name, opts) do
    named = opts |> Keyword.fetch!(:expect) |> Enum.map(&expected/1)

    Evals.example!(suite, name,
      input: %{
        "question" => Keyword.fetch!(opts, :question),
        "memory_id" => opts[:memory] && opts[:memory].id
      },
      expect: [{@check, %{any_of: named, within: Keyword.get(opts, :within, 3)}}],
      held: Keyword.get(opts, :held, false)
    )
  end

  defp expected(%KnowledgeNote{id: id}), do: %{"note_id" => id}
  defp expected(%{record_id: id}) when is_binary(id), do: %{"record_id" => id}
  defp expected(map) when is_map(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  @doc """
  Asks a run of `suite` (`why:`, `"hand"` unless named; `space:` the embedding space to try) and
  runs its job now. Answers the run it made, its results loaded.
  """
  @spec run!(EvalSuite.t(), keyword()) :: EvalRun.t()
  def run!(suite, opts \\ []) do
    Evals.run!(suite,
      why: Keyword.get(opts, :why, "hand"),
      for: opts[:space] && %{"space_id" => opts[:space].id}
    )
  end

  defdelegate drain!(), to: Evals
  defdelegate last_run(suite), to: Evals
  defdelegate results(run), to: Evals

  @doc "How high the right notes came in `run`, the numbers of `MishkaAutomation.Knowledge.Eval.Ranks`."
  @spec ranks(EvalRun.t()) :: map()
  def ranks(run), do: run.report["knowledge.ranks"] || %{}

  @doc """
  Asserts the case `name` of `run` gave what `expected` says, and answers its result: `state:`,
  `change:` and `passed:`, and where its note came: `rank:`, `words_rank:` (by words alone) and
  `top:` (the titles above it, or those that came instead).
  """
  @spec assert_case(EvalRun.t(), String.t(), keyword()) :: EvalResult.t()
  def assert_case(run, name, expected) do
    {found, rest} = Keyword.split(expected, [:rank, :words_rank, :top])
    result = Evals.assert_example(run, name, rest)

    Evals.assert_example(run, name,
      evidence: Map.new(found, fn {key, value} -> {evidence(key), value} end)
    )

    result
  end

  defp evidence(:top), do: :above
  defp evidence(key), do: key
end
