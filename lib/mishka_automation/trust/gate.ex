# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.Gate do
  @moduledoc """
  What a step does to the world, read the same way by the engine, the Decisions card and the
  Trust page (#37, #121).

  ## Facts

  `of/2` reads a step of a site with its step type (`MishkaAutomation.StepType`): its `effect`
  (`:none` when the step's settings are among its type's `reads_when`, an HTTP GET), whether it
  `publishes`, and its `risk_class` (`MishkaAutomation.RiskClass`). A step that calls something
  does what that does: its type answers it (`c:MishkaAutomation.StepType.effect_of/2`), so a "Use a
  CMS tool" step is read by the tool it picked, and a type that says nothing by its own `effect`.
  `of_tool/1` reads one tool, for every place that calls it: that step, an AI step's calls and the
  Library's page of the tool. A tool of an outside server is a change that leaves the site until a
  person confirms that it only reads (ADR 0046). `facts/2` reads a step with values at hand.

  A step may be stricter than its type and never looser (`MishkaAutomation.Workflow.Step`): its own
  `effect` counts only when it is stronger, its own `publishes` only adds, and the type's risk class
  wins over the step's.

  ## Kinds of step

  `kind/1` puts the facts in one of the kinds the Trust page names:

  | Kind | When |
  |---|---|
  | `"read"` | effect `:none` on a step that acts (a tool, a check, an AI step, an agent) |
  | `"undo"` | effect `:undoable`: a change the CMS keeps the old state of |
  | `"outside"` | effect `:outside`: it reaches another system |
  | `"permanent"` | effect `:permanent`, or it publishes |

  A step that only steers the run (a condition, a delay, a split, a join, a person's card) has no
  kind (`nil`).

  ## The level gate

  `cell/2` says what a kind does at each level, the rule the Trust page draws and the engine
  obeys (`MishkaAutomation.Engine.Walk`), from the Trust board of the design:

  | Kind | 1 | 2 | 3 | 4 |
  |---|---|---|---|---|
  | read, undo | waits | runs | runs | runs, reports after |
  | outside, permanent | waits | waits | waits if unsure | runs, reports after |
  | a risk class | waits | waits | waits | waits |

  "Waits if unsure" waits for a person, as "waits" does, unless a confidence source says the
  step is sure (`sure?/3`): a plugin on the mishka_installer event `"automation:step:confidence"`
  (`MishkaAutomation.Events.step_confidence/0`). With no plugin, nothing is sure, so an outside
  or permanent step at level 3 waits. `decide/4` turns the cell into what the engine does before
  a step: nothing for a step with no kind and no risk class, `:alone`, `:ask` (a Decisions card
  for that step), or `:covered` when a person already approved the run on its way to the step
  (`covered?/4`): an approval covers the steps after it up to the next step that asks a person,
  as its card listed them. The confidence source is asked only for a cell that waits if unsure
  and is not covered.

  In a run a chat message started, everything but a read waits at every level (`at/3`): what a
  stranger wrote is in the run, and a level a workflow earned with its own people says nothing
  about them.

  ## A confidence source

  A plugin answers `"automation:step:confidence"`, handed
  `%{step:, facts:, level:, site_id:, run_id:, workflow_id:, sure: false}` (the step as stored,
  its `facts/2`), with `sure: true` when it knows the step is sure, for example an AI step that
  reported a high score:

      defmodule MyPlugin.Confidence do
        use MishkaInstaller.Event.Hook, event: "automation:step:confidence"

        @impl true
        def call(%{step: %{"type" => "my_plugin.ai"}} = data), do: {:reply, %{data | sure: true}}
        def call(data), do: {:reply, data}
      end

  Any other answer leaves the step unsure, and it waits.
  """

  alias MishkaAutomation.Events
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Tools

  @order %{none: 0, undoable: 1, outside: 2, permanent: 3}
  @effects %{"undoable" => :undoable, "outside" => :outside, "permanent" => :permanent}
  @steering [:branch, :human, :auto]

  @typedoc "What a step does, as `facts/2` reads it."
  @type facts :: %{
          type: String.t() | nil,
          kind: atom() | nil,
          effect: atom(),
          publishes: boolean(),
          risk_class: String.t() | nil
        }

  @doc "The kinds of step, in the order the Trust page draws them."
  @spec kinds() :: [String.t()]
  def kinds, do: ~w(read undo outside permanent)

  @doc """
  The facts of `step` (a `MishkaAutomation.Workflow.Step`, or its stored map) with its step type's
  values `info` (`MishkaAutomation.Plugins.values/1` or `info/0`), or nil when the type is not
  installed: then the step's own fields are all there is.
  """
  @spec facts(map() | nil, map() | nil) :: facts()
  def facts(step, nil), do: facts(step, %{key: field(step, :type), kind: nil, effect: :none})

  def facts(step, info) do
    %{
      type: Map.get(info, :key),
      kind: Map.get(info, :kind),
      effect: stronger(type_effect(info, step), own_effect(field(step, :effect))),
      publishes: Map.get(info, :publishes) == true or field(step, :publishes) == true,
      risk_class: Map.get(info, :risk_class) || Value.blank(field(step, :risk_class))
    }
  end

  @doc """
  The facts of `step` on `site_id`, its step type found by its `type` among the installed ones and
  its effect as what it calls says it (`MishkaAutomation.StepType.effect/3`). No query, but one for
  a step that calls a tool of an outside server.
  """
  @spec of(map(), String.t() | nil) :: facts()
  def of(step, site_id) do
    case Plugins.fetch(:step_types, field(step, :type)) do
      {:ok, module} ->
        facts(step, %{Plugins.values(module) | effect: StepType.effect(module, step, site_id)})

      :error ->
        facts(step, nil)
    end
  end

  @doc """
  The facts of one call of `tool` (`MishkaAutomation.Tools` or `MishkaAutomation.Hub.Tool`), whoever
  makes it: its effect (`MishkaAutomation.Tools.effect/1`) and nothing else.
  """
  @spec of_tool(map()) :: facts()
  def of_tool(tool),
    do: %{
      type: nil,
      kind: :tool,
      effect: Tools.effect(tool),
      publishes: false,
      risk_class: nil
    }

  @doc "The kind of step of `facts`, or nil for a step that only steers the run."
  @spec kind(facts()) :: String.t() | nil
  def kind(%{publishes: true}), do: "permanent"
  def kind(%{effect: :permanent}), do: "permanent"
  def kind(%{effect: :outside}), do: "outside"
  def kind(%{effect: :undoable}), do: "undo"
  def kind(%{kind: kind}) when kind in @steering, do: nil
  def kind(%{kind: nil, effect: :none}), do: nil
  def kind(%{effect: :none}), do: "read"

  @cells %{
    "read" => [:wait, :run, :run, :after],
    "undo" => [:wait, :run, :run, :after],
    "outside" => [:wait, :wait, :unsure, :after],
    "permanent" => [:wait, :wait, :unsure, :after],
    "risk" => [:wait, :wait, :wait, :wait]
  }

  @doc """
  What each level does with a kind of step (`kinds/0`, or `"risk"` for any step of a risk class),
  levels 1 to 4: `:run`, `:wait`, `:unsure` (waits if unsure) or `:after` (runs, reports after).
  """
  @spec cells(String.t()) :: [:run | :wait | :unsure | :after]
  def cells(kind), do: Map.fetch!(@cells, kind)

  @doc "What `level` does with a step of `facts`: a step with no kind and no risk class runs."
  @spec cell(1..4, facts()) :: :run | :wait | :unsure | :after
  def cell(level, facts) do
    case {facts.risk_class, kind(facts)} do
      {class, _kind} when is_binary(class) -> Enum.at(@cells["risk"], level - 1)
      {nil, nil} -> :run
      {nil, kind} -> Enum.at(@cells[kind], level - 1)
    end
  end

  @doc """
  The level a step of `facts` is held to in a run at `level` that `started_by` started
  (`MishkaAutomation.Run`'s `started_by_kind`): the run's own, but the first, where a person is
  asked, for whatever changes something in a run a chat message started. An answer in the chat that asked has
  its own rule, asked before this one's answer holds (`MishkaAutomation.Channels.Reply`).
  """
  @spec at(1..4, atom() | nil, facts()) :: 1..4
  def at(level, :chat, facts) do
    case {facts.risk_class, kind(facts)} do
      {nil, kind} when kind in [nil, "read"] -> level
      _changes_something -> 1
    end
  end

  def at(level, _started_by, _facts), do: level

  @doc """
  What the engine does before a step of `facts` at `level`: nil when the gate has nothing to say
  (no kind, no risk class), `:alone`, `:covered` (it would wait, and `covered?` says a person
  approved the run on its way), or `:ask`. A cell that waits if unsure runs alone only when
  `sure` (called only then, `sure?/3` in the engine) answers true; with none it waits.
  """
  @spec decide(1..4, facts(), boolean(), (-> boolean())) :: nil | :alone | :covered | :ask
  def decide(level, facts, covered?, sure \\ fn -> false end) do
    case {gated?(facts), cell(level, facts), covered?} do
      {false, _cell, _covered} -> nil
      {true, cell, true} when cell in [:wait, :unsure] -> :covered
      {true, :wait, false} -> :ask
      {true, :unsure, false} -> if(sure.() == true, do: :alone, else: :ask)
      {true, _runs, _covered} -> :alone
    end
  end

  @doc """
  Whether a confidence source says `step` (as stored, with its `facts`) is sure at a cell that
  waits if unsure: the answer of `"automation:step:confidence"` (see the moduledoc), handed
  `context` (`level`, `site_id`, `run_id`, `workflow_id`). False with no plugin.
  """
  @spec sure?(map(), facts(), map()) :: boolean()
  def sure?(step, facts, context) do
    data =
      context
      |> Map.take([:level, :site_id, :run_id, :workflow_id])
      |> Map.merge(%{step: step, facts: facts, sure: false})

    match?(%{sure: true}, MishkaInstaller.Event.Hook.call(Events.step_confidence(), data))
  end

  defp gated?(facts), do: is_binary(facts.risk_class) or kind(facts) != nil

  @doc """
  Whether a person approved the run on its way to step `id`: a step of `steps` (by id) that asks
  a person, not a question, ended in `done` (its outcome by id) with an answer that is neither a
  failure of its type nor a request for changes, and `id` is among the steps after it up to the
  next step that asks a person, following `edges`.
  """
  @spec covered?(String.t(), %{String.t() => map()}, [map()], %{String.t() => map()}) ::
          boolean()
  def covered?(id, steps, edges, done) do
    Enum.any?(steps, fn {human, step} ->
      approved?(step, get_in(done, [human, "outcome"])) and
        MapSet.member?(after_of(human, steps, edges), id)
    end)
  end

  defp approved?(_step, outcome) when outcome in [nil, "changes"], do: false

  defp approved?(step, outcome) do
    case Plugins.fetch(:step_types, field(step, :type)) do
      {:ok, module} ->
        info = Plugins.values(module)

        info.kind == :human and info.key != "question" and
          outcome not in MishkaAutomation.StepType.failures(info)

      :error ->
        false
    end
  end

  defp after_of(from, steps, edges),
    do: reach(edges, steps, [from], MapSet.new([from]), MapSet.new())

  defp reach(_edges, _steps, [], _seen, found), do: found

  defp reach(edges, steps, [id | queue], seen, found) do
    next =
      for %{from: ^id, to: to} <- edges,
          not MapSet.member?(seen, to),
          step = Map.get(steps, to),
          step != nil,
          not human?(step),
          uniq: true,
          do: to

    seen = Enum.into(next, seen)
    reach(edges, steps, queue ++ next, seen, Enum.into(next, found))
  end

  defp human?(step) do
    case Plugins.fetch(:step_types, field(step, :type)) do
      {:ok, module} -> Plugins.values(module).kind == :human
      :error -> false
    end
  end

  defp type_effect(info, nil), do: Map.get(info, :effect, :none)

  defp type_effect(info, step) do
    case Map.get(info, :reads_when) do
      %{} = reads when map_size(reads) > 0 ->
        (reads?(reads, field(step, :settings)) && :none) || Map.get(info, :effect, :none)

      _always ->
        Map.get(info, :effect, :none)
    end
  end

  defp reads?(reads, settings),
    do: Enum.all?(reads, fn {name, values} -> field(settings, name) in values end)

  defp stronger(type_effect, nil), do: type_effect

  defp stronger(type_effect, own) do
    case @order[own] > @order[type_effect] do
      true -> own
      false -> type_effect
    end
  end

  @doc "The wider of two effects."
  @spec widest(atom(), atom()) :: atom()
  def widest(one, other), do: stronger(one, other)

  defp own_effect(effect) when is_atom(effect) and is_map_key(@order, effect), do: effect
  defp own_effect(effect) when is_binary(effect), do: Map.get(@effects, effect)
  defp own_effect(_effect), do: nil

  defp field(nil, _name), do: nil
  defp field(%{} = step, name) when is_map_key(step, name), do: Map.get(step, name)
  defp field(%{} = step, name), do: Map.get(step, Atom.to_string(name))
end
