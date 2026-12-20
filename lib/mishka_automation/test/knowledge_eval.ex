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
  in an `async: false` test, then `run!/2` and `assert_case/3` by the names it ships.
  """

  import ExUnit.Assertions

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalResult, EvalRun, EvalSuite}
  alias MishkaAutomation.Knowledge.Eval

  @doc """
  The Knowledge suite of `site`, made when it has none, reading as `reader` (a person); `opts`
  change its settings (`bar:`, `stops:`, `runs_on:`, `after_notes:`), as the system.
  """
  @spec suite!(map(), map(), keyword()) :: EvalSuite.t()
  def suite!(site, reader, opts \\ []) do
    {:ok, suite} = Eval.suite(site.id)

    suite
    |> Ash.Changeset.for_update(:configure, Map.new(opts),
      tenant: site.id,
      authorize?: false
    )
    |> Ash.Changeset.force_change_attribute(:reader_id, reader.id)
    |> Ash.update!()
    |> Ash.load!(:cases_count, tenant: site.id, authorize?: false)
  end

  @doc """
  A case of `suite` written by hand (`MishkaAutomation.EvalCase :add`), as the system: its
  `question:`, what it `expect:`s (notes, records, or maps of `note_id`, `title`, `slug`...),
  and `memory:`, `within:`, `held:` when given.
  """
  @spec case!(EvalSuite.t(), String.t(), keyword()) :: EvalCase.t()
  def case!(suite, name, opts) do
    EvalCase
    |> Ash.Changeset.for_create(
      :add,
      %{
        suite_id: suite.id,
        name: name,
        input: %{"question" => Keyword.fetch!(opts, :question)},
        expect: opts |> Keyword.fetch!(:expect) |> Enum.map(&expected/1),
        within: Keyword.get(opts, :within, 3),
        held: Keyword.get(opts, :held, false),
        memory_id: opts[:memory] && opts[:memory].id
      },
      tenant: suite.site_id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp expected(%MishkaAutomation.KnowledgeNote{id: id}), do: %{"note_id" => id}
  defp expected(%{record_id: id}) when is_binary(id), do: %{"record_id" => id}
  defp expected(map) when is_map(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  @doc """
  Asks a run of `suite` (`why:`, `:hand` unless named; `space:` the embedding space to try) and
  runs its job now. Answers the run it made, its results loaded.
  """
  @spec run!(EvalSuite.t(), keyword()) :: EvalRun.t()
  def run!(suite, opts \\ []) do
    Eval.ask(suite.site_id, Keyword.get(opts, :why, :hand), opts[:space] && opts[:space].id)
    drain!()
    last_run(suite)
  end

  @doc "Runs every eval job that waits, its scheduled ones too."
  @spec drain!() :: map()
  def drain! do
    Oban.drain_queue(
      queue: :knowledge_eval,
      with_safety: false,
      with_scheduled: true,
      with_recursion: true
    )
  end

  @doc "The newest run of `suite`, done or failed, with its results; nil when it never ran."
  @spec last_run(EvalSuite.t()) :: EvalRun.t() | nil
  def last_run(suite) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.load(:results)
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
  end

  @doc "The results of `run`, by case name."
  @spec results(EvalRun.t()) :: %{String.t() => EvalResult.t()}
  def results(run) do
    run
    |> Ash.load!(:results, tenant: run.site_id, authorize?: false)
    |> Map.fetch!(:results)
    |> Map.new(&{&1.name, &1})
  end

  @doc """
  Asserts the case `name` of `run` gave what `expected` says (`state:`, `rank:`, `passed:`), and
  answers its result.
  """
  @spec assert_case(EvalRun.t(), String.t(), keyword()) :: EvalResult.t()
  def assert_case(run, name, expected) do
    result = Map.get(results(run), name)
    assert result, "the run has no result for #{inspect(name)}"

    for {key, value} <- expected do
      assert Map.fetch!(result, key) == value,
             "#{inspect(name)}: #{key} is #{inspect(Map.fetch!(result, key))}, not #{inspect(value)}"
    end

    result
  end
end
