# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.GroupCap do
  @moduledoc """
  The budget of a group of a workflow ("Budget for the group" on its Group tab): what its steps, and
  those of the groups inside it, may cost in one run, in US dollars.

  The budget gate (`MishkaAutomation.AI.Hooks.BudgetGate`) asks it where it asks the other caps, once
  before each call that costs. A call counts with its worst case, so one that could pass the budget is
  stopped before it reaches the provider; what counts is

    * what the usage rows of the run say of the group (their `groups`), so a retry of a step or of the
      group, a loop's next round and a run that goes on after a wait or a restart count what was spent
      before;
    * and what the group's other calls in flight hold (`MishkaAutomation.Spend.InFlight`), under a lock
      of the run (`lock/2`), so steps side by side and the items of a For each never pass it together.

  A step carries the budgets of the groups it sits in (`group_budgets` of
  `MishkaAutomation.Workflow.Step`, written when the workflow is published), which reach a call as its
  request's `group_budgets`. A call of a step with none asks nothing here: no query more.

  The most one run of the workflow may spend (`max_cost` of its limits, `MishkaAutomation.Workflow.Definition`)
  is held the same way, as the budget of a group that holds every step (`run/1`): the last one each
  step carries, under a key no group can have.

  Empty is no limit. 0 lets nothing that costs run in the group, as 0 does in a person's budget. It is
  a limit of the run, like "At most, for one run" of a budget: no period gives it room, so the call is
  "Stopped" and not "Held", nobody is asked to let it go on, and the step fails without another try. What
  the group does then is its own "If a step fails". A workflow it calls is a run of its own, and a trial
  of an eval suite counts against no budget of the workflow.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{Spend, SpendHold}
  alias MishkaAutomation.Spend.{Gate, InFlight, Page}

  # The mark of the run's own budget among those of its groups: no group's key can be it.
  @run "*"

  @typedoc "A group's budget as a request holds it: the group's key and name, and the dollars a run may spend."
  @type budget :: %{
          required(:group) => String.t(),
          required(:name) => String.t(),
          required(:cap) => number(),
          optional(atom()) => term()
        }

  @typedoc "A group's budget and what the run spent in it, the calls in flight included."
  @type line :: %{budget: budget(), spent: Decimal.t()}

  @doc """
  The budget of a whole run, as a compiled step carries it: `cap` is the workflow's `max_cost`.

      iex> MishkaAutomation.Spend.GroupCap.run(2)
      %{"group" => "*", "name" => "*", "cap" => 2}
  """
  @spec run(number()) :: %{String.t() => String.t() | number()}
  def run(cap), do: %{"group" => @run, "name" => @run, "cap" => cap}

  @doc "Whether `key` is the whole run's mark (`run/1`) and no group's key."
  @spec run?(String.t()) :: boolean()
  def run?(key), do: key == @run

  @doc """
  The keys of the groups of `budgets`, as a usage row and a hold keep them: a request's, or a compiled
  step's own (with text keys).

      iex> MishkaAutomation.Spend.GroupCap.keys([%{group: "write", name: "Write", cap: 0.6}])
      ["write"]
      iex> MishkaAutomation.Spend.GroupCap.keys([%{"group" => "write", "name" => "Write", "cap" => 0.6}])
      ["write"]
      iex> MishkaAutomation.Spend.GroupCap.keys(nil)
      []
  """
  @spec keys([budget() | %{String.t() => String.t() | number()}] | nil) :: [String.t()]
  def keys(nil), do: []
  def keys(budgets), do: Enum.map(budgets, &key/1)

  defp key(%{"group" => key}), do: key
  defp key(%{group: key}), do: key

  @doc """
  The budgets of groups a call of the run `run_id` counts against, after it waited for the run's other
  calls that ask at this moment, until the transaction ends. No query, and none of them, for a call with
  no budget of a group or of no run.
  """
  @spec lock(String.t() | nil, [budget()] | nil) :: [budget()]
  def lock(run_id, budgets) when is_nil(run_id) or budgets in [nil, []], do: []

  def lock(run_id, budgets) do
    AshPostgres.DataLayer.Info.repo(SpendHold, :mutate).query!(
      "SELECT pg_advisory_xact_lock(hashtext($1))",
      ["mishka_automation_group_budget:" <> run_id]
    )

    budgets
  end

  @doc "What the run `run_id` spent in each group of `budgets`, with what `holds` (`InFlight.held/1`) hold in it. One query."
  @spec standing(String.t(), String.t() | nil, [budget()], [SpendHold.t()]) :: [line()]
  def standing(_site_id, _run_id, [], _holds), do: []

  def standing(site_id, run_id, budgets, holds) do
    spent = Spend.spent_by_groups(site_id, run_id, keys(budgets))

    for %{group: key} = budget <- budgets,
        do: %{
          budget: budget,
          spent: Decimal.add(spent[key], InFlight.of_group(holds, run_id, key))
        }
  end

  @doc """
  The budget among `lines` a call that may cost `worst` would pass, the least one; nil when it fits all.

      iex> line = %{budget: %{group: "write", name: "Write", cap: 0.6}, spent: Decimal.new("0.50")}
      iex> MishkaAutomation.Spend.GroupCap.passed([line], Decimal.new("0.10"))
      nil
      iex> MishkaAutomation.Spend.GroupCap.passed([line], Decimal.new("0.11")).group
      "write"
  """
  @spec passed([line()], Decimal.t()) :: budget() | nil
  def passed(lines, worst) do
    lines
    |> Enum.reject(&fits?(&1, worst))
    |> Enum.map(& &1.budget)
    |> Enum.min_by(& &1.cap, fn -> nil end)
  end

  defp fits?(%{budget: budget, spent: spent}, worst),
    do:
      Decimal.lt?(spent, cap(budget)) and
        not Decimal.gt?(Decimal.add(spent, worst), cap(budget))

  @doc ~s(The cap of a group's `budget`, in US dollars.)
  @spec cap(budget()) :: Decimal.t()
  def cap(%{cap: cap}) when is_integer(cap), do: Decimal.new(cap)
  def cap(%{cap: cap}) when is_float(cap), do: Decimal.from_float(cap)

  @doc """
  What a call stopped at the group's `budget` says, and what a person can do; `worst` is what the call
  could cost. One that alone could cost more than the whole budget says so (`Gate.too_big/3`).
  """
  @spec said(budget(), Decimal.t()) :: String.t()
  def said(budget, worst) do
    cap = cap(budget)

    cond do
      Decimal.eq?(cap, 0) ->
        plain(
          "default",
          gettext_noop("Stopped: {$budget} is 0, so nothing that costs may run in it."),
          budget: named(budget)
        )

      Decimal.gt?(worst, cap) ->
        Gate.too_big(named(budget), worst, cap)

      run?(budget.group) ->
        plain(
          "default",
          gettext_noop(
            "Stopped: {$budget} is reached. One run may spend {$cap} at most, and this call could pass that. Raise \"max_cost\" in the workflow's limits, or use a cheaper model."
          ),
          budget: named(budget),
          cap: Page.money(cap)
        )

      true ->
        plain(
          "default",
          gettext_noop(
            "Stopped: {$budget} is reached. One run may spend {$cap} at most in it, and this call could pass that. Raise \"Budget for the group\" on its Group tab, or use a cheaper model."
          ),
          budget: named(budget),
          cap: Page.money(cap)
        )
    end
  end

  @doc ~s|A budget as a sentence names it: "the budget for the group "Write"", or the whole run's.|
  @spec named(budget() | %{String.t() => String.t() | number()}) :: String.t()
  def named(%{"group" => group, "name" => name}), do: named(%{group: group, name: name})

  def named(%{group: @run}),
    do: plain("default", gettext_noop("the budget for one run of this workflow"), [])

  def named(%{name: name}),
    do: plain("default", gettext_noop("the budget for the group \"{$name}\""), name: name)
end
