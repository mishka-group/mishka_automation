# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Definition do
  @moduledoc """
  A whole workflow as one guarded shape: what the Builder edits and what a version freezes.

  ```text
  Definition
  ├── meta      name, description, tags
  ├── triggers  1 to 20 ways in, the first the main start (MishkaAutomation.Workflow.Trigger)
  ├── inputs    an admin-made shape, or none             (MishkaAutomation.Schema)
  ├── steps     id, type, name, settings by step type,   (MishkaAutomation.Workflow.Step)
  │             retry, timeout, position on the canvas
  ├── edges     from, to, on, max_visits                 (MishkaAutomation.Workflow.Edge)
  ├── limits    autonomy level, run time, step count, cost, run mode (durable or memory)
  ├── knowledge the memories its Knowledge steps read and the one they keep notes in
  ├── groups    the Builder's groups the steps came from   (MishkaAutomation.Workflow.Draft.Group)
  ├── pipes     the Builder's pipes the edges came from    (MishkaAutomation.Workflow.Draft.Pipe)
  └── metadata  free-form, keys kept as given
  ```

  The Builder edits a `MishkaAutomation.Workflow.Draft` and compiles it to this shape
  (`MishkaAutomation.Workflow.Draft.compile/1`); `groups` and `pipes` are kept beside the compiled
  steps and edges, so a version gives the Builder its picture back. The engine reads only steps
  and edges.

  **One way in.** The Builder, a template, an import, the assistant, an MCP tool and a test make a
  definition only through `builder/1`, so the same rules and the same errors hold everywhere
  (`docs/agents/guarded-struct.md`). The engine reads only a built definition; a version stores
  `dump/1` of it, and `builder/1` of that gives the same definition back.

  **The graph rules are part of the shape** (its main validator):

    * at least one trigger, at most 20, each one start known by its key: the main one's is
      `"trigger"` (filled when left out), every other one names its own, no two the same;
    * every start has an entry step that exists (`entry`); the main one's is the first step
      when left out, so a run by hand starts there (`start/1`);
    * at least one step, at most 500, ids unique;
    * every step's type is registered, and its settings build with that type's settings module
      and pass its `check_settings/1`; its sandbox choice, if any, is one its type allows
      (`MishkaAutomation.Engine.Sandbox.check_choice/3`);
    * every edge joins two steps that exist, on an outcome its step type has (or `error`), and
      one outcome of one step leads to one place, except from a `fan_out` step, whose edges all
      go on at once;
    * every step can be reached from some start's entry;
    * every loop has an edge with `max_visits`, so no run goes round forever;
    * a condition rule reads `input`, `steps.<id>` of a step that exists, `trigger.start`,
      `trigger.type` or `run.number`, judged even while other parts do not build (`path_errors/1`);
    * a step reads only what its run has passed: for each start, a step its line (`line/2`)
      reaches never reads `steps.<id>` (a Choose a path rule, or a for-each step's `items`) of a
      step that line never reaches, said on the step as "Step 5 reads Step 2, but runs from
      Refunds never pass Step 2." (`rule: "line_read"`, the start named by its start group,
      `MishkaAutomation.Workflow.Draft.start_names/2`). A step its own line reaches is read as
      before, even on a path a run may skip, so a workflow with one start never meets this rule;
      judged once the edges, the reach and the loops are sound;
    * a step a CMS event's start reaches reads under `input.` only what that event hands: when
      the event's fields are known (`MishkaAutomation.Triggers.Events.field_paths/1`), a rule or a
      for-each that reads `input.order.nonsense` is refused as "Step 5 reads input.order.nonsense,
      but Shop: an order is paid hands no such field." (`rule: "input_field"`). A start that
      gathers (`MishkaAutomation.Triggers.Gather`) hands `input.items` and nothing else.

  An error of a trigger, a step or an edge carries `:trigger` (its place, from 1), `:step` (the
  step's id, or its place from 1 when it has no id yet) or `:edge` (its place, from 1) beside
  guarded_struct's keys, so the Builder shows it on that trigger, step or edge. Its sentence
  names a step by its name, or by its id when it has none.

  Every part is built by the main validator: guarded_struct hands it only the plain keys given,
  and builds a `sub_field` default only when the key was sent (`docs/agents/guarded-struct.md`).
  A loop is found by Kahn's order over the edges without `max_visits`: if it cannot order every
  step, a cycle has no capped edge.
  """

  use GuardedStruct
  alias MishkaAutomation.Engine.{Branches, Origin}
  alias MishkaAutomation.Evals.{Findings, Grader, Packs}
  alias MishkaAutomation.Evals.Page.RuleRows
  alias MishkaAutomation.PipeKind
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Triggers.{Events, Gather, OnlyWhen}
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]
  import MishkaAutomation.Workflow.Helpers, only: [checked: 2, error: 2, error: 3, found: 1]

  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.Schema
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Page.Fields
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.{Draft, Edge, Handed, Parts, Step, Trigger}
  alias MishkaCmsCore.Localized

  @max_steps 500
  @max_triggers 20
  @main_key Trigger.main_key()

  defmodule Meta do
    @moduledoc "The name, description and tags of a workflow."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :name, String.t(),
        enforce: true,
        derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

      field :description, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=2000])"

      field :tags, list(),
        default: [],
        derives:
          "sanitize(each=[trim, downcase], reject_empty, uniq) validate(list, max_len=20, each=[string, max_len=40])"
    end
  end

  defmodule Limits do
    @moduledoc "How far one run of a workflow may go."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :level, integer(),
        default: 1,
        derives: "validate(integer, min_len=1, max_len=4)",
        doc: "The autonomy level, 1 (asks before every step) to 4 (runs alone)."

      field :max_run_seconds, integer(),
        derives: "validate(optional=[integer, min_len=0, max_len=2592000])",
        doc:
          "How long a run may take, up to 30 days; `0` is no limit, and empty takes the site's (`MishkaAutomation.Settings.Defaults.run_limit/2`)."

      field :max_steps, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=100000])",
        doc:
          "How many step runs one run may make, loops, retries and every item of a for-each included. Empty: 1,000 on the run's own line, and what a for-each makes is held by its items limit (`MishkaAutomation.Engine.Limits.step_runs/1`)."

      field :max_cost, number(),
        derives: "validate(optional=[number, min_len=0, max_len=1000000])",
        doc:
          "The most one run may spend on paid calls, in US dollars; `0` lets nothing that costs run, and empty is no limit (`MishkaAutomation.Spend.GroupCap`)."

      field :max_parallel, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=1000])",
        doc:
          "How many branches of a group run at once, unless the group says; the app's when empty."

      field :max_items, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=1000000])",
        doc: "How long a for-each list may be, unless the group says; the app's when empty."

      field :max_depth, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=20])",
        doc: "How many groups a step may sit inside; the app's when empty."

      field :max_branches, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=10000000])",
        doc: "How many branch rows one run may make, every gate together; the app's when empty."

      field :step_seconds, integer(),
        derives: "validate(optional=[integer, min_len=0, max_len=31536000])",
        doc:
          "How long a step may run over all its calls, unless it says itself; `0` is no limit, empty is 300."

      field :loop_default, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=100])",
        doc: "The cap a new loop of this workflow starts with; the app's when empty."

      field :group_defaults, map(),
        derives: "validate(optional=[map])",
        doc:
          "Rules every group of this workflow takes when it sets none (`MishkaAutomation.Workflow.GroupRules`)."

      field :run_mode, String.t(),
        default: "durable",
        derives: "sanitize(trim, downcase) validate(enum=String[durable::memory])",
        doc:
          "How its runs run: `durable` (rows, jobs, waits) or `memory` (one task, no row; `MishkaAutomation.Memory`, ADR 0017)."

      sub_field :memory, struct(),
        doc:
          "How a memory run is kept and refused; nil takes every default (`MishkaAutomation.Memory.Plan`)." do
        field :on_full, String.t(),
          default: "reject",
          derives: "sanitize(trim, downcase) validate(enum=String[reject::spill])",
          doc:
            "What a start the limits refuse does: `reject` (counted, dropped) or `spill` (a durable run)."

        field :keep_failures, integer(),
          default: 50,
          derives: "validate(integer, min_len=1, max_len=200)",
          doc: "How many of its last failures this node keeps in memory."

        field :keep_failure_input, boolean(),
          default: false,
          derives: "validate(boolean)",
          doc: "Whether a kept failure keeps the run's input too (personal data held in memory)."

        field :sample_every, integer(),
          default: 1000,
          derives: "validate(integer, min_len=1, max_len=1000000)",
          doc: "One run in this many is written down as a real run row."

        field :step_events, boolean(),
          default: false,
          derives: "validate(boolean)",
          doc: "Whether each step sends its own telemetry event (a debug option)."
      end
    end
  end

  defmodule Knowledge do
    @moduledoc """
    The memories a workflow's Knowledge steps read and the one they keep notes in (#241):
    `reads`, the memories its searches look in (none named: every memory the run's person may
    read), and `writes`, the memory its notes go to (none named: its project's memory). A step
    may narrow what it reads and name another memory to write in
    (`MishkaAutomation.Knowledge.RunReaders`); the person's own rights hold either way.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :reads, list(String.t()),
        default: [],
        derives: "sanitize(uniq) validate(list, max_len=50, each=[uuid])",
        doc: "The ids of the memories its searches read; none is every one the run may read."

      field :writes, String.t(),
        derives: "validate(optional=[uuid])",
        doc: "The id of the memory its notes go to; none is its project's memory."
    end
  end

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :meta, map(),
      default: %{},
      doc: "Name, description and tags, built with `MishkaAutomation.Workflow.Definition.Meta`."

    field :triggers, list(),
      enforce: true,
      doc:
        "Each built with `MishkaAutomation.Workflow.Trigger.build/1`; the first is the main start."

    field :inputs, struct(),
      struct: Schema,
      doc: "What a person or a caller gives when a run starts; none when `nil`."

    field :steps, list(),
      enforce: true,
      derives: "validate(list, not_empty, max_len=500)",
      doc: "Each built with `MishkaAutomation.Workflow.Step`, its settings with its step type."

    field :edges, list(),
      default: [],
      derives: "validate(list, max_len=2000)",
      doc: "Each built with `MishkaAutomation.Workflow.Edge`."

    field :limits, map(),
      default: %{},
      doc: "Built with `MishkaAutomation.Workflow.Definition.Limits`; every limit has a default."

    field :knowledge, map(),
      default: %{},
      doc:
        "Built with `MishkaAutomation.Workflow.Definition.Knowledge`; none named reads every memory."

    field :groups, list(),
      default: [],
      doc: "Each built with `MishkaAutomation.Workflow.Draft.Group`."

    field :pipes, list(),
      default: [],
      doc: "Each built with `MishkaAutomation.Workflow.Draft.Pipe`."

    dynamic_field :metadata
  end

  @doc """
  What a version stores in its JSON column: string keys and plain values, no structs. Reading it
  back with `builder/1` gives the same definition, which the round-trip test holds.
  """
  @spec dump(t()) :: map()
  def dump(%__MODULE__{} = definition), do: Shapes.to_data(definition)

  @doc """
  A stored definition as a publish would store it now. A version keeps the shape of the day it was
  published, so one from before an update has none of the fields that came with it, and is unlike any
  definition built after it though nobody changed the workflow. What compares two of them compares
  them in this shape. One that no longer builds is given back as it is. No query.
  """
  @spec today(map()) :: map()
  def today(stored) when is_map(stored) do
    case builder(stored) do
      {:ok, definition} -> dump(definition)
      {:error, _problems} -> stored
    end
  end

  @doc "The first step, the main start's entry: a run by hand starts there, so the Builder draws it as the start."
  @spec start(t()) :: Step.t()
  def start(%__MODULE__{steps: [first | _]}), do: first

  @doc """
  The entry step of the start `key` (`nil` is the main one's): where a run from that trigger
  begins. `nil` when the definition has no such start.
  """
  @spec start(t(), String.t() | nil) :: Step.t() | nil
  def start(%__MODULE__{steps: steps} = definition, key) do
    case trigger(definition, key) do
      %Trigger{entry: entry} when is_binary(entry) -> Enum.find(steps, &(&1.id == entry))
      _none -> nil
    end
  end

  @doc "The trigger of the start `key` (`nil` is the main one's), or `nil` when there is none."
  @spec trigger(t(), String.t() | nil) :: Trigger.t() | nil
  def trigger(definition, nil), do: trigger(definition, @main_key)
  def trigger(%__MODULE__{triggers: triggers}, key), do: Enum.find(triggers, &(&1.key == key))

  @doc """
  The ids of the steps a run from the start `key` (`nil` is the main one's) may reach from its
  entry, along every edge and every loop's way out: that start's line. Empty when there is no
  such start.
  """
  @spec line(t(), String.t() | nil) :: MapSet.t(String.t())
  def line(%__MODULE__{edges: edges} = definition, key) do
    case start(definition, key) do
      %Step{id: id} -> reach(pairs(edges), [id])
      nil -> MapSet.new()
    end
  end

  @doc "The ids of the steps that lead to the step `id`, the nearest first."
  @spec before(t(), String.t()) :: [String.t()]
  def before(%__MODULE__{edges: edges}, id), do: before(edges, [id], MapSet.new([id]), [])

  defp before(_edges, [], _seen, found), do: found

  defp before(edges, [id | queue], seen, found) do
    sources = Enum.uniq(for %{from: from, to: ^id} <- edges, from not in seen, do: from)
    before(edges, queue ++ sources, Enum.into(sources, seen), found ++ sources)
  end

  @doc """
  Everything reached from the ids `from` along `pairs` (`{from, to}`), `from` included: the walk
  `line/2`, a definition's reachability and `MishkaAutomation.Workflow.Draft.lines/1` share.
  """
  @spec reach([{String.t(), String.t()}], [String.t()]) :: MapSet.t(String.t())
  def reach(pairs, from) do
    next = Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))
    walk(from, next, MapSet.new(from))
  end

  @doc false
  @spec pairs([Edge.t()]) :: [{String.t(), String.t()}]
  def pairs(edges) do
    exhausted = for %{exhausted_to: to} = edge when is_binary(to) <- edges, do: {edge.from, to}
    Enum.map(edges, &{&1.from, &1.to}) ++ exhausted
  end

  @doc false
  def check(attrs) do
    paths = attrs |> Map.get(:steps) |> path_errors()

    case build_parts(attrs) do
      {:ok, %{steps: steps, edges: edges} = parts} ->
        by_id = Map.new(steps, &{&1.id, &1})
        triggers = entered(parts.triggers, steps)
        entries = for %{entry: id} <- triggers, Map.has_key?(by_id, id), do: id

        graph = edges |> check_edges(by_id) |> walked(steps, edges, entries)

        graph
        |> Kernel.++(line_reads(graph, %{parts | triggers: triggers}, by_id))
        |> Kernel.++(input_reads(graph, %{parts | triggers: triggers}))
        |> Kernel.++(entry_errors(triggers, parts.groups, by_id))
        |> Kernel.++(paths)
        |> checked(Map.merge(attrs, %{parts | triggers: triggers}))

      {:error, errors, built} ->
        {:error, errors ++ beside(built, attrs) ++ paths}
    end
  end

  # What the graph says while another part does not build: a start without its event hides no
  # missing Join. With steps and edges built that is every rule of the graph; with a step whose
  # settings miss something, the rules that read none.
  defp beside(%{steps: steps, edges: edges}, attrs) do
    by_id = Map.new(steps, &{&1.id, &1})
    edges |> check_edges(by_id) |> walked(steps, edges, raw_entries(attrs, steps))
  end

  defp beside(built, attrs) do
    raws = attrs |> Map.get(:steps) |> List.wrap()
    steps = for raw when is_map(raw) <- raws, {:ok, step} <- [Step.builder(raw)], do: step
    edges = Map.get(built, :edges)

    case edges != nil and steps != [] and length(steps) == length(raws) and joined?(edges, steps) do
      true -> walked(:ok, steps, edges, raw_entries(attrs, steps))
      false -> steps |> check_joins() |> found()
    end
  end

  # Every edge goes from a step to a step, and no two steps share an id.
  defp joined?(edges, steps) do
    ids = MapSet.new(steps, & &1.id)

    MapSet.size(ids) == length(steps) and
      Enum.all?(pairs(edges), fn {from, to} -> from in ids and to in ids end)
  end

  # Where the starts enter, read from starts that may not build: the main one at the first step
  # when it names none, as `entered/2` says.
  defp raw_entries(attrs, [first | _steps]) do
    [main | others] =
      for raw <- attrs |> Map.get(:triggers) |> starts_of(),
          do: is_map(raw) && Shapes.to_data(raw)["entry"]

    Enum.filter([main || first.id | others], &is_binary/1)
  end

  defp starts_of([_main | _others] = triggers), do: triggers
  defp starts_of(_none), do: [%{}]

  # Every part is built, so each one's errors are said at once, with the parts that did build
  # beside them.
  defp build_parts(attrs) do
    built = [
      meta: part(attrs, :meta, __MODULE__.Meta),
      limits: part(attrs, :limits, __MODULE__.Limits),
      knowledge: part(attrs, :knowledge, __MODULE__.Knowledge),
      triggers: build_triggers(Map.get(attrs, :triggers)),
      steps: build_steps(Map.get(attrs, :steps)),
      edges: build_edges(Map.get(attrs, :edges) || []),
      groups: Draft.build_kept(Map.get(attrs, :groups), :groups),
      pipes: Draft.build_kept(Map.get(attrs, :pipes), :pipes)
    ]

    parts = for {key, {:ok, part}} <- built, into: %{}, do: {key, part}

    case Enum.flat_map(built, fn {_key, result} -> found(result) end) do
      [] -> {:ok, parts}
      errors -> {:error, errors, parts}
    end
  end

  # A run is only walked along edges that are all sound.
  defp walked(:ok, steps, edges, entries),
    do:
      Enum.flat_map(
        [check_reachable(steps, edges, entries), check_loops(steps, edges), check_joins(steps)],
        &found/1
      )

  defp walked({:error, errors}, _steps, _edges, _entries), do: errors

  # The main start's key and entry, when left out: `"trigger"` and the first step.
  defp entered([main | others], [first | _steps]),
    do: [%{main | key: Trigger.main_key(), entry: main.entry || first.id} | others]

  # A start is called by its group's name, as the canvas calls it.
  defp entry_errors(triggers, groups, by_id) do
    triggers
    |> Draft.start_names(groups)
    |> Enum.zip_with(triggers, fn {_key, name}, trigger -> {name, trigger} end)
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {{name, trigger}, n} -> found(entry_error(trigger, {name, n}, by_id)) end)
  end

  defp entry_error(%{entry: nil}, {name, n}, _by_id),
    do:
      error(
        :triggers,
        gettext("\"{$start}\" has no step to start at.", start: name),
        trigger: n
      )

  defp entry_error(%{entry: id}, {name, n}, by_id) when not is_map_key(by_id, id),
    do:
      error(
        :triggers,
        gettext("\"{$start}\" starts at {$id}, which is not a step.", start: name, id: id),
        trigger: n
      )

  defp entry_error(_trigger, _start, _by_id), do: nil

  @doc """
  Builds one part of a shape with its own module: the built part as it is, or a map (or nothing,
  for a part whose every field has a default) through `module.builder/1`. An error is a
  `:sub_field` error at `key` that holds the part's own errors.
  """
  @spec part(map(), atom(), module()) :: {:ok, struct()} | {:error, [map()]}
  def part(attrs, key, module), do: build_part(Map.get(attrs, key), key, module)

  defp build_part(%module{} = built, _key, module), do: {:ok, built}

  defp build_part(value, key, module) when is_map(value) or is_nil(value) do
    value
    |> Kernel.||(%{})
    |> module.builder()
    |> part_errors(key, module)
  end

  defp build_part(_value, key, _module),
    do: error(key, gettext("This part must be a map."), action: :map)

  defp part_errors({:ok, built}, _key, _module), do: {:ok, built}

  defp part_errors({:error, errors}, key, module) do
    [first | _] = errors = errors |> List.wrap() |> Fields.plain(module, module)
    {:error, [%{field: key, action: :sub_field, errors: errors, message: first[:message]}]}
  end

  defp build_triggers(triggers) when is_list(triggers) and length(triggers) in 1..@max_triggers do
    with {:ok, built} <- triggers |> Shapes.build_all(&Trigger.build/1) |> placed(:trigger) do
      starts(built)
    end
  end

  defp build_triggers(triggers) when is_list(triggers) and triggers != [],
    do: error(:triggers, gettext("A workflow has at most {$max} triggers.", max: @max_triggers))

  defp build_triggers(_triggers),
    do: error(:triggers, gettext("A workflow needs at least one trigger."))

  @doc """
  The errors of the keys of a workflow's triggers, built or as stored, the main one first: its
  key is `"trigger"` or left out, every other one has its own, and no two are the same. Each
  carries the trigger's place (`:trigger`). `MishkaAutomation.Workflow.Draft` asks it too.
  """
  @spec key_errors([map()]) :: [map()]
  def key_errors(triggers) when is_list(triggers) do
    keyed =
      triggers |> Enum.with_index(1) |> Enum.map(fn {raw, n} -> {Trigger.key(raw, n), n} end)

    keys = for {key, _n} <- keyed, is_binary(key), do: key

    Enum.flat_map(keyed, &found(key_error(&1))) ++
      Enum.flat_map(Enum.uniq(keys -- Enum.uniq(keys)), &found(twice(&1)))
  end

  def key_errors(_triggers), do: []

  defp key_error({nil, n}),
    do: error(:triggers, gettext("Trigger {$n} has no key.", n: n), trigger: n)

  defp key_error({key, 1}) when key != @main_key,
    do:
      error(:triggers, gettext("The first trigger's key is {$key}.", key: @main_key), trigger: 1)

  defp key_error(_keyed), do: nil

  defp twice(key),
    do: error(:triggers, gettext("Two triggers have the key {$key}.", key: key))

  defp starts(triggers), do: triggers |> key_errors() |> checked(triggers)

  defp build_steps(steps) when is_list(steps) and length(steps) in 1..@max_steps do
    with {:ok, built} <- steps |> Shapes.build_all(&build_step/1) |> placed(:step) do
      unique_ids(built)
    end
  end

  defp build_steps(steps) when is_list(steps) and steps != [],
    do: error(:steps, gettext("A workflow has at most {$max} steps.", max: @max_steps))

  defp build_steps(_steps), do: error(:steps, gettext("A workflow needs at least one step."))

  @doc """
  Builds one step of a definition: the step, its type, and its settings with that type's settings
  module and own check. `MishkaAutomation.Workflow.Draft` checks a draft's steps with it too.
  """
  @spec build_step(map() | term()) :: {:ok, Step.t()} | {:error, [map()]}
  def build_step(raw) when is_map(raw) do
    with {:ok, step} <- Step.builder(raw),
         {:ok, module} <- step_type(step),
         {:ok, settings} <- build_settings(Plugins.values(module).settings, module, step),
         :ok <- sandbox_check(module, step) do
      built = %{step | settings: settings}
      {:ok, built}
    end
  end

  def build_step(_raw), do: error(:steps, gettext("A step must be a map."))

  @doc """
  Whether `settings` are all a step of `type` needs: they build with its settings module and pass
  its own check, as `build_step/1` asks. A type that is not installed answers `true`; the draft's
  problems say the rest. The step's card (`MishkaAutomationWeb.Builder.Library.line/2`) reads it,
  so the card and the Audit never disagree.
  """
  @spec settings_ok?(String.t(), map() | nil) :: boolean()
  def settings_ok?(type, settings) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        step = %{id: nil, settings: settings}
        match?({:ok, _built}, build_settings(Plugins.values(module).settings, module, step))

      :error ->
        true
    end
  end

  defp step_type(step) do
    case Plugins.fetch(:step_types, step.type) do
      {:ok, module} ->
        {:ok, module}

      :error ->
        error(:steps, gettext("There is no step type {$type}.", type: step.type),
          step: step.id,
          rule: "step_type"
        )
    end
  end

  defp build_settings(nil, _module, %{settings: settings}) when settings in [nil, %{}],
    do: {:ok, nil}

  defp build_settings(nil, _module, step),
    do: error(:steps, gettext("This step type takes no settings."), step: step.id)

  defp build_settings(settings_module, module, step) do
    with {:ok, settings} <- tag(read_settings(settings_module, module, step), step: step.id),
         :ok <- type_check(own_check(module), settings, step) do
      {:ok, settings}
    end
  end

  defp read_settings(settings_module, module, step) do
    case settings_module.builder(step.settings || %{}) do
      {:error, errors} when is_list(errors) ->
        {:error, Fields.plain(errors, settings_module, module)}

      built ->
        built
    end
  end

  @max_checks 20

  @doc """
  The checks a step's `attrs` give it (`MishkaAutomation.Workflow.Step.Check`), each with a grader
  that is installed, reads a step and takes its options, or the first error. A model's judgement
  never keeps a step from going on by itself: it asks a person or is written down.
  """
  @spec checks(map()) :: {:ok, [Step.Check.t()]} | {:error, [map()]}
  def checks(%{checks: checks} = attrs) when is_list(checks) and length(checks) <= @max_checks do
    checks
    |> Shapes.build_all(fn raw ->
      with {:ok, check} <- check(raw, to_string(attrs[:id])),
           :ok <- has_place(check, attrs),
           do: {:ok, check}
    end)
    |> case do
      {:ok, built} ->
        {:ok, built}

      {:error, errors} ->
        {:error, for({_place, found} <- errors, error <- found, do: on_check(error, attrs[:id]))}
    end
  end

  def checks(%{checks: checks}) when not is_list(checks) and not is_nil(checks),
    do: error(:checks, gettext("This part must be a list."), action: :list)

  def checks(%{checks: checks}) when checks not in [nil, []],
    do: error(:checks, gettext("A step has at most {$count} checks.", count: @max_checks))

  def checks(_attrs), do: {:ok, []}

  # What a check's own shape refuses is said on the step's `checks`.
  defp on_check(%{field: :checks} = error, step), do: Map.put(error, :step, step)

  defp on_check(error, step),
    do: %{
      field: :checks,
      action: :sub_field,
      errors: [error],
      message: error[:message],
      step: step
    }

  defp check(%Step.Check{} = built, _step_id), do: {:ok, built}

  defp check(raw, step_id) when is_map(raw) do
    with {:ok, check} <- Step.Check.builder(raw),
         do: check |> pack() |> check(check, step_id)
  end

  defp check(_raw, _step_id), do: error(:checks, gettext("A check must be a map."), action: :type)

  # A pack that checks only code says nothing of a step that has no place for code.
  defp has_place(check, %{type: type} = attrs) when is_binary(type) do
    with {key, _profile} <- pack(check),
         %{^key => %{checks: [_one | _more] = checks} = pack} <- Packs.brought([key]),
         true <- Enum.all?(checks, &(&1.runs == :place)),
         false <- StepType.place?(type, attrs[:settings]) do
      error(
        :checks,
        gettext(
          "The pack {$pack} checks code, and this step has no place where code runs. Give it to a Coding agent step that works on a repository.",
          pack: pack.name
        )
      )
    else
      _fits -> :ok
    end
  end

  defp has_place(_check, _attrs), do: :ok

  # A line that names a pack is opened when the step runs (`MishkaAutomation.Evals.Packs.expand/2`).
  defp pack(%{check: key, options: options}),
    do: Packs.named(%{"check" => key, "options" => options})

  defp check({key, _profile}, check, _step_id) do
    case Packs.may_name?(key) do
      true ->
        {:ok, check}

      false ->
        error(
          :checks,
          plain("default", gettext_noop("The pack of checks {$pack} is not installed now."),
            pack: key
          )
        )
    end
  end

  defp check(nil, check, step_id) do
    with {:ok, grader} <- grader(check.check),
         :ok <- on_a_step(grader),
         :ok <- may_hold(grader, check.when_fails),
         {:ok, _options} <- options(grader, check, step_id) do
      {:ok, check}
    end
  end

  defp grader(key) do
    case Plugins.fetch(:checks, key) do
      {:ok, grader} ->
        {:ok, grader}

      :error ->
        error(
          :checks,
          plain("default", gettext_noop("The check {$check} is not installed now."), check: key)
        )
    end
  end

  defp on_a_step(grader) do
    case :step in Plugins.values(grader).runs_on do
      true ->
        :ok

      false ->
        error(
          :checks,
          plain(
            "default",
            gettext_noop("The check {$check} reads an example, not a step of a run."),
            check: grader.info().label
          )
        )
    end
  end

  defp may_hold(grader, "hold") do
    case Plugins.values(grader).kind do
      :judge ->
        error(
          :checks,
          plain(
            "default",
            gettext_noop(
              "{$check} is a model's judgement: it may ask a person or write a finding, not hold the step."
            ),
            check: grader.info().label
          )
        )

      _code ->
        :ok
    end
  end

  defp may_hold(_grader, _asks_or_notes), do: :ok

  defp options(grader, check, step_id) do
    case Grader.options(grader, Grader.of_step(grader, check.options, step_id)) do
      {:ok, options} ->
        {:ok, options}

      {:error, _errors} ->
        asked = Shapes.to_data(%{check: check.check, options: check.options})
        error(:checks, too_little(Findings.name(asked), RuleRows.missing(asked)))
    end
  end

  defp too_little(name, nil),
    do:
      plain("default", gettext_noop("The check \"{$check}\" does not say enough yet."),
        check: name
      )

  defp too_little(name, needs),
    do:
      plain("default", gettext_noop("The check \"{$check}\" does not say enough yet. {$needs}"),
        check: name,
        needs: needs
      )

  defp sandbox_check(module, step) do
    case MishkaAutomation.Engine.Sandbox.check_choice(module, step.sandbox, step.settings) do
      :ok -> :ok
      {:error, message} -> error(:steps, message, step: step.id, rule: "sandbox")
    end
  end

  defp own_check(module) do
    case function_exported?(module, :check_settings, 1) do
      true -> &module.check_settings/1
      false -> fn _settings -> :ok end
    end
  end

  defp type_check(check, settings, step) do
    case check.(settings) do
      :ok -> :ok
      {:error, message} -> error(:steps, message, step: step.id, rule: "step_check")
    end
  end

  defp unique_ids(steps) do
    ids = Enum.map(steps, & &1.id)
    unique_ids(steps, ids -- Enum.uniq(ids))
  end

  defp unique_ids(steps, []), do: {:ok, steps}

  defp unique_ids(_steps, [id | _]),
    do: error(:steps, gettext("Two steps have the id {$id}.", id: id), step: id)

  defp build_edges(edges) when is_list(edges) do
    edges
    |> Shapes.build_all(&build_edge/1)
    |> placed(:edge)
  end

  defp build_edges(_edges), do: error(:edges, gettext("The edges must be a list."))

  defp build_edge(raw) when is_map(raw), do: Edge.builder(raw)
  defp build_edge(_raw), do: error(:edges, gettext("An edge must be a map."))

  defp placed({:ok, built}, _key), do: {:ok, built}

  defp placed({:error, failed}, key) do
    at = Enum.flat_map(failed, fn {n, errors} -> Enum.map(errors, &Map.put_new(&1, key, n)) end)
    {:error, at}
  end

  defp check_edges(edges, by_id) do
    {_seen, errors} =
      edges
      |> Stream.with_index(1)
      |> Enum.reduce({MapSet.new(), []}, &check_next_edge(&1, &2, by_id))

    errors |> Enum.reverse() |> listed()
  end

  defp check_next_edge({%{exhausted_to: to} = edge, n}, {seen, errors}, by_id)
       when is_binary(to) and not is_map_key(by_id, to) do
    message =
      gettext("Edge {$n} goes to {$id} when its loop is used up, which is not a step.",
        n: n,
        id: edge.exhausted_to
      )

    {seen, found(edge_error(n, message)) ++ errors}
  end

  defp check_next_edge({edge, n}, {seen, errors}, by_id) do
    case check_edge(edge, n, by_id[edge.from], Map.has_key?(by_id, edge.to), seen) do
      :ok -> {MapSet.put(seen, {edge.from, edge.on}), errors}
      error -> {seen, Enum.reverse(found(error), errors)}
    end
  end

  defp listed([]), do: :ok
  defp listed(errors), do: {:error, errors}

  defp check_edge(edge, n, nil, _to?, _seen),
    do:
      edge_error(
        n,
        gettext("Edge {$n} starts at {$id}, which is not a step.", n: n, id: edge.from)
      )

  defp check_edge(edge, n, _from, false, _seen),
    do: edge_error(n, gettext("Edge {$n} goes to {$id}, which is not a step.", n: n, id: edge.to))

  defp check_edge(edge, n, from, true, seen) do
    outcomes = outcomes(from)

    case {edge.on in outcomes,
          from.type != "fan_out" and MapSet.member?(seen, {edge.from, edge.on})} do
      {false, _seen?} ->
        edge_error(n, unknown_outcome(edge, from, outcomes))

      {true, true} ->
        edge_error(
          n,
          gettext("{$step} already has a path for {$on}.", step: named(from), on: edge.on)
        )

      {true, false} ->
        :ok
    end
  end

  defp unknown_outcome(%{pipe: pipe} = edge, from, outcomes) when is_integer(pipe) do
    gettext(
      "A pipe follows the outcome of its group's last step, {$step}, which never ends with {$on}. Set its on to one of: {$outcomes}.",
      step: named(from),
      on: edge.on,
      outcomes: Enum.join(outcomes, ", ")
    )
  end

  defp unknown_outcome(edge, from, outcomes) do
    gettext("{$step} never ends with {$on}; it can end with {$outcomes}.",
      step: named(from),
      on: edge.on,
      outcomes: Enum.join(outcomes, ", ")
    )
  end

  # A step as a person reads it: its name, or its id when it has none.
  defp named(%{name: name}) when is_binary(name) and name != "", do: name
  defp named(%{id: id}), do: id

  defp edge_error(n, message), do: error(:edges, message, edge: n)

  defp outcomes(step) do
    {:ok, module} = Plugins.fetch(:step_types, step.type)
    StepType.outcomes(module, step.settings) ++ ["error"]
  end

  defp check_reachable(steps, edges, entries) do
    reached = edges |> pairs() |> reach(entries)

    steps
    |> Enum.reject(&MapSet.member?(reached, &1.id))
    |> Enum.uniq_by(&(&1.group || &1.id))
    |> unreached()
  end

  @doc """
  The errors of the Fan out and For each steps among `steps` (built, or maps with `:id`, `:name`,
  `:type` and `:group`) that have no Join in their own group: it gathers their branches
  (`MishkaAutomation.Engine.Branches`), and without one every run fails there.
  `MishkaAutomation.Workflow.Draft` asks it of a draft that does not compile.
  """
  @spec join_errors([map()]) :: [map()]
  def join_errors(steps), do: steps |> check_joins() |> found()

  defp check_joins(steps) do
    joined = for %{type: "join", group: group} <- steps, into: MapSet.new(), do: group

    steps
    |> Enum.filter(&(&1.type in ["fan_out", "for_each"] and &1.group not in joined))
    |> unjoined()
  end

  defp unjoined([]), do: :ok

  defp unjoined(steps) do
    errors =
      Enum.flat_map(steps, fn step ->
        message =
          gettext(
            "{$step} has no Join step in its group to gather its branches: every run would fail there.",
            step: named(step)
          )

        found(error(:steps, message, step: step.id, rule: "no_join"))
      end)

    {:error, errors}
  end

  defp unreached([]), do: :ok

  defp unreached(steps) do
    errors =
      Enum.flat_map(steps, fn step ->
        message = gettext("Nothing leads to {$step}.", step: named(step))
        found(error(:steps, message, step: step.id, rule: "unreached"))
      end)

    {:error, errors}
  end

  defp walk([], _next, reached), do: reached

  defp walk([id | rest], next, reached) do
    new = next |> Map.get(id, []) |> Enum.reject(&MapSet.member?(reached, &1))
    walk(rest ++ new, next, Enum.reduce(new, reached, &MapSet.put(&2, &1)))
  end

  defp check_loops(steps, edges) do
    plain = Enum.filter(edges, &is_nil(&1.max_visits))
    incoming = Enum.frequencies_by(plain, & &1.to)
    next = Enum.group_by(plain, & &1.from, & &1.to)
    ready = for step <- steps, Map.get(incoming, step.id, 0) == 0, do: step.id

    ready
    |> kahn(next, incoming, 0)
    |> ordered(length(steps))
  end

  defp ordered(count, count), do: :ok

  defp ordered(_count, _steps),
    do:
      error(:edges, gettext("A loop has no limit: give one of its edges a most-times value."),
        rule: "loop_cap"
      )

  defp kahn([], _next, _incoming, count), do: count

  defp kahn([id | rest], next, incoming, count) do
    {ready, incoming} =
      next
      |> Map.get(id, [])
      |> Enum.reduce({rest, incoming}, &lower/2)

    kahn(ready, next, incoming, count + 1)
  end

  defp lower(to, {ready, incoming}) do
    incoming = Map.update!(incoming, to, &(&1 - 1))
    {free(ready, to, incoming[to]), incoming}
  end

  defp free(ready, to, 0), do: ready ++ [to]
  defp free(ready, _to, _left), do: ready

  # For each start, a step its line reaches reads no step its line never reaches; judged once the
  # graph is sound.
  defp line_reads([], %{steps: steps, edges: edges} = parts, by_id) do
    pairs = pairs(edges)
    named = parts.triggers |> Draft.start_names(parts.groups) |> Map.new()

    for %{entry: entry, key: key} <- parts.triggers,
        is_map_key(by_id, entry),
        line = reach(pairs, [entry]),
        %{id: id} = step <- steps,
        MapSet.member?(line, id),
        read <- step |> Shapes.to_data() |> uses() |> read_steps(),
        is_map_key(by_id, read),
        not MapSet.member?(line, read),
        found <- found(line_read(step, by_id[read], named[key])),
        uniq: true,
        do: found
  end

  defp line_reads(_errors, _parts, _by_id), do: []

  # For each start on a CMS event whose fields are known, a step its line reaches reads under
  # `input.` only a field the event hands, or a part of one; for a start that gathers, only the
  # list of its events.
  defp input_reads([], %{steps: steps, edges: edges} = parts) do
    pairs = pairs(edges)

    for %{entry: entry} = start <- parts.triggers,
        is_binary(entry),
        {_from, [_ | _] = fields} = handed <- [handed(start)],
        line = reach(pairs, [entry]),
        step <- steps,
        MapSet.member?(line, step.id),
        {"input." <> path, _at} <- step |> Shapes.to_data() |> uses(),
        not handed?(path, fields),
        found <- found(input_field(step, path, handed)),
        uniq: true,
        do: found
  end

  defp input_reads(_errors, _parts), do: []

  # What a start is known to hand its run, and who hands it.
  defp handed(start) do
    case {Gather.gathers?(start), start} do
      {true, _start} -> {:gathered, ["items"]}
      {false, %{type: "event", settings: %{event: event}}} -> {event, Events.field_paths(event)}
      {false, _start} -> {nil, []}
    end
  end

  defp handed?(path, fields) do
    Enum.any?(fields, fn field ->
      field == path or String.starts_with?(path, field <> ".") or
        String.starts_with?(field, path <> ".")
    end)
  end

  defp input_field(step, path, {:gathered, _fields}) do
    message =
      gettext(
        "{$step} reads input.{$path}, but a start gathers its events, so they are a list under input.items.",
        step: named(step),
        path: path
      )

    error(:steps, message, step: step.id, rule: "input_field")
  end

  defp input_field(step, path, {event, fields}) do
    message =
      case Enum.find(fields, &(last_name(&1) == last_name(path))) do
        nil ->
          gettext("{$step} reads input.{$path}, but {$event} hands no such field.",
            step: named(step),
            path: path,
            event: event_label(event)
          )

        near ->
          gettext("{$step} reads input.{$path}, but {$event} hands it as input.{$near}.",
            step: named(step),
            path: path,
            event: event_label(event),
            near: near
          )
      end

    error(:steps, message, step: step.id, rule: "input_field")
  end

  defp last_name(path), do: path |> String.split(".") |> List.last()

  defp event_label(event) do
    case Events.fetch(event) do
      {:ok, %{label: label}} -> label
      :error -> event
    end
  end

  defp line_read(step, read, start) do
    message =
      gettext("{$step} reads {$read}, but runs from {$start} never pass {$read}.",
        step: named(step),
        read: named(read),
        start: start
      )

    error(:steps, message, step: step.id, rule: "line_read")
  end

  defp read_steps(reads),
    do: for({"steps." <> rest, _at} <- reads, do: hd(String.split(rest, ".")))

  @doc """
  What may surprise a person in a built definition, without stopping it from being published. One
  map per warning, with `:message`, `:rule` and where it is shown (`:step`, a step's id; `:pipe`,
  a pipe's place from 1; or `:group`, for a step the compiler made):

    * `rule: "inner_read"`: a step outside a for-each group, or a pipe's condition, reads a step
      inside it (a Choose a path rule, or a for-each's `items`). Such a step runs once per item,
      and its answers stay on the group's branch rows (ADR 0011), so the read finds nothing; the
      sentence names `steps.<join>.output`, the group's list of every item, as the way to read it.
      A for-each inside another is judged by the outermost one the reader is not in. A together
      group's steps are read from outside like any step, so they are never warned about.
    * `rule: "trigger_type"`: a start whose trigger type no installed extension runs
      (`MishkaAutomation.Plugins.fetch(:trigger_types, type)`) never fires, since nothing makes
      its trigger row; shown on the trigger (`:trigger`, its place from 1).
    * `rule: "trigger_event"`: a start on a CMS event no code fires and no extension described
      (`MishkaAutomation.Triggers.Events.known?/1`): a typo, or an extension that is not
      installed; shown on the trigger.
    * `rule: "trigger_value"`: a start's "Only when" compares a field with a value it never has
      (`MishkaAutomation.Triggers.Events.field_values/2`); shown on the trigger.
    * `rule: "trigger_field"`: a start's "Only when" reads a field its event does not hand
      (`MishkaAutomation.Triggers.Events.field_paths/1`); shown on the trigger.
    * `rule: "start_input"`: a start that hands a run known values (a schedule, an event whose fields
      are known) hands none for an input the workflow requires and gives no default, so it starts
      nothing; shown on the trigger.
    * `rule: "no_role"`: a step tells or asks a `role:` that is no role of a project, which then
      counts as publisher (`MishkaAutomation.Resources.Checks.ProjectRole.roles/0`); shown on the step.
    * `rule: "gather_unread"`: a start gathers its events (`MishkaAutomation.Triggers.Gather`) and
      no For each its line reaches goes through `input.items`; shown on the trigger.
    * `rule: "gather_less"`: a start asks for more than twice the events one run can go through (`MishkaAutomation.Triggers.Gather.most/3`); shown on the trigger.
    * `rule: "list_less"`: a for-each takes a longer list than the workflow's own `max_steps` lets
      through, one step run for each step of each item; shown on the group.
    * `rule: "trigger_loop"`: a step may change what one of the workflow's own CMS event
      triggers listens on (the step type `writes` the event's `<app>:<resource>`,
      `MishkaAutomation.StepType.writes/2`), or a "Send a signal" step sends a signal one of its
      own triggers listens on; shown on the trigger. A run's own change does not start its
      workflow again (`MishkaAutomation.Engine.Origin`), so the sentence says so; a trigger that
      chose `own_changes: "start"` on purpose is not warned about. A signal still starts it
      again, up to the site's signals in a row, unless a person's yes stands before the step.
    * `rule: "no_answer"`: a webhook start answers its caller with the workflow's answer, and no
      step is an "Answer the caller" (`MishkaAutomation.StepType.Answer`); shown on the start.
    * `rule: "own_address"`: a "Call a web address" step whose address is the site's own host
      (`MishkaAutomation.Engine.Origin.own_address?/2`, only when `site_id` is given); shown on the
      step. Not one that calls the site's webhook, hub or API, which keep the run's chain
      (`MishkaAutomation.Engine.Origin.keeps_chain?/1`): what another address changes starts a new
      chain the loop guard cannot see, which only the per-minute limit slows.
    * `rule: "no_path"`: a step something follows may end with an outcome no edge takes, so the
      run ends there and the steps after it do not run (`MishkaAutomation.StepType.unfollowed/3`);
      one warning per step, naming its outcomes; shown on the step.
    * `rule: "no_value"`: a step (or a pipe's condition) reads a path under `steps.` no step gives: a
      step that is not there, a part of it that is not its `output`, or a value its type and its
      settings do not name (`MishkaAutomation.StepType.Output.gives?/3`); or a field no record of a list
      has (`c:MishkaAutomation.StepType.lists/1`), as `item` in a loop over it too. A step whose values are
      not known in advance (a tool's answer, a type with no `output/0`) is never warned about, nor
      is anything inside a value.
    * `rule: "later_read"`: a step reads one that has not run by then, since it stands after it or
      beside it in a group that runs together. The sentence names the group when it is a group's
      list that is read. In a loop, and in a step that reads the answer of a person who may ask for
      changes (or its own last result), the round before has run.
    * `rule: "skipped_read"`: a step after the ways a run took at the same time
      (`MishkaAutomation.Workflow.Splits`) reads a step of one that may not have finished by then: the
      run goes on once some of the ways are done, or also when one failed (`rules.ways`).
    * `rule: "skipped_effect"`: a step of a way that stops once the run goes on without it does what
      cannot be taken back; shown on the step.
  """
  @spec warnings(t(), String.t() | nil) :: [map()]
  def warnings(%__MODULE__{} = definition, site_id \\ nil),
    do:
      inner_reads(definition) ++
        start_warnings(definition.triggers) ++
        unknown_roles(definition.steps) ++
        trigger_loops(definition, site_id) ++
        no_answers(definition) ++
        short_starts(definition) ++
        gathered_unread(definition) ++
        gathered_less(definition, site_id) ++
        listed_less(definition, site_id) ++
        dead_ends(definition) ++
        no_values(definition) ++
        later_reads(definition) ++ no_fields(definition) ++ skipped_ways(definition, site_id)

  @doc """
  The warnings of `warnings/2` that read the starts alone: a type or an event nothing runs, and an
  "Only when" that compares what its event never hands. `triggers` are built, or as stored, where
  one that does not build has its errors and no warning.
  """
  @spec start_warnings([map()] | term()) :: [map()]
  def start_warnings(triggers) when is_list(triggers) do
    starts = triggers |> Enum.map(&built_start/1) |> Enum.with_index(1)

    unrun_starts(starts) ++
      unheard_events(starts) ++ never_values(starts) ++ never_fields(starts)
  end

  def start_warnings(_triggers), do: []

  defp built_start(%Trigger{} = built), do: built

  defp built_start(raw) do
    case Trigger.build(raw) do
      {:ok, built} -> built
      {:error, _errors} -> nil
    end
  end

  # A start that answers its caller, in a workflow no step of which hands an answer out (#146).
  defp no_answers(%{triggers: triggers, steps: steps}) do
    for {%{type: "webhook", settings: %{respond: "output"}}, n} <- Enum.with_index(triggers, 1),
        not Enum.any?(steps, &(&1.type == Answer.step_type())) do
      message =
        gettext(
          "The webhook answers its caller, but no step says what: the caller is told only that the run ended. Add the step Answer the caller."
        )

      %{trigger: n, rule: "no_answer", message: message}
    end
  end

  # A start whose values are known and hold nothing for an input a run cannot begin without: each of
  # its runs is refused (`MishkaAutomation.Resources.Changes.StartRun`).
  defp short_starts(%{inputs: %{fields: fields}, triggers: triggers}) do
    needed = for %{required: true, default: nil} = field <- fields, do: field

    for {start, n} <- Enum.with_index(triggers, 1),
        needed != [],
        [_one | _more] = given <- [Handed.names(start)],
        [_missing | _rest] = short <- [Enum.reject(needed, &(&1.name in given))] do
      message =
        gettext(
          "This start hands no {$inputs}, which every run needs, so it starts nothing.",
          inputs: Enum.map_join(short, ", ", &"\"#{&1.label || &1.name}\"")
        )

      %{trigger: n, rule: "start_input", message: message}
    end
  end

  defp short_starts(_no_shape), do: []

  # A start that gathers many more events than one run of the workflow can go through; a few less
  # is no news.
  defp gathered_less(%{triggers: triggers} = definition, site_id) do
    data = Shapes.to_data(definition)

    for {%{settings: settings} = start, n} <- Enum.with_index(triggers, 1),
        Gather.gathers?(start),
        %{most: asked} = Gather.plan(settings),
        most = Gather.most(settings, data, site_id),
        most * 2 < asked do
      message =
        gettext(
          "This start gathers up to {$asked} events, but one run can go through {$most} of them, so it holds no more.",
          asked: Localized.number(asked),
          most: Localized.number(most)
        )

      %{trigger: n, rule: "gather_less", message: message}
    end
  end

  # A for-each whose items limit lets a list through that the workflow's own limit of step runs stops.
  defp listed_less(%{limits: %{max_steps: nil}}, _site_id), do: []

  defp listed_less(%{limits: %{max_steps: max}} = definition, site_id) do
    %{"steps" => steps, "limits" => limits} = Shapes.to_data(definition)

    for %{"type" => "for_each", "group" => group} = each <- steps,
        %{"type" => "join", "group" => ^group} = join <- steps,
        allowed = Branches.most_items(join, %{max_items: limits["max_items"]}, site_id),
        most = Branches.within_step_runs(steps, [group], max),
        most < allowed do
      message =
        gettext(
          "This For each takes up to {$allowed} items, but the workflow's own limit of {$max} step runs stops a list of more than {$most}.",
          allowed: Localized.number(allowed),
          max: Localized.number(max),
          most: Localized.number(max(most, 0))
        )

      %{step: each["id"], group: group, rule: "list_less", message: message}
    end
  end

  # A start that gathers, whose line goes through the list of its events nowhere: its run does once
  # what the workflow does, however many events it holds.
  defp gathered_unread(%{triggers: triggers, steps: steps, edges: edges}) do
    pairs = pairs(edges)

    for {%{entry: entry} = start, n} <- Enum.with_index(triggers, 1),
        Gather.gathers?(start),
        line = reach(pairs, List.wrap(entry)),
        not Enum.any?(steps, &(MapSet.member?(line, &1.id) and through_events?(&1))) do
      message =
        gettext(
          "This start gathers its events, but no For each goes through input.items: the steps run once, not once for each event."
        )

      %{trigger: n, rule: "gather_unread", message: message}
    end
  end

  defp through_events?(%{type: "for_each", settings: %{items: items}}),
    do: items == Gather.path()

  defp through_events?(_step), do: false

  # What a step's place in the run's data holds (`MishkaAutomation.Engine.Walk.put_step/4`).
  @kept ~w(outcome output rounds)

  defp no_values(%{steps: steps}) do
    by_id = Map.new(steps, &{&1.id, &1})

    for step <- steps,
        {"steps." <> rest = path, _at} <- step |> Shapes.to_data() |> uses(),
        [id | parts] = String.split(rest, "."),
        message = no_value(named(step), path, by_id[id], parts),
        uniq: true,
        do: step |> shown_at() |> Map.merge(%{message: message, rule: "no_value"})
  end

  # A step no path of the canvas leads on to its reader has not run by then: it stands after it, or
  # beside it in a group that runs together. A loop leads back, so its second round reads the first;
  # so does a person who asks for changes, for a step written for that (`again/4`).
  defp later_reads(%{steps: steps, edges: edges} = definition) do
    by_id = Map.new(steps, &{&1.id, &1})
    names = Map.new(definition.groups || [], &{&1.key, &1.name})
    back = Enum.group_by(edges, & &1.to, & &1.from)

    senders =
      for step <- steps, sends_back?(step), do: {step.id, walk([step.id], back, MapSet.new())}

    for step <- steps,
        reads = step |> Shapes.to_data() |> uses() |> read_steps() |> Enum.uniq(),
        reads != [],
        before = [step.id] |> walk(back, MapSet.new()) |> again(step.id, reads, senders),
        read <- reads,
        %{} = later <- [by_id[read]],
        not MapSet.member?(before, read),
        do: later_read(step, later, names)
  end

  # What a run may miss of the ways it took at the same time: read after them, or done for good in one.
  defp skipped_ways(%{steps: steps, edges: edges}, site_id) do
    for %{type: "fan_out", id: id, group: group} <- steps,
        Parts.ways?(group),
        %{type: "join", group: ^group} = join <- steps,
        found <- edges |> ways_of(id, join.id) |> skipped_in(join.settings, {steps, site_id}),
        do: found
  end

  # The steps of each way, from the split `id` to its join.
  defp ways_of(edges, id, join) do
    inside = for {from, to} <- pairs(edges), from != join, to != join, do: {from, to}
    for %{from: ^id, to: to} <- edges, do: reach(inside, [to])
  end

  defp skipped_in(ways, rules, {steps, site_id}) do
    by_id = Map.new(steps, &{&1.id, &1})

    case {early?(rules, length(ways)), carries_on?(rules)} do
      {true, _carries_on?} ->
        skipped_reads(steps, ways, by_id) ++ skipped_effects(ways, by_id, site_id)

      {false, true} ->
        skipped_reads(steps, ways, by_id)

      {false, false} ->
        []
    end
  end

  defp skipped_reads(steps, ways, by_id) do
    inside = Enum.reduce(ways, MapSet.new(), &MapSet.union/2)

    for step <- steps,
        not MapSet.member?(inside, step.id),
        read <- step |> Shapes.to_data() |> uses() |> read_steps() |> Enum.uniq(),
        MapSet.member?(inside, read) do
      message =
        gettext(
          "{$step} reads {$read}, in a way that may not have finished when the run goes on: then it reads nothing. Wait for every way, or write it so that it also fits an empty value.",
          step: named(step),
          read: named(by_id[read])
        )

      step |> shown_at() |> Map.merge(%{message: message, rule: "skipped_read"})
    end
  end

  defp skipped_effects(ways, by_id, site_id) do
    for way <- ways,
        %{} = step <- Enum.map(way, &by_id[&1]),
        Gate.of(step, site_id).effect == :permanent do
      message =
        gettext(
          "{$step} is in a way that stops once the run goes on without it: what it did by then cannot be taken back.",
          step: named(step)
        )

      step |> shown_at() |> Map.merge(%{message: message, rule: "skipped_effect"})
    end
  end

  # Whether a run may go on before each of `ways` ended well: under any join rule but `all`, or a
  # count of them all.
  defp early?(%{join: rule, count: count}, ways) do
    case Plugins.fetch(:join_rules, rule) do
      {:ok, MishkaAutomation.JoinRule.All} -> false
      {:ok, module} -> not (Plugins.values(module).counted and (count || ways) >= ways)
      :error -> false
    end
  end

  defp carries_on?(%{on_failure: rule}) do
    case Plugins.fetch(:failure_rules, rule) do
      {:ok, module} -> module.info().chain == :skip
      :error -> false
    end
  end

  # A step a person may send the run back from, and what of it a step before reads: one that reads the
  # person's answer or its own last result is written for the next round, so it may read all of it.
  defp again(before, id, reads, senders) do
    for {sender, passed} <- senders,
        MapSet.member?(passed, id),
        sender in reads or id in reads,
        reduce: before,
        do: (before -> before |> MapSet.union(passed) |> MapSet.put(sender))
  end

  defp sends_back?(%{type: type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> "changes" in module.info().outcomes
      _none -> false
    end
  end

  defp later_read(step, %{type: "join", group: group} = join, names) when is_binary(group),
    do: late(step, names[group] || named(join))

  defp later_read(step, later, _names), do: late(step, named(later))

  defp late(step, read) do
    message =
      gettext(
        "{$step} reads {$read}, which has not run by then: it reads nothing. Put {$read} before it.",
        step: named(step),
        read: read
      )

    step |> shown_at() |> Map.merge(%{message: message, rule: "later_read"})
  end

  # A field no record of a list has: read by its place in the list, or as `item` in a loop over it.
  defp no_fields(%{steps: steps} = definition) do
    by_id = Map.new(steps, &{&1.id, &1})
    parents = Map.new(definition.groups || [], &{&1.key, &1.parent})
    loops = for %{type: "for_each", group: group} = loop <- steps, into: %{}, do: {group, loop}

    for step <- steps,
        {path, _at} <- step |> Shapes.to_data() |> uses(),
        [from, "output", list, _place, field | _parts] <- [
          path |> String.split(".") |> listed(step, loops, parents)
        ],
        %{type: type} = source <- [by_id[from]],
        {:ok, module} <- [Plugins.fetch(:step_types, type)],
        function_exported?(module, :lists, 1),
        fields = Map.get(module.lists(source.settings), list, []),
        fields != [] and field not in fields,
        uniq: true,
        do: no_field(step, path, source, fields)
  end

  # The path from the step that gives the list, for one read as `item` too.
  defp listed(["steps" | rest], _step, _loops, _parents), do: rest

  defp listed(["item", field | _parts], %{type: type} = step, loops, parents)
       when type != "for_each" do
    with [_group | _more] = holders <- holders(step.group, parents, []),
         %{settings: %{items: "steps." <> items}} <- Enum.find_value(holders, &loops[&1]) do
      String.split(items, ".") ++ ["0", field]
    else
      _no_loop -> []
    end
  end

  defp listed(_other, _step, _loops, _parents), do: []

  defp no_field(step, path, source, fields) do
    message =
      gettext(
        "{$step} reads {$path}, but what {$from} lists has no such field: it reads nothing. It has {$fields}.",
        step: named(step),
        path: path,
        from: named(source),
        fields: fields |> Enum.take(20) |> Enum.join(", ")
      )

    step |> shown_at() |> Map.merge(%{message: message, rule: "no_value"})
  end

  # The sentence of a path no step gives, or nil for one that is given or may be.
  defp no_value(reader, path, nil, _parts),
    do:
      gettext("{$step} reads {$path}, but no step has that id: it reads nothing.",
        step: reader,
        path: path
      )

  defp no_value(_reader, _path, _step, []), do: nil

  defp no_value(reader, path, step, [kept | _parts]) when kept not in @kept,
    do:
      gettext(
        "{$step} reads {$path}, but what {$from} gives is under steps.{$id}.output: it reads nothing.",
        step: reader,
        path: path,
        from: named(step),
        id: step.id
      )

  defp no_value(reader, path, %{type: type} = step, ["output", _name | _parts] = at) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         missing when is_binary(missing) <-
           StepType.Output.missing(module, step.settings, tl(at)) do
      gettext("{$step} reads {$path}, but {$from} gives no {$name}: it reads nothing.",
        step: reader,
        path: path,
        from: named(step),
        name: missing
      )
    else
      _given_or_unknown -> nil
    end
  end

  defp no_value(_reader, _path, _step, _parts), do: nil

  defp dead_ends(%{steps: steps, edges: edges}) do
    joins = for %{type: "join", id: id} <- steps, do: id

    followed =
      edges |> Enum.reject(&(&1.to in joins)) |> Enum.group_by(& &1.from, & &1.on)

    for step <- steps,
        {:ok, module} <- [Plugins.fetch(:step_types, step.type)],
        [_one | _more] = outcomes <-
          [StepType.unfollowed(module, step.settings, Map.get(followed, step.id, []))] do
      message =
        gettext(
          "{$step} has no path for when {$endings}: a run that ends there finishes with a warning, and the steps after it do not run.",
          step: named(step),
          endings: PipeKind.endings(outcomes)
        )

      step |> shown_at() |> Map.merge(%{message: message, rule: "no_path"})
    end
  end

  defp trigger_loops(%{triggers: triggers, steps: steps} = definition, site_id) do
    writes = step_writes(steps)

    loops =
      for {trigger, n} <- Enum.with_index(triggers, 1),
          step <- looping_steps(trigger, steps, writes),
          alone?(trigger, step, definition),
          uniq: true do
        %{trigger: n, rule: "trigger_loop", message: loop_message(trigger, step)}
      end

    loops ++ own_calls(steps, site_id)
  end

  # A signal behind a person's yes starts no run by itself, so its circle is none.
  defp alone?(%{type: "signal", entry: entry}, step, %{steps: steps} = definition),
    do:
      step.id in Gate.before_yes(
        List.wrap(entry),
        Map.new(steps, &{&1.id, &1}),
        Gate.ways(definition),
        &Gate.waits_for_yes?/1
      )

  defp alone?(_event, _step, _definition), do: true

  # A call to the site's own address goes round through the site: a loop the guard sees only when
  # it reaches a webhook (`MishkaAutomation.Engine.Origin`). One the step refuses goes nowhere.
  defp own_calls(_steps, nil), do: []

  defp own_calls(steps, site_id) do
    for %{type: "http", settings: %{url: url}} = step <- steps,
        Origin.own_address?(url, site_id) and not Origin.keeps_chain?(url) and
          StepType.Net.fixed_address(url) == :ok do
      message =
        gettext(
          "{$step} calls an address of this site itself, outside its API. What that address changes starts a new chain of workflows, which only the per-minute limit slows.",
          step: step.name || step.id
        )

      %{step: step.id, rule: "own_address", message: message}
    end
  end

  # Each step with the records it may change, read once for every trigger.
  defp step_writes(steps) do
    for step <- steps, into: %{} do
      case Plugins.fetch(:step_types, step.type) do
        {:ok, module} -> {step.id, StepType.writes(module, step.settings)}
        :error -> {step.id, []}
      end
    end
  end

  defp looping_steps(%{type: "event", settings: %{event: event} = settings}, steps, writes)
       when is_binary(event) do
    case {Map.get(settings, :own_changes), resource_of(event)} do
      {"start", _resource} -> []
      {_skip, nil} -> []
      {_skip, resource} -> Enum.filter(steps, &heard?(writes[&1.id], resource, event))
    end
  end

  defp looping_steps(%{type: "signal", settings: %{name: name}}, steps, _writes)
       when is_binary(name),
       do: Enum.filter(steps, &(&1.type == "signal" and sent(&1.settings) == name))

  defp looping_steps(_trigger, _steps, _writes), do: []

  defp sent(%{name: name}), do: name
  defp sent(_settings), do: nil

  # Whether one of the records a step `writes` may fire `event`: a step that only changes or
  # removes a record fires none of a new one.
  defp heard?(writes, resource, event) do
    only =
      case event |> String.split(":") |> List.last() do
        "any_create" -> []
        "any_update" -> [resource <> ":update"]
        "any_destroy" -> [resource <> ":destroy"]
        _one_event -> [resource <> ":update", resource <> ":destroy"]
      end

    Enum.any?([resource | only], &(&1 in writes))
  end

  # The `<app>:<resource>` of an event key, the part a step type's `writes` names.
  defp resource_of(event) do
    case String.split(event, ":") do
      [app, resource | _action] -> app <> ":" <> resource
      _other -> nil
    end
  end

  defp loop_message(%{type: "signal"}, step),
    do:
      gettext(
        "{$step} sends the signal this start listens on: every run starts another, until the site's limit of signals in a row stops it.",
        step: step.name || step.id
      )

  defp loop_message(_trigger, step),
    do:
      gettext(
        "{$step} may change what this start listens on: its own change will not start this workflow again.",
        step: step.name || step.id
      )

  defp unheard_events(starts) do
    for {%{type: "event", settings: %{event: event}}, n} <- starts,
        is_binary(event),
        not Events.known?(event) do
      %{
        trigger: n,
        rule: "trigger_event",
        message: gettext("No code fires {$event}: this start will not fire.", event: event)
      }
    end
  end

  defp never_values(starts) do
    for {%{type: "event", settings: %{event: event, only_when: only_when}}, n} <- starts,
        is_binary(event),
        {:ok, rules} <- [OnlyWhen.parse(only_when)],
        %{path: field, op: op, value: value} when op != "contains" <- rules,
        [_one | _more] = values <- [Events.field_values(event, field)],
        value not in values do
      message =
        gettext(
          "Only when compares {$field} with \"{$value}\", which it never is. It is one of: {$values}.",
          field: field,
          value: value,
          values: Enum.join(values, ", ")
        )

      %{trigger: n, rule: "trigger_value", message: message}
    end
  end

  defp never_fields(starts) do
    for {%{type: "event", settings: %{event: event, only_when: only_when}}, n} <- starts,
        is_binary(event),
        {:ok, rules} <- [OnlyWhen.parse(only_when)],
        [_one | _more] = fields <- [Events.field_paths(event)],
        path <- rules |> Enum.map(& &1.path) |> Enum.uniq(),
        not handed?(path, fields) do
      message =
        gettext(
          "Only when reads {$field}, which {$event} does not hand. It hands: {$fields}.",
          field: path,
          event: event_label(event),
          fields: fields |> Enum.take(20) |> Enum.join(", ")
        )

      %{trigger: n, rule: "trigger_field", message: message}
    end
  end

  defp unknown_roles(steps) do
    roles = Enum.map(ProjectRole.roles(), &to_string/1)

    for %{id: id, settings: %{} = settings} = step <- steps,
        "role:" <> role <- named_people(settings),
        role not in roles do
      message =
        gettext(
          "{$step} names the role \"{$role}\", which no project has. The roles are: {$roles}.",
          step: named(step),
          role: role,
          roles: Enum.join(roles, ", ")
        )

      %{step: id, rule: "no_role", message: message}
    end
  end

  defp named_people(settings) do
    data = Shapes.to_data(settings)

    [data["to"], data["answered_by"]]
    |> Enum.filter(&is_list/1)
    |> Enum.concat()
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
  end

  defp unrun_starts(starts) do
    for {%{type: type}, n} <- starts,
        Plugins.fetch(:trigger_types, type) == :error do
      %{
        trigger: n,
        rule: "trigger_type",
        message: gettext("No installed trigger type runs this start: it will not fire.")
      }
    end
  end

  defp inner_reads(%{steps: steps} = definition) do
    groups = definition.groups || []
    parents = Map.new(groups, &{&1.key, &1.parent})
    names = Map.new(groups, &{&1.key, &1.name})
    each = for %{type: "for_each", group: group} when is_binary(group) <- steps, do: group

    joins =
      for %{type: "join", group: group, id: id} <- steps,
          group in each,
          into: %{},
          do: {group, id}

    by_id = Map.new(steps, &{&1.id, &1})

    for step <- steps,
        read <- step |> Shapes.to_data() |> uses() |> read_steps(),
        %{} = inner <- [by_id[read]],
        group <- [outside_group(inner, step, each, parents)],
        is_binary(group),
        uniq: true,
        do: inner_read(step, inner, names[group] || group, joins[group])
  end

  @doc """
  The ids of the steps a run does once for each item of a list, at any depth of a for-each group:
  none of them runs when the list is empty.
  """
  @spec item_steps(t()) :: MapSet.t(String.t())
  def item_steps(%{steps: steps} = definition) do
    parents = Map.new(definition.groups || [], &{&1.key, &1.parent})
    each = for %{type: "for_each", group: group} when is_binary(group) <- steps, do: group

    for step <- steps,
        Enum.any?(each, &inside?(step, &1, parents)),
        into: MapSet.new(),
        do: step.id
  end

  # The outermost for-each group holding `inner` that does not hold `step`, or nil.
  defp outside_group(inner, step, each, parents) do
    inner.group
    |> holders(parents, [])
    |> Enum.filter(
      &(&1 in each and inside?(inner, &1, parents) and not inside?(step, &1, parents))
    )
    |> List.last()
  end

  # A step is inside a group when its own group is that one or sits in it, at any depth; the
  # group's own for-each and join steps run outside its branches.
  defp inside?(%{group: group, type: type}, group, _parents) when type in ["for_each", "join"],
    do: false

  defp inside?(%{group: own}, group, parents), do: group in holders(own, parents, [])

  # The group `key` and every group holding it, innermost first.
  defp holders(key, _parents, seen) when key in [nil, ""], do: Enum.reverse(seen)

  defp holders(key, parents, seen) do
    case key in seen do
      true -> Enum.reverse(seen)
      false -> holders(parents[key], parents, [key | seen])
    end
  end

  defp inner_read(step, inner, group, join) do
    message =
      gettext(
        "{$step} reads {$read}, which runs once for each item of the group {$group}, so outside it there is no one answer to read. Read steps.{$join}.output instead: one entry per item, with what its last step handed on.",
        step: named(step),
        read: named(inner),
        group: group,
        join: join
      )

    step
    |> shown_at()
    |> Map.merge(%{message: message, rule: "inner_read"})
  end

  defp shown_at(%{pipe: pipe}) when is_integer(pipe), do: %{pipe: pipe}

  defp shown_at(%{id: id, group: group}) when is_binary(group) do
    case String.contains?(id, Parts.made()) do
      true -> %{group: Parts.group_of(group)}
      false -> %{step: id}
    end
  end

  defp shown_at(%{id: id}), do: %{step: id}

  # The dotted paths a step (as data) reads: each rule of a Choose a path step, with its place
  # from 1, and the list of a for-each step.
  defp reads(%{"type" => "condition", "settings" => %{"rules" => [_ | _] = rules}}) do
    for {%{"path" => path}, at} <- Enum.with_index(rules, 1), read <- dotted(path, at), do: read
  end

  defp reads(%{"type" => "for_each", "settings" => %{"items" => path}}), do: dotted(path, nil)

  defp reads(%{"type" => type, "settings" => %{} = settings}) when is_binary(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :reads, 1) do
      settings |> module.reads() |> Enum.flat_map(&dotted(&1, nil))
    else
      _reads_none -> []
    end
  end

  defp reads(_step), do: []

  @doc """
  The paths a step (as data, string keys) reads, each once, in the order it reads them: each
  rule of a Choose a path step, the list of a for-each step, what the step type says its settings read
  (`c:MishkaAutomation.StepType.reads/1`), and every `{{path}}` in its settings,
  at any depth (`MishkaAutomation.StepType.Helpers.placeholders/1`, as the steps fill them). Each comes
  with the rule's place from 1, or nil. The checks of what a step reads (`line_read`,
  `input_field`, `inner_read`) judge these, and the builder's "Uses from earlier steps" shows
  them.

      iex> MishkaAutomation.Workflow.Definition.uses(%{"type" => "log", "settings" => %{"message" => "Paid {{ steps.pay.output.id }}"}})
      [{"steps.pay.output.id", nil}]
  """
  @spec uses(map()) :: [{String.t(), pos_integer() | nil}]
  def uses(%{} = step) do
    placed = for path <- placeholders(step["settings"], []), do: {path, nil}
    Enum.uniq_by(reads(step) ++ placed, &elem(&1, 0))
  end

  @doc """
  The names under `input` that a workflow reads, each once: the lists its For each groups go through,
  then the first part of each path its steps read (`uses/1`). They are what a run started by hand
  should be given when the workflow has no input shape. `data` is a draft or a dumped definition, with
  string keys.

      iex> alias MishkaAutomation.Workflow.Definition
      iex> log = %{"type" => "log", "settings" => %{"message" => "{{input.order.id}} {{trigger.source}}"}}
      iex> Definition.input_names(%{"steps" => [log]})
      ["order"]
      iex> each = %{"key" => "rows", "mode" => "for_each", "rules" => %{"items" => "input.rows"}}
      iex> Definition.input_names(%{"groups" => [each], "steps" => [log]})
      ["rows", "order"]
  """
  @spec input_names(map()) :: [String.t()]
  def input_names(data),
    do: for({[name | _inner], _list?} <- input_paths(data), uniq: true, do: name)

  @doc """
  The names under `input` whose inner values a workflow reads, each with the inner names, and those it
  goes through as a list, with none: a person types such a value as JSON
  (`MishkaAutomation.Schema.read_groups/2`). `data` is as in `input_names/1`.

      iex> alias MishkaAutomation.Workflow.Definition
      iex> log = %{"type" => "log", "settings" => %{"message" => "{{input.order.id}} {{input.name}}"}}
      iex> each = %{"type" => "for_each", "settings" => %{"items" => "input.rows"}}
      iex> Definition.input_groups(%{"steps" => [log, each]})
      %{"order" => ["id"], "rows" => []}
  """
  @spec input_groups(map()) :: %{String.t() => [String.t()]}
  def input_groups(data) do
    read =
      for {[name | inner], list?} <- input_paths(data), inner != [] or list?, do: {name, inner}

    read
    |> Enum.group_by(&elem(&1, 0), &(&1 |> elem(1) |> Enum.take(1)))
    |> Map.new(fn {name, inner} -> {name, inner |> Enum.concat() |> Enum.uniq()} end)
  end

  # Every path under `input`, in its parts, and whether a For each goes through it. A draft keeps
  # that list on the group, a definition in a step of its own.
  defp input_paths(data) do
    lists =
      for %{"mode" => "for_each", "rules" => %{"items" => items}} <- List.wrap(data["groups"]),
          do: %{"type" => "for_each", "settings" => %{"items" => items}}

    for %{} = step <- lists ++ List.wrap(data["steps"]),
        {"input." <> path, _at} <- uses(step),
        [name | _inner] = parts <- [String.split(path, ".", trim: true)],
        name != "",
        do: {parts, step["type"] == "for_each"}
  end

  defp placeholders(text, found) when is_binary(text),
    do: found ++ MishkaAutomation.StepType.Helpers.placeholders(text)

  defp placeholders(%{} = map, found),
    do:
      map
      |> Enum.sort_by(&to_string(elem(&1, 0)))
      |> Enum.map(&elem(&1, 1))
      |> placeholders(found)

  defp placeholders(list, found) when is_list(list),
    do: Enum.reduce(list, found, &placeholders/2)

  defp placeholders(_value, found), do: found

  defp dotted(path, at) when is_binary(path) do
    path = String.trim(path)

    case dotted?(path) do
      true -> [{path, at}]
      false -> []
    end
  end

  defp dotted(_path, _at), do: []

  @doc """
  One error for each rule of a Choose a path step in `steps` (as given, built or not) whose path
  reads nothing a run holds: a root other than `input`, `steps`, `trigger` or `run`, a step id
  that is not one of `steps`, a part of `trigger` other than `start` (the key of the start the run
  began at) and `type` (its trigger's type), or of `run` other than `number`. Each carries the step's id (`:step`), `rule: "rule_path"` and the rule's place from 1
  (`:rule_at`). A rule is judged whether or not the other steps build, so a step not set up yet
  never hides a bad path; a path that is not written as dotted words is left to the step's own
  settings. `MishkaAutomation.Workflow.Draft.definition/2` reads it for a draft that does not
  compile.
  """
  @spec path_errors(term()) :: [map()]
  def path_errors(steps) when is_list(steps) do
    data = steps |> Enum.filter(&is_map/1) |> Enum.map(&Shapes.to_data/1)
    ids = MapSet.new(data, & &1["id"])

    for %{"type" => "condition"} = step <- data,
        {path, at} <- reads(step),
        found <- found(path_error(String.split(path, "."), path, ids)) do
      Map.merge(found, %{step: step["id"], rule: "rule_path", rule_at: at})
    end
  end

  def path_errors(_steps), do: []

  defp dotted?(path), do: Regex.match?(~r/^[a-z0-9_]+(\.[a-z0-9_]+)*$/, path)

  defp path_error(["input" | _], _path, _ids), do: nil
  defp path_error(["trigger", part], _path, _ids) when part in ["start", "type"], do: nil

  defp path_error(["run", "number"], _path, _ids), do: nil

  defp path_error(["steps", id | _], _path, ids) do
    case MapSet.member?(ids, id) do
      true -> nil
      false -> error(:steps, gettext("A rule reads step {$id}, which is not a step.", id: id))
    end
  end

  defp path_error(_parts, path, _ids) do
    message =
      gettext(
        "A rule reads {$path}; a path starts with input, which holds what the trigger brought, steps, trigger (trigger.start, trigger.type), or run.number.",
        path: path
      )

    error(:steps, message)
  end

  defp tag({:ok, _} = ok, _where), do: ok

  defp tag({:error, errors}, where) do
    tagged = Enum.map(errors, &Map.merge(&1, Map.new(where)))
    {:error, tagged}
  end

  @doc "What the Builder shows about a built step's type: its label, kind, outcomes and so on."
  @spec step_type_info(Step.t()) :: StepType.t()
  def step_type_info(%{type: type}) do
    {:ok, module} = Plugins.fetch(:step_types, type)
    module.info()
  end
end
