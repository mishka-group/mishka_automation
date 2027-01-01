# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Proof do
  @moduledoc """
  The eval suite of one workflow as its own page shows it (#330): the counts on the Overview's Proof
  card, the cases on the Checks and evals tab, and the line of a draft's list. A workflow with no AI
  step has none.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Evals.Why

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalRun, EvalSuite, Workflow}
  alias MishkaAutomation.Evals.Provide
  alias MishkaAutomation.Workflow.Readable
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Routes

  @shown 12

  @doc """
  The suite of `workflow` as `actor` may read it, with its counts, the run that runs now and the last
  one that finished; nil when it has none. One that holds an AI step and has no suite yet gets it
  first (`MishkaAutomation.Evals.Provide`).
  """
  @spec suite(Workflow.t(), map()) :: EvalSuite.t() | nil
  def suite(workflow, actor) do
    case fetch_suite(workflow, actor) do
      {:ok, suite} -> suite
      {:error, error} -> raise error
    end
  end

  @doc "As `suite/2`, `{:error, error}` when it cannot be read: a page with more on it opens without it."
  @spec fetch_suite(Workflow.t(), map()) :: {:ok, EvalSuite.t() | nil} | {:error, Ash.Error.t()}
  def fetch_suite(workflow, actor) do
    case asks_model?(workflow) do
      true ->
        with {:ok, nil} <- read(workflow, actor) do
          Provide.missing(workflow.site_id)
          read(workflow, actor)
        end

      false ->
        {:ok, nil}
    end
  end

  defp read(workflow, actor) do
    EvalSuite
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.load([:cases_count, :current_run, :last_run, :alone_run, :rests?])
    |> Ash.Query.limit(1)
    |> Ash.read_one(actor: actor, tenant: workflow.site_id)
  end

  @doc "Whether a step of its draft gives a workflow a suite: one with a model, for the core's subject."
  @spec asks_model?(Workflow.t()) :: boolean()
  def asks_model?(workflow) do
    types = Provide.step_types()
    Enum.any?(Readable.of(workflow)["steps"] || [], &(&1["type"] in types))
  end

  @doc "The first #{@shown} examples of `suite`, each with its newest result, the oldest first."
  @spec cases(EvalSuite.t() | nil, map()) :: [EvalCase.t()]
  def cases(nil, _actor), do: []

  def cases(suite, actor) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id and is_nil(wrong_at))
    |> Ash.Query.select([:id, :name, :inserted_at])
    |> Ash.Query.load(
      last_result: Ash.Query.select(MishkaAutomation.EvalResult, [:state, :run_id])
    )
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.limit(@shown)
    |> Ash.read!(actor: actor, tenant: suite.site_id)
  end

  @doc "How `kase` of `suite` stands: its mark (`pass`, `fail`, `unsteady`, `running` or nil) and its word."
  @spec stands(EvalSuite.t(), EvalCase.t()) :: {String.t() | nil, String.t()}
  def stands(%{current_run: %EvalRun{id: id, why: why}}, %{last_result: result})
      when why != "case" and not is_aside(why) and (is_nil(result) or result.run_id != id),
      do: {"running", gettext("running")}

  def stands(_suite, %{last_result: nil}), do: {nil, gettext("not run yet")}
  def stands(_suite, %{last_result: %{state: :pass}}), do: {"pass", gettext("passed")}
  def stands(_suite, %{last_result: %{state: :unsteady}}), do: {"unsteady", gettext("unsteady")}
  def stands(_suite, %{last_result: %{state: :no_result}}), do: {nil, gettext("no result")}
  def stands(_suite, _failed), do: {"fail", gettext("failed")}

  @doc ~s(What its last run says, in the Proof card's few words: "4 of 5", "not run", "none".)
  @spec short(EvalSuite.t() | nil) :: String.t()
  def short(nil), do: gettext("none")
  def short(%{cases_count: 0}), do: gettext("no case yet")
  def short(%{last_run: %EvalRun{cases: cases, no_result: cases}}), do: gettext("no result")

  def short(%{last_run: %EvalRun{} = run}),
    do: gettext("{$passed} of {$total}", passed: run.passing, total: run.cases - run.no_result)

  def short(_not_run), do: gettext("not run yet")

  @doc "The tone of its last run: `:mute` before the first."
  @spec tone(EvalSuite.t() | nil) :: :ok | :warn | :mute
  def tone(%{cases_count: 0}), do: :mute
  def tone(%{last_run: %EvalRun{} = run}), do: Words.tone(run)
  def tone(_none), do: :mute

  @doc "The line under \"Its eval suite\": how many cases pass and when it last ran."
  @spec line(EvalSuite.t() | nil, String.t()) :: String.t()
  def line(nil, _when), do: gettext("Proof that its AI parts still work.")

  def line(%{cases_count: 0}, _when),
    do:
      gettext("No case yet. Open the suite and add a few: an input, and what a good answer has.")

  def line(%{last_run: %EvalRun{} = run} = suite, ago) do
    [
      gettext("{$result}. Last run: {$when}.", result: Words.result(run), when: ago)
      | List.wrap(Words.alone(suite))
    ]
    |> Enum.join(" ")
  end

  def line(%{cases_count: count}, _when),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 case, not run yet.}}\n* {{{$count} cases, not run yet.}}",
        count: count
      )

  @doc """
  The line of a draft's list for its eval cases: add the first one, or run them once. Nothing for a
  workflow with no AI step. It never stops a publish.
  """
  @spec to_do(EvalSuite.t() | nil) :: [map()]
  def to_do(nil), do: []

  def to_do(%{cases_count: count} = suite) do
    [
      %{
        key: "evals",
        label:
          if(count == 0,
            do: gettext("Add an eval case for its AI steps"),
            else:
              gettext(
                ".input {$count :number}\n.match $count\none {{Run its eval case once}}\n* {{Run its {$count} eval cases once}}",
                count: count
              )
          ),
        done: is_struct(suite.last_run, EvalRun),
        action: "go",
        href: Routes.eval_suite_path(suite.id),
        verb: gettext("Open the suite")
      }
    ]
  end
end
