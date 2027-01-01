# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Plan do
  @moduledoc """
  A published version made ready to run in memory (#142, ADR 0017): its steps by id with their
  step type and their settings already built, its edges by `{from, on}`, the entry of each start
  and the limits a run of it keeps, so a memory run (`MishkaAutomation.Memory.Run`) builds and
  parses nothing.

  ## What may run in memory

  `findings/2` is the one place that says it, for the builder's Audit, a publish and the runtime
  alike (a plan that does not build is never kept, and its runs are refused as
  `:not_memory_capable`). Each finding has a `:rule`:

  | Rule | When |
  |---|---|
  | `memory_waits` | a step that waits: Ask for approval, Ask a question, Recover, Caught, or a Wait longer than `memory.max_delay_ms` |
  | `memory_asks` | the level gate would ask a person before the step, at the workflow's level |
  | `memory_step_type` | a step whose type has not said `memory: true`, whose effects are delivered after the run (`repeat: :ours`), or whose settings it refuses (`MishkaAutomation.StepType.memory/1`) |
  | `memory_group` | a together or for-each group, or ways at the same time (not in memory runs yet) |
  | `memory_trigger` | a start other than a webhook, a CMS event or by hand: a schedule or a signal needs rows |
  | `memory_loop` | a loop whose cap is above `memory.max_loops` |
  | `memory_script` | a Lua script that calls an action, or any Lua on a site that turned Lua off |
  | `memory_number` | a step that reads `run.number`: a memory run keeps no row, so it has none |
  | `memory_outside_words` | a step that reaches outside or cannot be taken back and reads words from outside (`MishkaAutomation.Guard.Ahead`): a person is asked before it at every level (`MishkaAutomation.Guard.Floor`) |
  | `memory_retry` | a step whose own retry waits longer than `memory.max_delay_ms` between tries |

  The Audit adds one warning of its own beside these, `memory_pipeline`, when the site has a
  plugin on a step event (`MishkaAutomation.Settings.Pipeline.plugged?/1`): a memory run calls
  none of them. A plugin that says a memory run loses nothing without it (`missed_in_memory?/0`
  answering `false`) is not counted.

  `memory_retry` reads a step's own `retry` as the builder's draft keeps it (`retry:` in `opts`);
  a version keeps every step's retry filled, so a plan tries a failed step again at once, at most
  twice, whatever pause it names (`MishkaAutomation.Memory.Run`).

  ## The cache

  A version never changes, so its plan is kept in `:persistent_term` under
  `{MishkaAutomation.Memory, version_id}` (`put/1`, `fetch/1`): a lookup copies nothing. It is
  put when a memory version is published, for every live memory version as a node starts
  (`warm/0`), and on first use; `fetch/1` builds it once, with one read of the version. A
  superseded version's plan is retired as its workflow's next one is kept, or as its workflow is
  moved to durable runs, archived or deleted (`retire/1`), and erased a minute later, one a minute
  (`sweep/1`), since `:persistent_term.erase/1` makes every process scan its heap.

  ## Prepared once

  A step type with `c:MishkaAutomation.StepType.prepared/1` does its own work once, as the plan is
  built (a script's parsed code), and a run hands it to the step as `params.prepared`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Guard.{Ahead, Trusted}
  alias MishkaAutomation.{Plugins, Schema, Script, StepType}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.{Definition, Parts}

  @kept MishkaAutomation.Memory.Plan.Kept
  @plan_event [:mishka_cms, :automation_memory, :plan]
  @starts ~w(webhook event manual)
  @groups ~w(fan_out for_each join)
  @waits ~w(approval question recover caught)
  @retries 2

  @enforce_keys [:version_id, :workflow_id, :site_id, :steps, :edges, :entries]
  defstruct [
    :version_id,
    :workflow_id,
    :site_id,
    :steps,
    :edges,
    :entries,
    :starts,
    :limits,
    :memory,
    :inputs,
    knowledge: %{},
    types: [],
    lua?: false,
    min_level: 1
  ]

  @typedoc "A finding: what may not run in memory, and where."
  @type finding :: %{
          required(:rule) => String.t(),
          required(:message) => String.t(),
          optional(:step) => String.t(),
          optional(:group) => String.t(),
          optional(:trigger) => String.t(),
          optional(:edge) => {String.t(), String.t()}
        }

  @type t :: %__MODULE__{}

  @doc "The most tries a memory run gives a failed step: 2, the second at once."
  @spec retries() :: pos_integer()
  def retries, do: @retries

  @doc """
  What in `definition` (a dumped definition, string keys) may not run in memory on `site_id`
  (`findings/2`'s table). `opts`: `:level`, the workflow's level (the definition's when not
  given), `:retry`, a map of a step id to its own retry as the draft keeps it, and `:workflow_id`, whose trusted webhooks
  count (`MishkaAutomation.Guard.Trusted`).
  """
  @spec findings(map(), String.t() | nil, keyword()) :: [finding()]
  def findings(definition, site_id, opts \\ []) do
    limits = Defaults.memory(site_id)
    level = opts[:level] || get_in(definition, ["limits", "level"]) || 1
    steps = List.wrap(definition["steps"])

    triggers(definition) ++
      groups(steps, definition) ++
      Enum.flat_map(steps, &step(&1, limits, level, site_id, opts[:retry] || %{})) ++
      outside_words(steps, definition, site_id, opts[:workflow_id]) ++
      loops(definition, limits)
  end

  defp outside_words(steps, definition, site_id, workflow_id) do
    held = Ahead.held(definition, site_id, Trusted.of(definition, site_id, workflow_id))

    for %{"id" => id} = step <- steps,
        is_map_key(held, id),
        do:
          found(
            "memory_outside_words",
            step,
            gettext(
              "It may send on words that came from outside the site. A person looks at that first, and nobody is there in a memory run: make this workflow durable, or give it a sorted answer instead."
            )
          )
  end

  defp triggers(definition) do
    for trigger <- List.wrap(definition["triggers"]), trigger["type"] not in @starts do
      %{
        rule: "memory_trigger",
        trigger: trigger["key"],
        message:
          gettext(
            "A memory workflow starts from a webhook, a CMS event or by hand: a schedule or a signal needs rows."
          )
      }
    end
  end

  defp groups(steps, definition) do
    modes =
      for group <- List.wrap(definition["groups"]), into: %{}, do: {group["key"], group["mode"]}

    together =
      for {key, mode} <- modes, mode in ["together", "for_each"], do: key

    made =
      for step <- steps, step["type"] in @groups, step["group"] not in together, uniq: true do
        step["group"] || step["id"]
      end

    for key <- Enum.uniq(together ++ made),
        do: %{rule: "memory_group", group: Parts.group_of(key), message: group_message(key)}
  end

  defp group_message(key) do
    case Parts.ways?(key) do
      true ->
        gettext("Ways at the same time do not run in memory yet: keep one way out of this group.")

      false ->
        gettext(
          "A together or for-each group does not run in memory yet: keep its steps in order."
        )
    end
  end

  defp step(step, limits, level, site_id, retries) do
    cond do
      step["type"] in @groups ->
        []

      waits?(step, limits) ->
        [found("memory_waits", step, waits_message(step, limits))]

      true ->
        typed(StepType.memory(step), step) ++
          asks(step, level, site_id) ++
          script(step, site_id) ++
          number(step) ++
          retry(step, retries[step["id"]], limits)
    end
  end

  defp waits?(%{"type" => type}, _limits) when type in @waits, do: true

  defp waits?(%{"type" => "delay", "settings" => settings}, limits) do
    seconds = (settings || %{})["seconds"]
    is_integer(seconds) and seconds * 1000 > limits.max_delay_ms
  end

  defp waits?(%{"type" => type}, _limits) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind == :human
      :error -> false
    end
  end

  defp waits_message(%{"type" => "delay"}, limits),
    do:
      gettext(
        "A memory run waits at most {$seconds} s: wait less, or make this workflow durable.",
        seconds: div(limits.max_delay_ms, 1000)
      )

  defp waits_message(_step, _limits),
    do:
      gettext(
        "This step waits for a person or a card, which a memory run cannot: make this workflow durable."
      )

  defp typed(true, _step), do: []
  defp typed({false, why}, step), do: [found("memory_step_type", step, why)]

  defp asks(step, level, site_id) do
    case Gate.decide(level, Gate.of(step, site_id), false) do
      :ask ->
        [
          found(
            "memory_asks",
            step,
            gettext(
              "At level {$level} a person is asked before this step, and nobody is there in a memory run: raise the level.",
              level: level
            )
          )
        ]

      _runs ->
        []
    end
  end

  defp script(%{"type" => "script.lua", "settings" => settings} = step, site_id) do
    code = (settings || %{})["code"]

    cond do
      not Script.enabled?(site_id) ->
        [found("memory_script", step, gettext("This site turned Lua off."))]

      is_binary(code) and calls_action?(code) ->
        [
          found(
            "memory_script",
            step,
            gettext(
              "A memory run's script calls no action: it reads input() and settings() only."
            )
          )
        ]

      true ->
        []
    end
  end

  defp script(_step, _site_id), do: []

  defp number(step) do
    case Enum.any?(Definition.uses(step), fn {path, _at} -> path == "run.number" end) do
      true ->
        [
          found(
            "memory_number",
            step,
            gettext("It reads run.number, and a memory run has no number.")
          )
        ]

      false ->
        []
    end
  end

  defp calls_action?(code) do
    case Script.refused_calls(code, []) do
      {:ok, refused} -> Enum.any?(refused, &(&1.kind == :action))
      :error -> false
    end
  end

  defp retry(step, %{} = own, limits) do
    pause = own["backoff_seconds"]
    tries = own["max_attempts"] || 1

    case is_integer(pause) and tries > 1 and pause * 1000 > limits.max_delay_ms do
      true ->
        [
          found(
            "memory_retry",
            step,
            gettext(
              "It waits {$seconds} s before trying again; a memory run tries again at once, at most twice.",
              seconds: pause
            )
          )
        ]

      false ->
        []
    end
  end

  defp retry(_step, _own, _limits), do: []

  defp loops(definition, limits) do
    for edge <- List.wrap(definition["edges"]),
        is_integer(edge["max_visits"]) and edge["max_visits"] > limits.max_loops do
      %{
        rule: "memory_loop",
        edge: {edge["from"], edge["to"]},
        step: edge["from"],
        message:
          gettext("A memory run goes round a loop at most {$cap} times.", cap: limits.max_loops)
      }
    end
  end

  defp found(rule, step, message), do: %{rule: rule, step: step["id"], message: message}

  @doc """
  The plan of `version` (a `MishkaAutomation.Version` with its `definition`, `site_id` and
  `workflow_id`), or `{:error, findings}` when it may not run in memory. Its `min_level` is the
  lowest workflow level at which no step asks a person, so a start at a lower level is refused.
  """
  @spec build(map()) :: {:ok, t()} | {:error, [finding()]}
  def build(%{definition: definition, site_id: site_id} = version) do
    with [] <- findings(definition, site_id, level: 4),
         {:ok, steps} <- prepared_steps(List.wrap(definition["steps"])),
         {:ok, inputs} <- inputs(definition["inputs"]) do
      {:ok, %{plan(version, definition, site_id, steps) | inputs: inputs}}
    else
      {:error, _found} = refused -> refused
      found -> {:error, found}
    end
  end

  defp prepared_steps(steps) do
    Enum.reduce_while(steps, {:ok, %{}}, fn step, {:ok, done} ->
      case prepared(step) do
        {:ok, ready} -> {:cont, {:ok, Map.put(done, ready.id, ready)}}
        {:error, found} -> {:halt, {:error, [found]}}
      end
    end)
  end

  defp plan(version, definition, site_id, steps) do
    %__MODULE__{
      version_id: version.id,
      workflow_id: version.workflow_id,
      site_id: site_id,
      steps: steps,
      edges: Map.new(List.wrap(definition["edges"]), &{{&1["from"], &1["on"]}, edge(&1)}),
      entries: Map.new(List.wrap(definition["triggers"]), &{&1["key"], &1["entry"]}),
      starts: Map.new(List.wrap(definition["triggers"]), &{&1["key"], &1["type"]}),
      limits: definition["limits"] || %{},
      memory: options(get_in(definition, ["limits", "memory"])),
      knowledge: definition["knowledge"] || %{},
      types: steps |> Map.values() |> Enum.map(& &1.type) |> Enum.uniq(),
      lua?: Enum.any?(Map.values(steps), &(&1.module == MishkaAutomation.StepType.Script)),
      min_level: min_level(Map.values(steps), site_id)
    }
  end

  # The workflow's own input shape, built once, so a start only reads it.
  defp inputs(nil), do: {:ok, nil}

  defp inputs(stored) do
    with {:error, _errors} <- Schema.builder(stored),
         do:
           {:error,
            [
              %{
                rule: "memory_inputs",
                message: gettext("What it is started with no longer builds.")
              }
            ]}
  end

  defp prepared(step) do
    with {:ok, module} <- Plugins.fetch(:step_types, step["type"]),
         {:ok, settings} <- settings(Plugins.values(module).settings, step["settings"]) do
      {:ok, ready(step, module, settings)}
    else
      _broken ->
        {:error, found("memory_step_type", step, gettext("The step's settings no longer build."))}
    end
  end

  defp ready(step, module, settings) do
    retry = step["retry"] || %{}

    %{
      id: step["id"],
      name: step["name"] || step["id"],
      type: step["type"],
      module: module,
      settings: settings,
      prepared: prepare(module, settings),
      step: step,
      tries: min(retry["max_attempts"] || 1, @retries),
      unsafe: StepType.repeat(step) == :unsafe,
      keep_rounds: step["keep_rounds"] == true
    }
  end

  defp prepare(module, settings) do
    case function_exported?(module, :prepared, 1) do
      true -> module.prepared(settings)
      false -> nil
    end
  end

  defp settings(nil, _stored), do: {:ok, nil}
  defp settings(module, stored), do: module.builder(stored || %{})

  defp edge(edge),
    do: %{
      to: edge["to"],
      on: edge["on"],
      max_visits: edge["max_visits"],
      exhausted_to: edge["exhausted_to"],
      ends_at_cap: edge["ends_at_cap"] == true
    }

  defp options(%{} = memory),
    do: %{
      on_full: memory["on_full"] || "reject",
      keep_failures: memory["keep_failures"] || 50,
      keep_failure_input: memory["keep_failure_input"] == true,
      sample_every: memory["sample_every"] || 1000,
      step_events: memory["step_events"] == true
    }

  defp options(_none), do: options(%{})

  defp min_level(steps, site_id) do
    facts = Enum.map(steps, &Gate.of(&1.step, site_id))

    Enum.find(1..4, 4, fn level ->
      Enum.all?(facts, &(Gate.decide(level, &1, false) != :ask))
    end)
  end

  @doc "The kept plan of `version_id`, or nil."
  @spec cached(String.t()) :: t() | nil
  def cached(version_id), do: :persistent_term.get({MishkaAutomation.Memory, version_id}, nil)

  @doc """
  The plan of `version_id`: the kept one, else built from the version (one read) and kept.
  `{:error, :not_memory_capable}` when it does not build, `{:error, :not_found}` when there is
  no such version.
  """
  @spec fetch(String.t()) :: {:ok, t()} | {:error, :not_memory_capable | :not_found}
  def fetch(version_id) do
    case cached(version_id) do
      %__MODULE__{} = plan -> {:ok, plan}
      nil -> version_id |> read() |> built()
    end
  end

  defp read(version_id) do
    Ash.get(MishkaAutomation.Version, version_id, action: :read_any, authorize?: false)
  end

  defp built({:ok, version}) do
    case build(version) do
      {:ok, plan} -> {:ok, put(plan)}
      {:error, _found} -> {:error, :not_memory_capable}
    end
  end

  defp built(_missing), do: {:error, :not_found}

  @doc """
  Builds and keeps the plan of every live memory version of every site, in one read: a node does
  it as it starts (`MishkaAutomation.Memory.Triggers`), so the first call after a deploy builds
  nothing (`MishkaAutomation.Memory.Warm`, once the repo runs). Answers how many it kept, or the
  read's error.
  """
  @spec warm() :: {:ok, non_neg_integer()} | {:error, term()}
  def warm do
    MishkaAutomation.Version
    |> Ash.Query.for_read(:read_any)
    |> Ash.Query.filter(
      workflow.live_version_id == id and workflow.live_mode == :memory and
        workflow.state == :active
    )
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, versions} -> {:ok, Enum.count(versions, &match?({:ok, _plan}, built({:ok, &1})))}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Keeps `plan` for its version and answers it, and tells
  `[:mishka_cms, :automation_memory, :plan, :kept]` with `%{count: 1}` and its `version_id`. The
  version its workflow had kept before is marked retired as of now, and `sweep/1` erases it once
  its runs have ended; a retired version kept again is not retired.
  """
  @spec put(t()) :: t()
  def put(%__MODULE__{version_id: id, workflow_id: workflow_id} = plan) do
    :persistent_term.put({MishkaAutomation.Memory, id}, plan)
    retire(:ets.lookup(@kept, {:live, workflow_id}), id)
    :ets.insert(@kept, {{:live, workflow_id}, id})
    :ets.delete(@kept, {:retired, id})
    :telemetry.execute(@plan_event ++ [:kept], %{count: 1}, %{version_id: id})
    plan
  end

  defp retire([{_live, old}], id) when old != id, do: retired(old)

  defp retire(_kept, _id), do: true

  @doc """
  Retires the plan `workflow_id` keeps on this node, when it has one: its workflow was moved to
  durable runs, archived or deleted (`MishkaAutomation.Resources.Notifiers.MemoryNotices`, on
  every node through `MishkaAutomation.Memory.Keeper`). `sweep/1` erases it later, as a
  superseded one.
  """
  @spec retire(String.t()) :: true
  def retire(workflow_id) do
    case :ets.take(@kept, {:live, workflow_id}) do
      [{_live, id}] -> retired(id)
      [] -> true
    end
  end

  # When, and in which order: two retired in one millisecond are erased in the order they were.
  defp retired(id) do
    at = {System.monotonic_time(:millisecond), :erlang.unique_integer([:monotonic])}
    :ets.insert(@kept, {{:retired, id}, at})
  end

  @doc """
  Erases one plan retired more than `grace_ms` ago, the oldest, and answers how many it erased (0
  or 1), telling `[:mishka_cms, :automation_memory, :plan, :erased]` with its `version_id`. One a
  call, since each `:persistent_term.erase/1` is a pass over every process; a person's publish
  retires a plan, so they never pile up. `MishkaAutomation.Memory.Keeper` calls it each minute
  with a grace of a minute, longer than a memory run may take.
  """
  @spec sweep(non_neg_integer()) :: 0 | 1
  def sweep(grace_ms) do
    old = System.monotonic_time(:millisecond) - grace_ms

    @kept
    |> :ets.select([
      {{{:retired, :"$1"}, {:"$2", :"$3"}}, [{:<, :"$2", old}], [{{:"$2", :"$3", :"$1"}}]}
    ])
    |> Enum.min(fn -> nil end)
    |> erase()
  end

  defp erase(nil), do: 0

  defp erase({_retired_at, _order, id}) do
    forget(id)
    :ets.delete(@kept, {:retired, id})
    :telemetry.execute(@plan_event ++ [:erased], %{count: 1}, %{version_id: id})
    1
  end

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@kept, [:named_table, :public, :set])
    :ok
  end

  @doc "How many workflows' live plans this node keeps."
  @spec count() :: non_neg_integer()
  def count, do: :ets.select_count(@kept, [{{{:live, :_}, :_}, [], [true]}])

  @doc """
  Erases the kept plan of `version_id`. `:persistent_term.erase/1` makes every process scan its
  heap, so a superseded version's plan is erased once its runs ended, not on each publish.
  """
  @spec forget(String.t()) :: :ok
  def forget(version_id) do
    _erased = :persistent_term.erase({MishkaAutomation.Memory, version_id})
    :ok
  end
end
