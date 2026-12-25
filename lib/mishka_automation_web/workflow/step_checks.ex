# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.StepChecks do
  @moduledoc """
  The checks on the steps of a workflow (#336), as One workflow says them: a row for each step that
  has some (`rows/1`), how many there are in all, how often they passed (`rates/2`), and the line of
  a draft's list about its AI steps (`item/1`). They are those of the version it runs, of the draft
  before the first one. A pack a step uses (#337) is one line, with its profile and how many checks
  it has on there; what a site added to a plugin's pack, and the name of a pack a site made, are in
  `packs/1`, which a page reads beside.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [unmark: 1]

  require Ash.Query

  alias MishkaAutomation.Engine.StepChecks
  alias MishkaAutomation.Evals.{Grader, Packs, Profile}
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

  @doc "The packs the steps of `workflow` use as its site has them: one query, none without a pack."
  @spec packs(map()) :: %{String.t() => Packs.t()}
  def packs(workflow) do
    case workflow |> checks() |> Packs.keys() do
      [] -> %{}
      keys -> Packs.fetch(keys, workflow.site_id)
    end
  end

  defp checks(workflow), do: workflow |> Page.steps() |> Enum.flat_map(&StepChecks.of/1)

  @doc """
  One row for each step of `workflow` that has checks, in the steps' order, with its `packs`: those
  its plugins bring until `packs/1` is read.
  """
  @spec rows(map(), %{String.t() => Packs.t()} | nil) :: [row()]
  def rows(workflow, packs \\ nil) do
    packs = packs || workflow |> checks() |> Packs.keys() |> Packs.brought()

    for step <- Page.steps(workflow), [_one | _more] = checks <- [StepChecks.of(step)] do
      %{
        id: step["id"],
        step: step["name"] || step["id"],
        checks: Enum.map(checks, &line(&1, step["id"], packs)),
        fail: checks |> Enum.flat_map(&opened(&1, packs)) |> fail(Page.step_kind(step["type"]))
      }
    end
  end

  @doc "How many checks the steps of `workflow` have in all, a pack's counted one by one."
  @spec count(map()) :: non_neg_integer()
  def count(workflow) do
    checks = checks(workflow)
    packs = checks |> Packs.keys() |> Packs.brought()
    Enum.sum_by(checks, &length(opened(&1, packs)))
  end

  # The checks of a line: a pack's that are on in its profile, or the line itself.
  defp opened(line, packs) do
    with {key, profile} <- Packs.named(line), %{checks: checks} <- packs[key] do
      for check <- checks, Packs.on?(check, profile), do: %{"when_fails" => check.when_fails}
    else
      _own -> [line]
    end
  end

  defp line(line, step_id, packs) do
    case Packs.named(line) do
      nil -> said(line, step_id)
      {key, profile} -> packed(packs[key], profile, length(opened(line, packs)))
    end
  end

  defp packed(nil, _profile, _count),
    do: %{title: gettext("A pack of checks"), note: gettext("Made on this site.")}

  defp packed(%{off: %{}} = pack, _profile, _count),
    do: %{title: pack.name, note: gettext("This pack is off, so none of it is read.")}

  defp packed(pack, profile, count) do
    name = Enum.find(Profile.names(), &(to_string(&1) == profile))

    %{
      title: pack.name,
      note:
        gettext(
          ".input {$count :number}\n.match $count\none {{{$profile} · 1 check}}\n* {{{$profile} · {$count} checks}}",
          profile: Profile.label(name),
          count: count
        )
    }
  end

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

  @doc """
  How the checks of `workflow` answered in its runs of the last 30 days outside the sandbox: one
  aggregate, as `actor` may read runs, none for a workflow without a check.
  """
  @spec month(map(), map()) :: %{
          asked: non_neg_integer(),
          failed: non_neg_integer(),
          unknown: non_neg_integer()
        }
  def month(workflow, actor) do
    case checks(workflow) do
      [] -> %{asked: 0, failed: 0, unknown: 0}
      _some -> StepCheck.answered(since(workflow), actor: actor, tenant: workflow.site_id)
    end
  end

  defp since(workflow),
    do:
      Ash.Query.filter(StepCheck, run.workflow_id == ^workflow.id and inserted_at > ago(30, :day))

  @doc "The share that passed, a whole percent, or nil before the first answer."
  @spec share(map() | nil) :: 0..100 | nil
  def share(%{passed: passed, open: open}), do: div(passed * 100, passed + open)
  def share(nil), do: nil

  @doc """
  The line "Every AI step has a check" of a draft with an AI step, done once each has one, with a
  link to the Checks of the first that has none; none without an AI step. It never stops a publish.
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
            href: Routes.builder_path(workflow.id, step: bare["id"], chip: "checks"),
            verb: gettext("Add one")
          }
        ]
    end
  end
end
