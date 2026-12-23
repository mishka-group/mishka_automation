# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.CheckCase do
  @moduledoc """
  The contract of a check (`MishkaAutomation.Evals.Grader`, #328) as one `use` line in a
  developer's own suite, with one example of an outcome for each answer it can give:

      defmodule MyShop.Checks.InStockTest do
        use MishkaAutomation.Test.CheckCase,
          check: MyShop.Checks.InStock,
          options: %{least: 2},
          pass: %{products: [%{stock: 3}]},
          fail: %{products: [%{stock: 1}]},
          skipped: %{products: []}
      end

  `pass:` and `fail:` are needed, for a check that cannot do both decides nothing; `no_result:` and
  `skipped:` are tested when given. It holds that:

    * the check names itself, says in one sentence what a good answer has with these options, and has
      a version;
    * its options build from what an example keeps of them, a map with text keys;
    * each outcome gets its answer, a verdict with one sentence a person reads, and evidence that
      can be kept;
    * a check of plain code says the same twice, and changes nothing it is handed;
    * an outcome it does not know, one with no data at all, is never a pass.

  No database is touched. What it needs of a site belongs in a test with
  `MishkaAutomation.Test.Evals`.
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions

  alias MishkaAutomation.Evals.{Example, Grader, Kept, Verdict}

  @answers [:pass, :fail, :no_result, :skipped]

  using opts do
    check = Keyword.fetch!(opts, :check)
    options = Keyword.get(opts, :options, quote(do: %{}))
    outcomes = Keyword.take(opts, @answers)
    _needed = {Keyword.fetch!(outcomes, :pass), Keyword.fetch!(outcomes, :fail)}

    tests =
      for {status, outcome} <- outcomes do
        quote do
          test "#{inspect(unquote(check))} answers #{unquote(status)}" do
            unquote(__MODULE__).check_answer!(
              unquote(check),
              unquote(options),
              unquote(outcome),
              unquote(status)
            )
          end
        end
      end

    quote do
      test "#{inspect(unquote(check))} names itself, its reading and what it asks" do
        unquote(__MODULE__).check_names!(unquote(check), unquote(options))
      end

      test "#{inspect(unquote(check))} never passes an outcome it does not know" do
        unquote(__MODULE__).check_unknown!(unquote(check), unquote(options))
      end

      unquote_splicing(tests)
    end
  end

  @doc false
  def check_names!(check, options) do
    info = check.info()
    built = options!(check, options)
    assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)
    assert String.trim(Grader.expects(check, built)) != "", "expects/1 answers one sentence"
    assert String.trim(Grader.version(check, built)) != "", "a check has a version"
  end

  @doc false
  def check_answer!(check, options, outcome, status) do
    built = options!(check, options)
    first = grade!(check, built, outcome)

    assert first.status == status,
           "#{inspect(check)} answered #{first.status} (#{first.reason}), not #{status}"

    _few_words = Grader.short(check, first)

    if check.__contract_values__().kind == :rule do
      again = grade!(check, built, outcome)

      assert Map.drop(again, [:ms]) == Map.drop(first, [:ms]),
             "a check of plain code says the same twice"
    end
  end

  @doc false
  def check_unknown!(check, options) do
    built = options!(check, options)

    status =
      try do
        grade!(check, built, %{}).status
      rescue
        _broke -> :broke
      end

    assert status != :pass, "#{inspect(check)} passed an outcome with nothing in it"
  end

  defp options!(check, options) do
    assert {:ok, built} = Grader.options(check, Kept.plain(options)),
           "the options build from what an example keeps of them"

    built
  end

  defp grade!(check, options, outcome) do
    example = struct(Example, id: "example", name: "Example", input: %{}, expect: [])
    context = %{example: example, try: 1, site_id: nil, suite_id: nil, run_id: nil}

    answer = check.grade(%{data: Kept.plain(outcome)}, options, context)

    stamp = %{
      check: check.info().key,
      check_version: Grader.version(check, options),
      source: Grader.source(check),
      must: false,
      try: 1,
      ms: 0
    }

    assert {:ok, verdict} = Verdict.stamped(answer, stamp),
           "#{inspect(check)} answered #{inspect(answer)}, not a verdict"

    assert verdict |> Verdict.dump() |> JSON.encode!() |> JSON.decode!() |> Verdict.load() ==
             verdict

    verdict
  end
end
