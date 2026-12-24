# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Machines do
  @moduledoc """
  The coding agents on the Control room's live map (#79): `read/2`, the machines of the site with
  what their tasks do now, in one query, and `boxes/1` and `links/1`, which draw them in the column
  Done by.

  The two with the most work are drawn, the rest wait behind a "more" box, and each box opens its
  machine's page. A machine is amber while an agent on it waits for a person, and a workflow with a
  coding step has a line to the machine that does it. The cost is what the agents say of
  themselves, so the box calls it an estimate.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Coding, CodingMachine, CodingTask}
  alias MishkaAutomation.Knowledge.Sources, as: Clock
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Control.Box
  alias MishkaAutomationWeb.Overview.Parts, as: OverviewParts
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @shown 2
  @most 200

  @typedoc "`:off` on a site that switched its coding agents off, nil for a reader who may not see them."
  @type t :: [CodingMachine.t()] | :off | nil

  @doc """
  The machines `user` reads, of their site or of every site, the busiest first, each with
  `working`, `waiting`, `failed_today`, `cost_today` and the `workflows` whose steps it does now in
  its `aggregates`. One query.
  """
  @spec read(map(), DateTime.t()) :: t()
  def read(%{site_id: site_id} = user, now \\ DateTime.utc_now()) do
    cond do
      not AccessPermissions.match?(user, %{}, permissions: CodingMachine.readers()) -> nil
      not Coding.on?(site_id) -> :off
      true -> user |> machines(Clock.day_start(now, RunList.zone(site_id))) |> busiest()
    end
  end

  # A machine and its tasks have the same readers, so the read of the machine answers for both.
  defp machines(user, today) do
    tasks =
      Ash.Query.set_context(CodingTask, %{shared: %{private: %{multitenancy: :bypass_all}}})

    held = Ash.Query.filter(tasks, state in ^CodingTask.held())

    user
    |> listed()
    |> Ash.Query.filter(not is_nil(paired_at))
    |> of_tasks(:working, :count, Ash.Query.filter(held, state != :waiting))
    |> of_tasks(:waiting, :count, Ash.Query.filter(held, state == :waiting))
    |> of_tasks(:failed_today, :count, failed(tasks, today))
    |> of_tasks(:cost_today, :sum, Ash.Query.filter(tasks, last_call_at >= ^today), field: :cost)
    |> of_tasks(:workflows, :list, held, field: :workflow_id, uniq?: true)
    |> Ash.Query.limit(@most)
    |> Ash.read!()
  end

  defp listed(%{site_id: nil} = master),
    do: Ash.Query.for_read(CodingMachine, :master_list, %{}, actor: master)

  defp listed(%{site_id: site_id} = user),
    do: Ash.Query.for_read(CodingMachine, :list, %{}, actor: user, tenant: site_id)

  defp failed(tasks, today),
    do: Ash.Query.filter(tasks, state == :failed and ended_at >= ^today)

  defp of_tasks(query, name, kind, tasks, opts \\ []) do
    Ash.Query.aggregate(
      query,
      name,
      kind,
      :tasks,
      [query: tasks, authorize?: false] ++ opts
    )
  end

  defp busiest(machines) do
    Enum.sort_by(
      machines,
      &{&1.aggregates.working + &1.aggregates.waiting, &1.state == :connected},
      :desc
    )
  end

  @doc "The boxes of `machines`: none on a site that switched its coding agents off."
  @spec boxes(t()) :: [Box.t()]
  def boxes(:off), do: []
  def boxes(nil), do: [none("—", gettext("Not shown for your role"))]
  def boxes([]), do: [none("0", gettext("no machine yet"))]

  def boxes(machines) do
    {shown, left} = Enum.split(machines, @shown)
    Enum.map(shown, &box/1) ++ more(length(left))
  end

  defp none(number, words) do
    %Box{
      id: "mach",
      col: 2,
      grp: gettext("Coding agents"),
      kind: gettext("Machine"),
      name: gettext("Coding agents"),
      n: number,
      sub: words,
      state: :idle,
      note: gettext("The machines that run coding agents for this site."),
      href: Routes.agents_path(),
      opens: gettext("the coding agents")
    }
  end

  defp box(%{aggregates: now} = machine) do
    %Box{
      id: id(machine),
      col: 2,
      grp: gettext("Coding agents"),
      kind: gettext("Machine"),
      name: to_string(machine.name),
      n: OverviewParts.number(now.working + now.waiting),
      sub: sub(machine),
      state: state(machine),
      live: now.working + now.waiting > 0,
      note: gettext("Runs coding agents for the site."),
      rows: [
        {gettext("Tasks at work"), OverviewParts.number(now.working)},
        {gettext("Waiting for a person"), OverviewParts.number(now.waiting)},
        {gettext("Failed today"), OverviewParts.number(now.failed_today)},
        {gettext("Spent today, estimated"), Words.cost(now.cost_today || Decimal.new(0), 0)}
      ],
      href: Routes.machine_path(machine.id),
      opens: gettext("its page")
    }
  end

  defp sub(%{aggregates: %{waiting: waiting}}) when waiting > 0,
    do: gettext("waits for a person")

  defp sub(%{state: :paused}), do: gettext("paused")

  defp sub(%{aggregates: %{working: working}}) when working > 0,
    do: gettext("{$count} at work", count: OverviewParts.number(working))

  defp sub(%{state: :connected}), do: gettext("connected")
  defp sub(_silent), do: gettext("not connected")

  defp state(%{aggregates: %{waiting: waiting}}) when waiting > 0, do: :wait
  defp state(%{state: :paused}), do: :pause
  defp state(%{aggregates: %{working: working}}) when working > 0, do: :run
  defp state(%{state: :connected}), do: :ok
  defp state(_silent), do: :idle

  defp more(0), do: []

  defp more(left) do
    [
      %Box{
        id: "more:machines",
        col: 2,
        grp: gettext("Coding agents"),
        kind: gettext("Machine"),
        name: gettext("+{$count} more", count: left),
        n: "",
        more: true,
        slim: true,
        state: :ok,
        note: gettext("The site's other machines."),
        href: Routes.agents_path(),
        opens: gettext("the coding agents")
      }
    ]
  end

  @doc """
  The lines of the drawn `machines`: from each workflow whose step one does, and to Decisions while
  one waits for a person.
  """
  @spec links(t()) :: [%{a: String.t(), b: String.t(), tone: atom()}]
  def links([_ | _] = machines) do
    machines
    |> Enum.take(@shown)
    |> Enum.flat_map(fn %{aggregates: now} = machine ->
      asks = if now.waiting > 0, do: [%{a: id(machine), b: "decisions", tone: :wait}], else: []
      Enum.map(now.workflows, &%{a: "wf:#{&1}", b: id(machine), tone: :run}) ++ asks
    end)
  end

  def links(_none), do: []

  defp id(machine), do: "mach:" <> machine.id
end
