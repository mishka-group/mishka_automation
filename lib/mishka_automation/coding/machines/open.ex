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
  alias MishkaAutomation.Coding.Dispatch.Ready
  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.{CodingMachine, CodingTask, Project}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Coding.MachineWords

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
    do: in_hours?(machine.hours, SiteClock.local(now, machine.site_id).hour)

  @doc "When `machine` may work from `now` on: `now` itself inside its hours, else when they begin."
  @spec opens(CodingMachine.t(), DateTime.t()) :: DateTime.t()
  def opens(machine, now \\ DateTime.utc_now()) do
    local = SiteClock.local(now, machine.site_id)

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

  @typedoc """
  Why no machine may take a ready task: the site has none (`:none`), none has its agent (`:agent`) or is of
  the kind it asks for (`:kind`), none works for its project (`:project`, with the `machines` that would do
  but for that, and the project's name when the reader may see it), each one gave it back (`:given_back`), or
  each one that may take it is paused (`:paused`, not said of a task for one machine: that one says it itself).
  `named?` when the task waits for one machine by name.
  """
  @type nobody :: %{
          why: :none | :agent | :kind | :project | :given_back | :paused,
          machines: [CodingMachine.t()],
          project: String.t() | nil,
          named?: boolean()
        }

  @doc """
  What keeps the ready `tasks` of one site from every machine, by their ids; a task one may take now is left
  out: `{:closed, {at, machine}}`, when the first of its machines opens and which that is, or `{:nobody, why}`.
  Work from outside that waits for a strict sandbox is left out too.

    * `:now`: another time than this one;
    * `:reader`: the person who reads it, who hears the name of a project only when they may see it. Without
      one it is for a page that shows its project anyway.

  One query, and one for the projects when a task waits for a machine of its own. None for no tasks.
  """
  @spec held([CodingTask.t()], keyword()) :: %{
          String.t() => {:closed, {DateTime.t(), CodingMachine.t()}} | {:nobody, nobody()}
        }
  def held(tasks, opts \\ [])
  def held([], _opts), do: %{}

  def held([%{site_id: site_id} | _more] = tasks, opts),
    do: site_id |> machines() |> held_of(tasks, opts)

  defp held_of(all, [%{site_id: site_id} | _more] = tasks, opts) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

    held =
      for task <- tasks,
          held = all |> Enum.filter(&may?(&1, task)) |> held(task, all, now),
          do: {task, held}

    named(held, site_id, opts[:reader])
  end

  @typedoc "What becomes of a ready task next, as `next/2` answers it."
  @type next ::
          {:runner, CodingMachine.t()}
          | {:waits, CodingMachine.t()}
          | {:closed, {DateTime.t(), CodingMachine.t()}}
          | {:nobody, nobody()}
          | nil

  @doc """
  What becomes of the ready `task` next, with the options and the queries of `held/2`: what keeps it from every
  machine, as `held/2` says it; else `{:runner, machine}`, which takes it by itself; `{:waits, machine}`, when only
  machines that start their agents by themselves may take it and none does now, with the first of them by name; or
  nil: the agent of a person pulls it.
  """
  @spec next(CodingTask.t(), keyword()) :: next()
  def next(task, opts \\ []) do
    all = machines(task.site_id, MachineWords.waits_loads())

    with nil <- all |> held_of([task], opts) |> Map.get(task.id) do
      {pulling, runners} =
        all |> Enum.filter(&may?(&1, task)) |> Enum.split_with(&(&1.kind == :mcp))

      case {Enum.find(runners, &is_nil(MachineWords.waits(&1))), pulling, runners} do
        {%{} = machine, _pulling, _runners} -> {:runner, machine}
        {nil, [], [machine | _more]} -> {:waits, machine}
        _an_agent_pulls -> nil
      end
    end
  end

  @doc """
  The projects of `site_id` whose tasks some paired machine takes, whether it is on or not. A server runner that
  cannot start an agent runs only checks, so it takes none. One query.
  """
  @spec projects(String.t()) :: [String.t()]
  def projects(site_id), do: site_id |> takers() |> Enum.concat() |> Enum.uniq()

  @doc "The projects of each paired machine of `site_id` that takes tasks, a list a machine (`projects/1`). One query."
  @spec takers(String.t()) :: [[String.t()]]
  def takers(site_id),
    do: site_id |> machines() |> Enum.filter(&takes?/1) |> Enum.map(& &1.project_ids)

  defp takes?(%{kind: :server} = machine), do: match?({:ok, _ready}, Ready.of(machine))
  defp takes?(_machine), do: true

  defp held([], task, all, _now) do
    with why when is_map(why) <- nobody(task, all), do: {:nobody, why}
  end

  defp held(machines, %{machine_id: nil}, _all, now) do
    case Enum.filter(machines, &is_nil(&1.paused_at)) do
      [] -> {:nobody, nobody(:paused, machines, false)}
      working -> closed(working, now)
    end
  end

  defp held(machines, _task, _all, now), do: closed(machines, now)

  defp closed(machines, now) do
    if not Enum.any?(machines, &now?(&1, now)),
      do:
        {:closed,
         machines |> Enum.map(&{opens(&1, now), &1}) |> Enum.min_by(&elem(&1, 0), DateTime)}
  end

  # The first of what a machine must be that no machine is. One that is paired anew says so itself.
  defp nobody(%{machine_id: nil}, []), do: nobody(:none, [], false)

  defp nobody(%{machine_id: id} = task, all) do
    asked = if id, do: Enum.filter(all, &(&1.id == id)), else: all

    task
    |> musts()
    |> Enum.reduce_while(asked, fn {why, is?}, machines ->
      case Enum.filter(machines, is?) do
        [] -> {:halt, {why, machines}}
        left -> {:cont, left}
      end
    end)
    |> case do
      {why, [_one | _more] = machines} -> nobody(why, machines, not is_nil(id))
      _paired_anew_or_outside -> nil
    end
  end

  defp nobody(why, machines, named?),
    do: %{why: why, machines: machines, project: nil, named?: named?}

  defp musts(task) do
    [
      agent: &(task.agent in [nil, &1.agent]),
      kind: &(task.runs_on in [nil, &1.kind]),
      project: &(task.project_id in &1.project_ids),
      given_back: &(task.machine_id == &1.id or &1.id not in task.given_back_by)
    ]
  end

  defp named(held, site_id, reader) do
    names =
      for({%{project_id: id}, {:nobody, %{why: :project}}} <- held, uniq: true, do: id)
      |> projects(site_id, reader)

    Map.new(held, fn
      {task, {:nobody, why}} -> {task.id, {:nobody, %{why | project: names[task.project_id]}}}
      {task, closed} -> {task.id, closed}
    end)
  end

  defp projects([], _site_id, _reader), do: %{}

  defp projects(ids, site_id, reader) do
    opts = if reader, do: [actor: reader], else: [authorize?: false]

    Project
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :name])
    |> Ash.read([tenant: site_id] ++ opts)
    |> case do
      {:ok, projects} -> Map.new(projects, &{&1.id, to_string(&1.name)})
      {:error, _may_not} -> %{}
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

  defp machines(site_id, loads \\ [:state]) do
    CodingMachine
    |> Ash.Query.filter(is_nil(unpaired_at) and not is_nil(paired_at))
    |> Ash.Query.load(loads)
    |> Ash.Query.sort(:name)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp may?(%{id: id} = machine, task) do
    wanted = Map.update!(task, :outside, &(&1 and task.vouched_machine_id != id))

    (task.machine_id == id or (is_nil(task.machine_id) and id not in task.given_back_by)) and
      Tasks.fits(machine, wanted) == :ok
  end
end
