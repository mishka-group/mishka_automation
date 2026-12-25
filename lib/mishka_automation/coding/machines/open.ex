# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Open do
  @moduledoc """
  When a machine may work, and how long a step waits for one that is off
  (`MishkaAutomation.CodingMachine` `hours`, `wait_hours` and `when_off`).

  The hours are the site's, in its time zone. A machine is off when it is paused, has not called for
  a while, or is outside its hours. How long a step waits for its task:

    * **the step's own hours**, when its author gave some;
    * else **the machine's**, from the moment the task was ready. The time a machine is outside its hours
      is not held against the step: hours that begin or end there begin when the machine opens again.
      With 0 it waits for no machine that is off;
    * a machine that is on and busy is waited for as long as the site says, when that is longer.

  A task any machine may take waits as long as the most patient one that may take it, and what comes
  then (`model?/1`) is that one's word. With no such machine the site's hours count.
  """

  require Ash.Query

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.{CodingMachine, CodingTask}
  alias MishkaAutomation.Triggers.Defaults

  @hours %{day: {8, 18}, night: {20, 6}}

  @doc """
  Whether `machine` may work at `now`, by its hours alone.

      iex> alias MishkaAutomation.Coding.Machines.Open
      iex> Enum.map([19, 20, 23, 0, 5, 6], &Open.in_hours?(:night, &1))
      [false, true, true, true, true, false]
      iex> Enum.map([7, 8, 17, 18], &Open.in_hours?(:day, &1))
      [false, true, true, false]
  """
  @spec in_hours?(atom(), 0..23) :: boolean()
  def in_hours?(hours, hour) do
    case @hours do
      %{^hours => {from, to}} when from < to -> hour >= from and hour < to
      %{^hours => {from, to}} -> hour >= from or hour < to
      _any -> true
    end
  end

  @doc "Whether `machine` may work at `now` on the clock of its site."
  @spec now?(CodingMachine.t(), DateTime.t()) :: boolean()
  def now?(machine, now \\ DateTime.utc_now()),
    do: in_hours?(machine.hours, local(now, machine.site_id).hour)

  @doc "When `machine` may work from `now` on: `now` itself inside its hours, else when they begin."
  @spec opens(CodingMachine.t(), DateTime.t()) :: DateTime.t()
  def opens(machine, now \\ DateTime.utc_now()) do
    local = local(now, machine.site_id)

    case in_hours?(machine.hours, local.hour) do
      true ->
        now

      false ->
        {from, _to} = @hours[machine.hours]
        day = local |> DateTime.to_date() |> Date.add(if(local.hour < from, do: 0, else: 1))
        day |> starts(Time.new!(from, 0, 0), local.time_zone) |> DateTime.shift_zone!("Etc/UTC")
    end
  end

  # A clock that is put forward over the hour opens right after it, one put back at the first of the two.
  defp starts(day, time, zone) do
    case DateTime.new(day, time, zone) do
      {:ok, at} -> at
      {:ambiguous, first, _second} -> first
      {:gap, _before, just_after} -> just_after
    end
  end

  defp local(at, site_id) do
    case DateTime.shift_zone(at, Defaults.get("timezone", site_id)) do
      {:ok, local} -> local
      {:error, _unknown} -> at
    end
  end

  @doc "Until when the step of the ready `task` waits, `own` the hours its author gave. One query without them."
  @spec ends(CodingTask.t(), pos_integer() | nil, DateTime.t()) :: DateTime.t()
  def ends(task, own, now \\ DateTime.utc_now())

  def ends(task, own, _now) when is_integer(own), do: DateTime.add(ready_at(task), own, :hour)

  def ends(task, nil, now) do
    {at, _machine} = patient(task, now)
    at
  end

  @doc "Whether the site's model may do the work no machine took, by the word of the machine it waited for. One query."
  @spec model?(CodingTask.t(), DateTime.t()) :: boolean()
  def model?(task, now \\ DateTime.utc_now()) do
    case patient(task, now) do
      {_at, %{when_off: :stop}} -> false
      _api_or_no_machine -> true
    end
  end

  @doc """
  Of the ready `tasks` of one site, those no machine may take before it opens, by their ids: when the
  first one opens, and which it is. One query, none for no tasks.
  """
  @spec closed([CodingTask.t()], DateTime.t()) :: %{
          String.t() => {DateTime.t(), CodingMachine.t()}
        }
  def closed(tasks, now \\ DateTime.utc_now())
  def closed([], _now), do: %{}

  def closed([%{site_id: site_id} | _more] = tasks, now) do
    all = machines(site_id)

    for task <- tasks,
        [_one | _more] = machines <- [Enum.filter(all, &may?(&1, task))],
        not Enum.any?(machines, &now?(&1, now)),
        into: %{} do
      {task.id,
       machines |> Enum.map(&{opens(&1, now), &1}) |> Enum.min_by(&elem(&1, 0), DateTime)}
    end
  end

  @doc """
  The names of the machines that may take the ready `task`, when every one of them is paused; none
  when one of them is not, or there is none. One query.
  """
  @spec paused(CodingTask.t()) :: [String.t()]
  def paused(task) do
    able = task.site_id |> machines() |> Enum.filter(&may?(&1, task))

    case Enum.all?(able, &(&1.state == :paused)) do
      true -> Enum.map(able, & &1.name)
      false -> []
    end
  end

  # The machine that waits longest, and until when.
  defp patient(task, now) do
    site = max(Coding.settings(task.site_id).wait, 1)
    since = ready_at(task)

    task.site_id
    |> machines()
    |> Enum.filter(&may?(&1, task))
    |> Enum.map(&{until(&1, since, now, site), &1})
    |> Enum.max_by(&elem(&1, 0), DateTime, fn -> {DateTime.add(since, site, :hour), nil} end)
  end

  defp until(%{wait_hours: hours} = machine, since, now, site) do
    case {on?(machine, now), hours} do
      {true, hours} -> waited(machine, since, max(hours, site))
      {false, 0} -> since
      {false, hours} -> waited(machine, since, hours)
    end
  end

  defp waited(machine, since, hours) do
    ends = machine |> opens(since) |> DateTime.add(hours, :hour)

    case now?(machine, since) and not now?(machine, DateTime.add(ends, -1, :second)) do
      true -> machine |> opens(ends) |> DateTime.add(hours, :hour)
      false -> ends
    end
  end

  defp on?(%{state: state} = machine, now), do: state == :connected and now?(machine, now)

  # A task its machine fell silent on is ready since then.
  defp ready_at(%{asked_at: asked, last_call_at: nil}), do: asked

  defp ready_at(%{asked_at: asked, last_call_at: called}),
    do: Enum.max([asked, called], DateTime)

  defp machines(site_id) do
    CodingMachine
    |> Ash.Query.filter(is_nil(unpaired_at) and not is_nil(paired_at))
    |> Ash.Query.load(:state)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp may?(%{id: id} = machine, task) do
    wanted = Map.update!(task, :outside, &(&1 and task.vouched_machine_id != id))

    (task.machine_id == id or (is_nil(task.machine_id) and id not in task.given_back_by)) and
      Tasks.fits(machine, wanted) == :ok
  end
end
