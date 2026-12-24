# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.StepChecks do
  @moduledoc """
  The checks on the steps of a workflow (#336), as One workflow says them: a row for each step that
  has some (`rows/1`), how many there are in all, how often they passed (`rates/2`), and the line of
  a draft's list about its AI steps (`item/1`). They are those of the version it runs, of the draft
  before the first one.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [unmark: 1]

  require Ash.Query

  alias MishkaAutomation.Engine.StepChecks
  alias MishkaAutomation.Evals.Grader
  alias MishkaAutomation.{Plugins, StepCheck}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Workflow.Page

  @newest 1_000

  @typedoc "The checks of one step: its id and name, each check, and what happens when one fails."
  @type row :: %{
          id: String.t(),
          step: String.t(),
          checks: [%{title: String.t(), note: String.t()}],
          fail: String.t()
        }

  @doc "One row for each step of `workflow` that has checks, in the steps' order."
  @spec rows(map()) :: [row()]
  def rows(workflow) do
    for step <- Page.steps(workflow), [_one | _more] = checks <- [StepChecks.of(step)] do
      %{
        id: step["id"],
        step: step["name"] || step["id"],
        checks: Enum.map(checks, &said(&1, step["id"])),
        fail: fail(checks, Page.step_kind(step["type"]))
      }
    end
  end

  @doc "How many checks the steps of `workflow` have in all."
  @spec count(map()) :: non_neg_integer()
  def count(workflow),
    do: workflow |> Page.steps() |> Enum.sum_by(&length(StepChecks.of(&1)))

  defp said(%{"check" => key} = check, step_id),
    do: %{title: StepChecks.label(check), note: asks(Plugins.fetch(:checks, key), check, step_id)}

  defp asks({:ok, grader}, check, step_id) do
    case Grader.options(grader, Grader.of_step(grader, check["options"] || %{}, step_id)) do
      {:ok, options} -> grader |> Grader.expects(options) |> unmark()
      {:error, _too_little} -> grader.info().summary
    end
  end

  defp asks(:error, _check, _step_id),
    do: gettext("It is not installed now, so the step waits for a person.")

  @doc "What happens when one of `checks` fails on a step of `kind`: each way once."
  @spec fail([map()], atom()) :: String.t()
  def fail(checks, kind),
    do: checks |> Enum.map(&way(&1["when_fails"], kind)) |> Enum.uniq() |> Enum.join(" · ")

  defp way("note", _kind), do: gettext("Only write a finding")
  defp way("ask", _kind), do: gettext("Ask a person")

  defp way(_hold, kind) when kind in [:ai, :agent],
    do: gettext("Ask it to fix that, then ask a person")

  defp way(_hold, _kind), do: gettext("Ask a person")

  @doc """
  How the checks of each step went, by the step's id: of the newest #{@newest} answers of its runs
  outside the sandbox, how many passed and how many did not. One read, as `actor` may read runs.
  """
  @spec rates(map(), map()) :: %{
          String.t() => %{passed: non_neg_integer(), open: non_neg_integer()}
        }
  def rates(workflow, actor) do
    StepCheck
    |> Ash.Query.filter(
      run.workflow_id == ^workflow.id and run.sandbox == false and status != :skipped
    )
    |> Ash.Query.select([:step_id, :status])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@newest)
    |> Ash.read!(actor: actor, tenant: workflow.site_id)
    |> Enum.group_by(& &1.step_id)
    |> Map.new(fn {id, read} ->
      passed = Enum.count(read, &(&1.status == :pass))
      {id, %{passed: passed, open: length(read) - passed}}
    end)
  end

  @doc "The share that passed, a whole percent, or nil before the first answer."
  @spec share(map() | nil) :: 0..100 | nil
  def share(%{passed: passed, open: open}), do: div(passed * 100, passed + open)
  def share(nil), do: nil

  @doc """
  The line "Every AI step has a check" of a draft with an AI step, done once each has one, with a
  link to the first that has none; none without an AI step. It never stops a publish.
  """
  @spec item(map()) :: [map()]
  def item(workflow) do
    ai = for step <- Page.steps(workflow), Page.step_kind(step["type"]) == :ai, do: step
    bare = Enum.find(ai, &(StepChecks.of(&1) == []))

    case ai do
      [] ->
        []

      _some ->
        [
          %{
            key: "checks",
            label: gettext("Every AI step has a check"),
            done: is_nil(bare),
            action: "go",
            href: Routes.builder_path(workflow.id, step: bare["id"]),
            verb: gettext("Add one")
          }
        ]
    end
  end
end
