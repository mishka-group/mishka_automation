# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachineWords do
  @moduledoc """
  What the pages say of a machine (`MishkaAutomation.CodingMachine`, #40, #71): its state as a pill,
  what it is, its facts and what it may do. It reads what the page loaded (`loads/0`), no row.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Dispatch.Ready
  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.Coding.Machines.{Open, Price, Steps}
  alias MishkaAutomation.{CodingMachine, Plugins}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.Coding.{MachineChoices, TaskWords}
  alias MishkaAutomationWeb.{Design, Routes}
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @doc "What a page loads with a machine to say it."
  @spec loads() :: list()
  def loads, do: [:state, :seen_at, :owner_text, :priced_by_text, :key_name, site: [:name]]

  @doc """
  The pill of its state, as `MishkaAutomationWeb.Components.pill/1` draws one. An agent that a person
  starts says nothing when it leaves, so from a minute after its last call on the pill says when that was.
  """
  @spec state(CodingMachine.t()) :: map()
  def state(%{state: :connected, kind: :server}), do: entry(:ok, gettext("Healthy"), "mk-pulse-g")

  def state(%{state: :connected, kind: :mcp, seen_at: at}) do
    case DateTime.diff(DateTime.utc_now(), at) < 60 do
      true -> entry(:ok, gettext("Connected"), "mk-pulse-g")
      false -> entry(:ok, gettext("Last call {$when}", when: WorkflowParts.ago(at)))
    end
  end

  def state(%{state: :connected}), do: entry(:ok, gettext("Connected"), "mk-pulse-g")
  def state(%{state: :idle}), do: entry(:mute, gettext("Idle"))
  def state(%{state: :paused}), do: entry(:mute, gettext("Paused"))
  def state(%{state: :key_ended}), do: entry(:bad, gettext("Its key ended"))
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
  def line(%{kind: :server}), do: gettext("The one server runner of its site, beside the CMS")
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

  def key_ends(%{state: :key_ended, key_name: name}, _use),
    do: gettext("Its key \"{$name}\" does not work any more.", name: name)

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
        when: WorkflowParts.ago(at)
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

  @doc "What a task it took is: the factory's, a workflow's step, or a case on Evals."
  @spec work(MishkaAutomation.CodingTask.t()) :: String.t()
  def work(%{kind: :step}), do: gettext("Workflow step")
  def work(%{kind: :eval}), do: gettext("Eval case")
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

  def load(%{state: state, seen_at: at}) when state in [:idle, :key_ended],
    do: gettext("last seen {$when}", when: WorkflowParts.ago(at))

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

  @doc """
  When it was seen last, in a word or two. A runner calls all the time, so one that called a moment ago is
  there now; an agent that a person starts may have left right after its last call.
  """
  @spec seen(CodingMachine.t()) :: String.t()
  def seen(%{seen_at: nil}), do: gettext("never")
  def seen(%{kind: :mcp, seen_at: at}), do: WorkflowParts.ago(at)

  def seen(%{seen_at: at} = machine),
    do: if(open?(machine), do: gettext("now"), else: WorkflowParts.ago(at))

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

  @doc """
  What keeps a ready task from every machine (`MishkaAutomation.Coding.Machines.Open.held/2`, and the `:waits` of
  its `next/2`), nil when nothing does.
  """
  @spec held(Open.next(), String.t()) :: String.t() | nil
  def held(nil, _site_id), do: nil
  def held({:runner, _machine}, _site_id), do: nil
  def held({:waits, machine}, _site_id), do: waits(machine)
  def held({:closed, opens}, site_id), do: opens(opens, site_id)
  def held({:nobody, why}, _site_id), do: nobody(why)

  defp nobody(%{why: :none}), do: gettext("No machine is paired with this site yet.")
  defp nobody(%{why: :agent}), do: gettext("No paired machine has the agent it asks for.")

  defp nobody(%{why: :kind}),
    do: gettext("No paired machine is of the kind it asks for.")

  defp nobody(%{why: :paused}), do: gettext("Every machine that may take it is paused.")

  defp nobody(%{why: :given_back}),
    do:
      gettext("Each machine that may take it gave it back. A person gives it to an agent again.")

  defp nobody(%{why: :project, named?: true, machines: [machine], project: nil}),
    do: gettext("The machine {$name} does not work for its project.", name: name(machine))

  defp nobody(%{why: :project, named?: true, machines: [machine], project: project}),
    do:
      gettext("The machine {$name} does not work for the project \"{$project}\".",
        name: name(machine),
        project: project
      )

  defp nobody(%{why: :project, project: nil}),
    do: gettext("No paired machine that can take it works for its project.")

  defp nobody(%{why: :project, project: project}),
    do:
      gettext("No paired machine that can take it works for the project \"{$project}\".",
        project: project
      )

  @doc """
  Where a person changes what `held/2` says, with the words of the link: the page of a machine that cannot
  work now, the settings of the one machine that lacks only the project, else the list of machines. Nil when no
  machine has to change. It is for whoever may change machines (`permissions`).
  """
  @spec fix({atom(), term()} | nil) ::
          %{path: String.t(), label: String.t(), permissions: [String.t()]} | nil
  def fix({:waits, machine}),
    do:
      fixed(
        Routes.machine_path(machine.id),
        gettext("Open the machine {$name}", name: name(machine))
      )

  def fix({:nobody, %{why: :project, machines: [machine]}}),
    do:
      fixed(
        Routes.machine_path(machine.id, "settings"),
        gettext("Open the settings of {$name}", name: name(machine))
      )

  def fix({:nobody, %{why: why}}) when why != :given_back,
    do: fixed(Routes.agents_path(), gettext("Open the machines"))

  def fix(_nothing), do: nil

  defp fixed(path, label),
    do: %{path: path, label: label, permissions: CodingMachine.writers()}

  @doc "What `waits/2` reads of a machine beside its own attributes."
  @spec waits_loads() :: list()
  def waits_loads, do: [:state, :seen_at, :holding]

  @doc """
  Why `machine`, read with `waits_loads/0`, takes no task now, whoever waits for it, or nil when it does: it
  is paused, not paired again yet, outside its hours, off, not able to start its agent, or as busy as it may be.
  """
  @spec waits(CodingMachine.t(), DateTime.t()) :: String.t() | nil
  def waits(machine, now \\ DateTime.utc_now())

  def waits(%{paused_at: %DateTime{}} = machine, _now),
    do:
      gettext(
        "The machine {$name} is paused: it takes no task until a person lets it work again.",
        name: name(machine)
      )

  def waits(%{paired_at: nil} = machine, _now),
    do:
      gettext("The machine {$name} has a new code and is not paired again yet.",
        name: name(machine)
      )

  def waits(machine, now) do
    cond do
      not Open.now?(machine, now) ->
        opens({Open.opens(machine, now), machine}, machine.site_id)

      machine.state == :key_ended ->
        gettext("The key of the machine {$name} does not work any more: it was revoked or ended.",
          name: name(machine)
        )

      machine.state == :idle ->
        gettext("The machine {$name} is off: it was last seen {$when}.",
          name: name(machine),
          when: seen(machine)
        )

      why = not_ready(machine) ->
        gettext("The machine {$name} is not ready. {$why}", name: name(machine), why: why)

      machine.holding >= machine.at_once ->
        gettext("The machine {$name} works on as many tasks as it may. This one is next.",
          name: name(machine)
        )

      true ->
        nil
    end
  end

  @doc "What the page of a machine says under a step beside its name, nil when there is nothing to add."
  @spec step_note(Steps.row()) :: String.t() | nil
  def step_note(%{state: :here}), do: nil
  def step_note(%{state: :next}), do: gettext("From the next publish of its workflow.")

  def step_note(%{state: :until}),
    do: gettext("Until the next publish of its workflow: the draft gives it to somebody else.")

  def step_note(%{state: :moved}), do: nil

  @doc "What a step of the page of `machine` does while the machine is off, or since it was unpaired."
  @spec step_off(Steps.row(), CodingMachine.t()) :: String.t()
  def step_off(%{state: :moved}, _machine), do: gettext("Moved to the API model")
  def step_off(_row, %{kind: :server}), do: gettext("Runs on the API keys of the site")

  def step_off(row, %{state: :unpaired} = machine) do
    cond do
      not row.moves? -> gettext("Goes its way for \"late\" at once")
      stops?(row, machine) -> gettext("The step fails")
      true -> gettext("Uses the API model")
    end
  end

  def step_off(%{settings: settings, moves?: moves?} = row, machine) do
    hours = settings["hours"] || machine.wait_hours

    cond do
      not moves? ->
        gettext("Waits {$hours :number} h, then goes its way for \"late\"", hours: hours)

      stops?(row, machine) ->
        gettext("Waits {$hours :number} h, then the step fails", hours: hours)

      true ->
        gettext("Waits {$hours :number} h, then the API model", hours: hours)
    end
  end

  defp stops?(%{settings: settings}, machine),
    do: settings["if_off"] == "stop" or machine.when_off == :stop

  @doc """
  Whether the page of `machine` offers "Use the API model" for a step: not when that model does it already,
  as it does once the machine is unpaired and the step may move.
  """
  @spec moves?(Steps.row(), CodingMachine.t()) :: boolean()
  def moves?(%{moves?: true, state: state} = row, machine) when state in [:here, :next],
    do: machine.state != :unpaired or stops?(row, machine)

  def moves?(_row, _machine), do: false

  # A person starts the agent of an MCP machine, so only a runner may lack something.
  defp not_ready(%{kind: :mcp}), do: nil

  defp not_ready(machine) do
    case Ready.of(machine) do
      {:ok, _ready} -> nil
      {:error, why} -> why
    end
  end

  defp name(machine), do: to_string(machine.name)

  @doc "The rows of its Facts."
  @spec facts(CodingMachine.t()) :: [{String.t(), String.t()}]
  def facts(%{kind: :server} = machine),
    do: [
      {gettext("Runs as"), gettext("Its own release, beside the CMS")},
      {gettext("Agents"), found(machine)},
      {gettext("Its model"), model(machine)},
      {gettext("Signs in with"), gettext("The API keys of the site, never a personal login")},
      {gettext("How steps reach it"), gettext("Push: the engine sends a signed task")},
      {gettext("Sandbox"), boxes(machine)},
      {gettext("Version"), version(machine)}
    ]

  def facts(machine),
    do:
      [
        {gettext("Owner"), machine.owner_text || gettext("Nobody: a shared machine")},
        {gettext("Agent"), agent(machine)}
      ] ++
        named(machine) ++
        [
          {gettext("Signs in with"), signs_in(machine)},
          {gettext("How steps reach it"), reached(machine)},
          {gettext("When it is off"), off(machine)},
          {gettext("When it may work"), MachineChoices.hours_text(machine.hours)},
          {gettext("The runner"), version(machine)}
        ]

  # The site hears nothing of the model of an agent that a person starts.
  defp named(%{kind: :mcp}), do: []
  defp named(machine), do: [{gettext("Its model"), model(machine)}]

  @doc "The model the runner of `machine` names, what 1M tokens of it cost, and who says so."
  @spec model(CodingMachine.t()) :: String.t()
  def model(machine) do
    case {Price.model(machine), Price.of(machine), Ready.model(machine)} do
      {nil, _said, _listed} ->
        gettext("Its runner names none yet")

      {name, nil, nil} ->
        gettext("{$model}. No price is known for it", model: name)

      {name, nil, model} ->
        gettext("{$model}: {$price} at most, by the price list",
          model: name,
          price: MachineChoices.price_text(model.price)
        )

      {name, said, _model} ->
        who = machine.priced_by_text || gettext("a person")

        if Price.free?(said),
          do: gettext("{$model}: it costs nothing, says {$who}", model: name, who: who),
          else:
            gettext("{$model}: {$price}, typed by {$who}",
              model: name,
              price: MachineChoices.price_text(said),
              who: who
            )
    end
  end

  defp signs_in(%{kind: :mcp, key_name: name}) when is_binary(name),
    do: gettext("The key \"{$name}\" of the hub", name: name)

  defp signs_in(%{kind: :mcp}), do: gettext("Their own login")
  defp signs_in(_runner), do: gettext("A key or a local model on that machine")

  defp reached(%{kind: :mcp}), do: gettext("Pull: the agent claims a task")
  defp reached(_runner), do: gettext("Push: the runner takes signed tasks")

  @doc """
  What the steps that wait for `machine` do while it is off: the site's model does an AI step's work where
  the machine says so, and never a Coding agent step's (`MishkaAutomation.Coding.Machines.Named.model?/1`).
  """
  @spec off(CodingMachine.t()) :: String.t()
  def off(%{wait_hours: 0, when_off: :api}),
    do: gettext("An AI step uses the API model at once, and a Coding agent step ends as late")

  def off(%{wait_hours: 0}),
    do: gettext("A step does not wait: it stops and tells its owner")

  def off(%{wait_hours: hours, when_off: :api}),
    do:
      gettext(
        "A step waits {$hours} h. Then an AI step uses the API model, and a Coding agent step ends as late",
        hours: hours
      )

  def off(%{wait_hours: hours}),
    do: gettext("A step waits {$hours} h, then stops and tells its owner", hours: hours)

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
