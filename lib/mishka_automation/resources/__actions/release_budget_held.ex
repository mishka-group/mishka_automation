# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.ReleaseBudgetHeld do
  @moduledoc """
  `MishkaAutomation.Wait`'s `:release_held`: lets go the runs that wait for room in a budget or
  under a provider's cap (`MishkaAutomation.Resources.Fragments.WaitBudget`, #287), the oldest run
  first, as many as there is room for.

  It runs every minute, and at once when a budget is changed or deleted, a provider's limits
  change, or Budget is switched off for a site. The minute is what lets a run go on when nothing
  happened: a new day or month began, or a call in flight cost less than it held.

  For what holds open waits:

    * Budget is off for the site, or what held them is gone or holds nothing any more (a deleted
      budget, a provider with no cap or one that moves to the fallback): they all go;
    * else its room is its cap less what its period spent and what the calls in flight hold, as the
      budget gate counts it. The oldest run's wait goes when the most its call may cost fits, then
      the next in what is left; one that does not fit is passed over and keeps waiting. A call that
      may cost more than a cap that was lowered goes too: no period has room for it, and the gate
      says so.

  It spends nothing and takes no lock: every call it lets go passes the budget gate again, so a cap
  is never passed. A call that finds no room by then waits again at its run's place. At most 50
  waits of a site go in one pass. A run whose job has not parked it yet waits for the next one.

  The items of bots that wait for a budget begin with it (`MishkaAutomation.Bots.Wakes.room/0`), one query
  more.

  One query when nothing waits, whatever the sites; for a site with waits two (its budgets with what
  they spent, its calls in flight), two more when a provider holds some, and one for each budget
  with room.

  ## Telemetry

  `[:mishka_cms, :automation_budget, :released]` (`released_event/0`) for each budget or provider
  that let some go: measurement `:runs` (how many waits), metadata `:site_id`, `:held_by_id` and
  `:why` (`:room`, `:off`, `:gone`).
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.Bots.Wakes
  alias MishkaAutomation.{ModelProvider, Spend, Wait}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Spend.{InFlight, ProviderCap}

  @released [:mishka_cms, :automation_budget, :released]
  @most 50
  @providers 10

  @doc "Attach to it to hear runs go on (see the moduledoc)."
  @spec released_event() :: [atom()]
  def released_event, do: @released

  @doc "Runs it now, once the transaction it is called in commits: a job of its own."
  @spec soon() :: :ok
  def soon do
    AshOban.schedule(Wait, :release_held)
    :ok
  end

  @impl Ash.Resource.Actions.Implementation
  def run(_input, _opts, _context) do
    released =
      open()
      |> Ash.Query.distinct([:site_id, :held_by_id])
      |> Ash.Query.select([:site_id, :held_by_id])
      |> Ash.read!(authorize?: false, page: false)
      |> Enum.group_by(& &1.site_id, & &1.held_by_id)
      |> Enum.sum_by(fn {site_id, ids} -> of_site(site_id, Enum.sort(ids)) end)

    {:ok, released + Wakes.room()}
  end

  defp open do
    Wait
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.filter(state == :open and purpose == :budget)
  end

  defp of_site(site_id, ids) do
    rooms = rooms(site_id, ids, Installed.budget_on?(site_id))

    Enum.reduce(ids, 0, fn id, released ->
      released + of_group(site_id, id, Map.get(rooms, id, :gone), @most - released)
    end)
  end

  defp rooms(_site_id, ids, false), do: Map.new(ids, &{&1, :off})

  defp rooms(site_id, ids, true) do
    holds = InFlight.held(site_id)

    budgets =
      for %{id: id, cap: cap, spent: spent} = budget <- Spend.standing(site_id, ids),
          into: %{},
          do: {id, room(cap, Decimal.add(spent, InFlight.against(holds, budget)))}

    Map.merge(budgets, providers(site_id, ids -- Map.keys(budgets), holds))
  end

  defp providers(_site_id, [], _holds), do: %{}

  defp providers(site_id, ids, holds) do
    ModelProvider
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Enum.filter(&(ProviderCap.cap(&1) && ProviderCap.at_cap(&1) != :fallback))
    |> Enum.chunk_every(@providers)
    |> Enum.flat_map(&ProviderCap.standing(site_id, &1, holds))
    |> Map.new(fn {id, %{provider: provider, spent: spent}} ->
      {id, provider |> ProviderCap.cap() |> room(spent)}
    end)
  end

  defp room(cap, used), do: %{cap: cap, left: Decimal.sub(cap, used)}

  defp of_group(_site_id, _id, _room, 0), do: 0

  defp of_group(site_id, id, room, most) do
    released = site_id |> waits(id, room, most) |> let_go(room)
    told(released, site_id, id, room)
    released
  end

  defp waits(site_id, id, room, most) do
    case Ash.Query.filter(open(), held_by_id == ^id) |> fitting(room) do
      nil ->
        []

      query ->
        query
        |> Ash.Query.filter(
          (is_nil(branch_id) and run.state == :waiting) or
            (not is_nil(branch_id) and branch.state == :waiting)
        )
        |> Ash.Query.sort(run_id: :asc, id: :asc)
        |> Ash.Query.limit(most)
        |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    end
  end

  defp fitting(query, %{cap: cap, left: left}) do
    if Decimal.gt?(left, 0),
      do: Ash.Query.filter(query, held_amount <= ^left or held_amount > ^cap)
  end

  defp fitting(query, _all), do: query

  defp let_go(waits, %{cap: cap, left: left}) do
    waits
    |> Enum.reduce({0, left}, fn %{held_amount: amount} = wait, {released, left} ->
      cond do
        Decimal.gt?(amount, cap) -> {released + release(wait), left}
        Decimal.gt?(amount, left) -> {released, left}
        true -> {released + release(wait), Decimal.sub(left, amount)}
      end
    end)
    |> elem(0)
  end

  defp let_go(waits, _all), do: Enum.sum_by(waits, &release/1)

  # A wait another pass took meanwhile, or whose run was stopped, is not this one's to end.
  defp release(wait) do
    wait
    |> Ash.Changeset.for_update(:release, %{}, tenant: wait.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _released} -> 1
      {:error, %Ash.Error.Invalid{}} -> 0
      {:error, error} -> raise error
    end
  end

  defp told(0, _site_id, _id, _room), do: :ok

  defp told(released, site_id, id, room),
    do:
      :telemetry.execute(@released, %{runs: released}, %{
        site_id: site_id,
        held_by_id: id,
        why: if(is_map(room), do: :room, else: room)
      })
end
