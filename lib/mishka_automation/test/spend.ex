# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Spend do
  @moduledoc """
  Spend's rows for a test of Automation, or of an extension that spends or reads spend (#257): a
  call kept through the one writer (`usage!/2`, `MishkaAutomation.Spend.record/1`), a month of
  calls (`month!/2`), a budget set as a person sets it (`budget!/2`), the site's spend topic
  (`follow_spend/1`, then `assert_spend/1`), and what a scope spent (`assert_spent/4`).

      import MishkaAutomation.Test.Spend

      follow_spend(site)
      usage!(site, workflow_id: workflow.id, cost: "0.25")
      assert_spend(site)
      assert_spent(site, {:workflow, workflow.id}, :month, "0.25")

  A budget made with an `:actor` is set as that person sets it, their permissions and the
  budget's policy checked; one with none is set as a seed sets it, unchecked.
  """

  import ExUnit.Assertions

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{Spend, Topics, Usage}
  alias MishkaAutomation.Spend.Cut

  @doc """
  Keeps one call of `site` through `MishkaAutomation.Spend.record/1`: a model call with a key of
  its own, unless `attrs` names one. Answers the usage row, or `:duplicate` for a key already
  kept.
  """
  @spec usage!(map(), keyword() | map()) :: Usage.t() | :duplicate
  def usage!(site, attrs \\ []) do
    attrs
    |> Map.new()
    |> Map.put(:site_id, site.id)
    |> Map.put_new_lazy(:key, fn -> "test-#{System.unique_integer([:positive])}" end)
    |> Map.put_new(:kind, :model)
    |> Spend.record()
    |> case do
      {:ok, kept} -> kept
      {:error, error} -> flunk("the call was not kept: " <> Exception.message(error))
    end
  end

  @doc """
  A month of calls of `site`: one a day for each of the `:days` (30 unless given) up to `:until`
  (the site's today unless given), each costing `:cost` dollars (`"1.00"` unless given), with the
  rest of `attrs` as `usage!/2`'s. Answers the days written.
  """
  @spec month!(map(), keyword()) :: [Date.t()]
  def month!(site, attrs \\ []) do
    {days, attrs} = Keyword.pop(attrs, :days, 30)
    {until, attrs} = Keyword.pop_lazy(attrs, :until, fn -> Spend.today(site.id) end)
    {cost, attrs} = Keyword.pop(attrs, :cost, "1.00")

    for back <- (days - 1)..0//-1 do
      day = Date.add(until, -back)
      usage!(site, Keyword.merge(attrs, day: day, cost: cost))
      day
    end
  end

  @doc """
  A budget of `site` (`MishkaAutomation.Budget :set`, `MishkaAutomation.Dev.Generator.budget/1`):
  the site's, $100 a month, unless `opts` names its `scope`, `scope_id`, `period`, `cap`,
  `warn_at`, `at_limit`, `per_run`, `per_loop` or `why`. With an `:actor`, set as that person; a master names the
  site. Answers the budget.
  """
  @spec budget!(map(), keyword()) :: MishkaAutomation.Budget.t()
  def budget!(site, opts \\ []) do
    opts
    |> Keyword.put_new(:tenant, site.id)
    |> Keyword.update(:cap, Decimal.new(100), &Decimal.new("#{&1}"))
    |> Generator.budget()
    |> Generator.generate()
  end

  @doc "Waits until every task that tells of a budget is over: a refused start tells its people in one."
  @spec quiet_tasks() :: :ok
  def quiet_tasks do
    for pid <- Task.Supervisor.children(Cut.tasks()) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, _pid, _why}
    end

    :ok
  end

  @doc "Follows the spend topic of `site` (`MishkaAutomation.Topics.spend/1`) from now on."
  @spec follow_spend(map()) :: :ok
  def follow_spend(site) do
    for topic <- Topics.spend(site.id),
        do: :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    :ok
  end

  @doc """
  Asserts that a usage row of `site` was broadcast on its spend topic (`follow_spend/1` first);
  answers the row.
  """
  @spec assert_spend(map()) :: Usage.t()
  def assert_spend(site) do
    [topic] = Topics.spend(site.id)
    assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: %Usage{} = usage}}
    usage
  end

  @doc """
  Asserts that `scope` of `site` spent `expected` dollars (a number or a string) in `period`
  (`MishkaAutomation.Spend.spent/3`).
  """
  @spec assert_spent(map(), Spend.scope(), Spend.period(), number() | String.t() | Decimal.t()) ::
          Decimal.t()
  def assert_spent(site, scope, period, expected) do
    spent = Spend.spent(site.id, scope, period)
    want = Decimal.new("#{expected}")

    assert Decimal.equal?(spent, want),
           "#{inspect(scope)} spent #{spent} in #{inspect(period)}, not #{want}"

    spent
  end
end
