# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachineWords do
  @moduledoc """
  What the pages say of a machine (`MishkaAutomation.CodingMachine`, #40, #71): its state as a pill,
  what it is, its facts and what it may do. It reads what the page loaded (`loads/0`), no row.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.{CodingMachine, Plugins}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.Coding.{MachineChoices, TaskWords}
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Templates.RunRows

  @doc "What a page loads with a machine to say it."
  @spec loads() :: list()
  def loads, do: [:state, :seen_at, :owner_text, :key_name, site: [:name]]

  @doc "The pill of its state, as `MishkaAutomationWeb.Components.pill/1` draws one."
  @spec state(CodingMachine.t()) :: map()
  def state(%{state: :connected, kind: :server}), do: entry(:ok, gettext("Healthy"), "mk-pulse-g")
  def state(%{state: :connected}), do: entry(:ok, gettext("Connected"), "mk-pulse-g")
  def state(%{state: :idle}), do: entry(:mute, gettext("Idle"))
  def state(%{state: :paused}), do: entry(:mute, gettext("Paused"))
  def state(%{state: :waiting}), do: entry(:warn, gettext("Waiting for its first call"))
  def state(%{state: :not_paired}), do: entry(:info, gettext("Not paired yet"))
  def state(%{state: :unpaired}), do: entry(:bad, gettext("Unpaired"))

  defp entry(tone, label, pulse \\ nil),
    do: tone |> Design.tone() |> Map.merge(%{label: label, pulse: pulse})

  @doc "The icon of its kind."
  @spec icon(CodingMachine.t()) :: String.t()
  def icon(%{kind: :server}), do: "server"
  def icon(%{kind: :runner}), do: "plug"
  def icon(%{kind: :mcp}), do: "laptop"

  @doc "The chip of its kind on its own page."
  @spec kind(CodingMachine.t()) :: String.t()
  def kind(%{kind: :server}), do: gettext("The server runner")
  def kind(%{kind: :runner}), do: gettext("A runner, unattended")
  def kind(%{kind: :mcp}), do: gettext("MCP mode, its agent pulls")

  @doc "Its line in the list: what it is and whose."
  @spec line(CodingMachine.t()) :: String.t()
  def line(%{kind: :server}), do: gettext("Beside the CMS, as its own release")
  def line(%{kind: :mcp, owner_text: nil}), do: gettext("MCP mode · a shared machine")
  def line(%{kind: :mcp, owner_text: name}), do: gettext("MCP mode · {$owner}", owner: name)
  def line(%{owner_text: nil}), do: gettext("A runner: nobody has to be there")
  def line(%{owner_text: name}), do: gettext("A runner · {$owner}", owner: name)

  @doc """
  What ends with the key of `machine`: the key by its name, and what else it was used for
  (`MishkaAutomation.Coding.Machines.other_use/1`).
  """
  @spec key_ends(CodingMachine.t(), %{count: non_neg_integer(), at: DateTime.t() | nil}) ::
          String.t()
  def key_ends(%{paired_at: nil}, _use),
    do: gettext("It never connected, so it has no key. Its pairing code stops at once.")

  def key_ends(%{key_name: nil}, _use), do: gettext("Its key stops at once.")

  def key_ends(%{key_name: name}, %{count: 0}),
    do:
      gettext(
        "Its key \"{$name}\" stops at once. It was used for nothing else in the last {$days} days.",
        name: name,
        days: Machines.use_days()
      )

  def key_ends(%{key_name: name}, %{count: count, at: at}),
    do:
      gettext(
        "Its key \"{$name}\" stops at once, everywhere it is used. In the last {$days} days it made {$count} other calls, the last one {$when}.",
        name: name,
        days: Machines.use_days(),
        count: count,
        when: RunRows.ago(at)
      )

  @doc "What goes on when the key of `machine` is kept."
  @spec key_goes_on(CodingMachine.t()) :: String.t()
  def key_goes_on(machine),
    do:
      gettext("Its key \"{$name}\" goes on everywhere else. Only the machine leaves the list.",
        name: machine.key_name || ""
      )

  @doc "The chips of its line: its agent, how it signs in, and the version of its runner once it told it."
  @spec tags(CodingMachine.t()) :: [String.t()]
  def tags(%{kind: :mcp} = machine), do: [agent(machine), gettext("their login")]
  def tags(%{version: nil} = machine), do: [agent(machine), gettext("unattended")]
  def tags(machine), do: [agent(machine), gettext("unattended"), version(machine)]

  @doc "Where a task it took came from: its repository and number, and who or what made it."
  @spec from(MishkaAutomation.CodingTask.t()) :: String.t()
  def from(%{repository: nil, source: nil}), do: gettext("Made here")
  def from(%{repository: nil, source: source}), do: source
  def from(%{source: nil} = task), do: TaskWords.about(task)
  def from(%{source: source} = task), do: TaskWords.about(task) <> " · " <> source

  @doc "What a task it took is: the factory's or a workflow's step."
  @spec work(MishkaAutomation.CodingTask.t()) :: String.t()
  def work(%{kind: :step}), do: gettext("Workflow step")
  def work(_factory), do: gettext("Factory task")

  @doc "How today's tasks ended, the numbers that are not 0."
  @spec today(MishkaAutomation.Coding.Machines.Work.t()) :: String.t()
  def today(%{today: %{all: 0}}), do: gettext("none yet")

  def today(%{today: today}) do
    [
      {today.done, gettext("{$count} done", count: today.done)},
      {today.open, gettext("{$count} open", count: today.open)},
      {today.failed, gettext("{$count} failed", count: today.failed)},
      {today.stopped, gettext("{$count} stopped", count: today.stopped)}
    ]
    |> Enum.reject(fn {count, _words} -> count == 0 end)
    |> Enum.map_join(", ", &elem(&1, 1))
  end

  @doc """
  How far a task is, as a width: the part of its stages it has behind it, half of the one it is in.

      iex> alias MishkaAutomationWeb.Coding.MachineWords
      iex> MachineWords.width(%{state: :planning, stage: :reproduce})
      8
      iex> MachineWords.width(%{state: :checking, stage: :checks})
      42
  """
  @spec width(map()) :: 0..100
  def width(task) do
    steps = TaskWords.steps(task)
    round((Enum.count(steps, &(&1 == :done)) + 0.5) / length(steps) * 100)
  end

  @doc "The small words under its state: how much it takes, or when it was seen."
  @spec load(CodingMachine.t()) :: String.t()
  def load(%{state: :paused}), do: gettext("takes no new task")
  def load(%{state: :not_paired}), do: gettext("its code ended")
  def load(%{state: :idle, seen_at: at}), do: gettext("last seen {$when}", when: RunRows.ago(at))
  def load(%{state: :waiting} = machine), do: code_ends(machine)

  def load(%{at_once: count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 task at once}}\n* {{{$count} tasks at once}}",
        count: count
      )

  @doc "How long its pairing code still works."
  @spec code_ends(CodingMachine.t()) :: String.t()
  def code_ends(%{code_ends_at: at}) do
    minutes = at |> DateTime.diff(DateTime.utc_now()) |> Kernel./(60) |> ceil() |> max(1)
    gettext("code ends in {$minutes} min", minutes: minutes)
  end

  @doc """
  Whether its agent or runner calls now, paused or not: it was seen in the last
  `MishkaAutomation.CodingMachine.connected_minutes/0` minutes and nobody unpaired it.
  """
  @spec open?(CodingMachine.t()) :: boolean()
  def open?(%{state: :connected}), do: true

  def open?(%{state: :paused, seen_at: %DateTime{} = at}),
    do: DateTime.diff(DateTime.utc_now(), at, :second) < CodingMachine.connected_minutes() * 60

  def open?(_machine), do: false

  @doc "When it was seen last, in a word or two."
  @spec seen(CodingMachine.t()) :: String.t()
  def seen(%{seen_at: nil}), do: gettext("never")

  def seen(%{seen_at: at} = machine),
    do: if(open?(machine), do: gettext("now"), else: RunRows.ago(at))

  @doc "The label of its agent, or its key once the agent's extension is gone."
  @spec agent(CodingMachine.t()) :: String.t()
  def agent(%{agent: key}), do: label(:coding_agents, key)

  @doc "That the `machine` a task waits for is outside its hours, and when it works again on the clock of its site."
  @spec opens({DateTime.t(), CodingMachine.t()}, String.t()) :: String.t()
  def opens({at, machine}, site_id),
    do:
      gettext("Outside its hours: the machine {$name} works again {$when}.",
        name: to_string(machine.name),
        when: Words.day_at(at, DateTime.utc_now(), RunList.zone(site_id))
      )

  @doc "The rows of its Facts."
  @spec facts(CodingMachine.t()) :: [{String.t(), String.t()}]
  def facts(%{kind: :server} = machine),
    do: [
      {gettext("Runs as"), gettext("Its own release, beside the CMS")},
      {gettext("Agents"), found(machine)},
      {gettext("Signs in with"), gettext("The API keys of the site, never a personal login")},
      {gettext("How steps reach it"), gettext("Push: the engine sends a signed task")},
      {gettext("Sandbox"), boxes(machine)},
      {gettext("Version"), version(machine)}
    ]

  def facts(machine),
    do: [
      {gettext("Owner"), machine.owner_text || gettext("Nobody: a shared machine")},
      {gettext("Agent"), agent(machine)},
      {gettext("Signs in with"), signs_in(machine)},
      {gettext("How steps reach it"), reached(machine)},
      {gettext("When it is off"), off(machine)},
      {gettext("When it may work"), MachineChoices.hours_text(machine.hours)},
      {gettext("The runner"), version(machine)}
    ]

  defp signs_in(%{kind: :mcp, key_name: name}) when is_binary(name),
    do: gettext("The key \"{$name}\" of the hub", name: name)

  defp signs_in(%{kind: :mcp}), do: gettext("Their own login")
  defp signs_in(_runner), do: gettext("A key or a local model on that machine")

  defp reached(%{kind: :mcp}), do: gettext("Pull: the agent claims a task")
  defp reached(_runner), do: gettext("Push: the runner takes signed tasks")

  defp off(%{wait_hours: 0, when_off: :api}),
    do: gettext("Steps use the API model at once")

  defp off(%{wait_hours: 0}), do: gettext("Steps stop at once and tell their owner")

  defp off(%{wait_hours: hours, when_off: :api}),
    do: gettext("Steps wait {$hours} h, then use the API model", hours: hours)

  defp off(%{wait_hours: hours}),
    do: gettext("Steps wait {$hours} h, then stop and tell their owner", hours: hours)

  defp version(%{kind: :mcp}), do: gettext("Not installed. Needed for unattended steps.")
  defp version(%{version: nil}), do: gettext("Not installed")
  defp version(%{version: version}), do: gettext("runner {$version}", version: version)

  defp found(%{agents: []}), do: gettext("Nothing was found on it yet")
  defp found(%{agents: keys}), do: Enum.map_join(keys, ", ", &label(:coding_agents, &1))

  defp boxes(%{boxes: []}), do: gettext("Its runner has none yet")

  defp boxes(%{boxes: keys}), do: Enum.map_join(keys, ", ", &label(:coding_boxes, &1))

  defp label(kind, key) do
    case Plugins.fetch(kind, key) do
      {:ok, module} -> module.info().label
      _gone -> key
    end
  end

  @doc "What it may do, each with its answer and the tone of the answer."
  @spec rules(CodingMachine.t()) :: [{String.t(), String.t(), atom()}]
  def rules(machine),
    do: [
      {gettext("Call tools"), gettext("Only through the hub"), :info},
      {gettext("Publish, merge, pay"), gettext("Asks a person"), :warn},
      {gettext("Pass its own work"), gettext("Never"), :bad},
      unattended(machine)
    ]

  defp unattended(%{kind: :mcp}),
    do: {gettext("Run with nobody there"), gettext("Needs the runner"), :mute}

  defp unattended(%{kind: :server}),
    do: {gettext("Run with nobody there"), gettext("Yes, with API keys"), :ok}

  defp unattended(%{paired_at: nil}),
    do: {gettext("Run with nobody there"), gettext("Yes, once paired"), :ok}

  defp unattended(_runner), do: {gettext("Run with nobody there"), gettext("Yes"), :ok}
end
