# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Definition do
  @moduledoc """
  A whole workflow as one guarded shape: what the Builder edits and what a version freezes.

  ```text
  Definition
  ├── meta      name, description, tags
  ├── trigger   one of six types, with its settings      (MishkaAutomation.Workflow.Trigger)
  ├── inputs    an admin-made shape, or none             (MishkaAutomation.Schema)
  ├── steps     id, type, name, settings by step type,   (MishkaAutomation.Workflow.Step)
  │             retry, timeout, position on the canvas
  ├── edges     from, to, on, max_visits                 (MishkaAutomation.Workflow.Edge)
  ├── limits    autonomy level, run time, step count, cost
  └── metadata  free-form, keys kept as given
  ```

  **One way in.** The Builder, a template, an import, the assistant, an MCP tool and a test make a
  definition only through `builder/1`, so the same rules and the same errors hold everywhere
  (`docs/agents/guarded-struct.md`). The engine reads only a built definition; a version stores
  `dump/1` of it, and `builder/1` of that gives the same definition back.

  **The graph rules are part of the shape** (its main validator):

    * at least one step, at most 500, ids unique; the first step is where a run starts;
    * every step's type is registered, and its settings build with that type's settings module
      and pass its `check_settings/1`;
    * every edge joins two steps that exist, on an outcome its step type has (or `error`), and
      one outcome of one step leads to one place;
    * every step can be reached from the first;
    * every loop has an edge with `max_visits`, so no run goes round forever;
    * a condition rule that reads `steps.<id>` names a step that exists.

  An error of a step or an edge carries `:step` (the step's id) or `:edge` (its place, from 1)
  beside guarded_struct's keys, so the Builder shows it on that step or edge.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Schema
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepTypes
  alias MishkaAutomation.Workflow.{Edge, Step, Trigger}

  @max_steps 500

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
        default: 2,
        derives: "validate(integer, min_len=1, max_len=4)",
        doc: "The autonomy level, 1 (asks every time) to 4 (runs alone)."

      field :max_run_seconds, integer(),
        default: 86_400,
        derives: "validate(integer, min_len=60, max_len=2592000)",
        doc: "How long a run may take, waits included, up to 30 days."

      field :max_steps, integer(),
        default: 1_000,
        derives: "validate(integer, min_len=1, max_len=100000)",
        doc: "How many step runs one run may make, loops and retries included."

      field :max_cost, number(),
        derives: "validate(optional=[number, min_len=0, max_len=1000000])",
        doc:
          "The most one run may spend on paid calls, in the site's currency; no limit when empty."
    end
  end

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :meta, map(),
      default: %{},
      doc: "Name, description and tags, built with `MishkaAutomation.Workflow.Definition.Meta`."

    field :trigger, map(),
      enforce: true,
      doc: "Built with `MishkaAutomation.Workflow.Trigger.build/1`."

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

    dynamic_field :metadata
  end

  @doc """
  What a version stores in its JSON column: string keys and plain values, no structs. Reading it
  back with `builder/1` gives the same definition, which the round-trip test holds.
  """
  @spec dump(t()) :: map()
  def dump(%__MODULE__{} = definition), do: to_data(definition)

  defp to_data(%_{} = struct), do: struct |> Map.from_struct() |> to_data()

  defp to_data(map) when is_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), to_data(value)} end)

  defp to_data(list) when is_list(list), do: Enum.map(list, &to_data/1)
  defp to_data(value), do: value

  @doc "The first step: a run always starts there, so the Builder draws it as the start."
  @spec start(t()) :: Step.t()
  def start(%__MODULE__{steps: [first | _]}), do: first

  # guarded_struct runs this before the fields' derives and hands it only the plain keys given,
  # and it builds a `sub_field` default only when the key was sent (`docs/agents/guarded-struct.md`),
  # so every part is built here.
  @doc false
  def check(attrs) do
    with {:ok, meta} <- part(attrs, :meta, __MODULE__.Meta),
         {:ok, limits} <- part(attrs, :limits, __MODULE__.Limits),
         {:ok, trigger} <- Trigger.build(Map.get(attrs, :trigger)),
         {:ok, steps} <- build_steps(Map.get(attrs, :steps)),
         {:ok, edges} <- build_edges(Map.get(attrs, :edges) || []),
         by_id = Map.new(steps, &{&1.id, &1}),
         :ok <- check_edges(edges, by_id),
         :ok <- check_reachable(steps, edges),
         :ok <- check_loops(steps, edges),
         :ok <- check_paths(steps, by_id) do
      {:ok,
       Map.merge(attrs, %{
         meta: meta,
         limits: limits,
         trigger: trigger,
         steps: steps,
         edges: edges
       })}
    end
  end

  @doc false
  @spec part(map(), atom(), module()) :: {:ok, struct()} | {:error, [map()]}
  def part(attrs, key, module) do
    case Map.get(attrs, key) do
      %^module{} = built ->
        {:ok, built}

      value when is_map(value) or is_nil(value) ->
        case module.builder(value || %{}) do
          {:ok, built} ->
            {:ok, built}

          {:error, errors} ->
            {:error,
             [%{field: key, action: :sub_field, errors: errors, message: hd(errors)[:message]}]}
        end

      _value ->
        error(key, gettext("This part must be a map."))
    end
  end

  defp build_steps(steps) when is_list(steps) and length(steps) in 1..@max_steps do
    steps
    |> Stream.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {raw, n}, {:ok, built} ->
      case build_step(raw, n) do
        {:ok, step} -> {:cont, {:ok, [step | built]}}
        error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, built} -> unique_ids(Enum.reverse(built))
      error -> error
    end)
  end

  defp build_steps(steps) when is_list(steps) and steps != [],
    do: error(:steps, gettext("A workflow has at most %{max} steps.", max: @max_steps))

  defp build_steps(_steps), do: error(:steps, gettext("A workflow needs at least one step."))

  defp build_step(raw, n) when is_map(raw) do
    with {:ok, step} <- tag(Step.builder(raw), step: n),
         {:ok, module} <- step_type(step),
         {:ok, settings} <- build_settings(module, step) do
      {:ok, %{step | settings: settings}}
    end
  end

  defp build_step(_raw, n), do: error(:steps, gettext("Step %{n} must be a map.", n: n), step: n)

  defp step_type(step) do
    case StepTypes.fetch(step.type) do
      {:ok, module} ->
        {:ok, module}

      :error ->
        error(:steps, gettext("There is no step type %{type}.", type: step.type), step: step.id)
    end
  end

  defp build_settings(module, step) do
    case module.__step_type__().settings do
      nil when step.settings in [nil, %{}] ->
        {:ok, nil}

      nil ->
        error(:steps, gettext("This step type takes no settings."), step: step.id)

      settings_module ->
        with {:ok, settings} <- tag(settings_module.builder(step.settings || %{}), step: step.id),
             :ok <- type_check(module, settings, step) do
          {:ok, settings}
        end
    end
  end

  defp type_check(module, settings, step) do
    with true <- function_exported?(module, :check_settings, 1),
         {:error, message} <- module.check_settings(settings) do
      error(:steps, message, step: step.id)
    else
      _ -> :ok
    end
  end

  defp unique_ids(steps) do
    ids = Enum.map(steps, & &1.id)

    case ids -- Enum.uniq(ids) do
      [] -> {:ok, steps}
      [id | _] -> error(:steps, gettext("Two steps have the id %{id}.", id: id), step: id)
    end
  end

  defp build_edges(edges) when is_list(edges) do
    edges
    |> Stream.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {raw, n}, {:ok, built} ->
      result =
        if is_map(raw),
          do: tag(Edge.builder(raw), edge: n),
          else: error(:edges, gettext("Edge %{n} must be a map.", n: n), edge: n)

      case result do
        {:ok, edge} -> {:cont, {:ok, [edge | built]}}
        error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, built} -> {:ok, Enum.reverse(built)}
      error -> error
    end)
  end

  defp build_edges(_edges), do: error(:edges, gettext("The edges must be a list."))

  defp check_edges(edges, by_id) do
    edges
    |> Stream.with_index(1)
    |> Enum.reduce_while(MapSet.new(), fn {edge, n}, seen ->
      case check_edge(edge, n, by_id, seen) do
        :ok -> {:cont, MapSet.put(seen, {edge.from, edge.on})}
        error -> {:halt, error}
      end
    end)
    |> case do
      %MapSet{} -> :ok
      error -> error
    end
  end

  defp check_edge(edge, n, by_id, seen) do
    cond do
      not Map.has_key?(by_id, edge.from) ->
        error(
          :edges,
          gettext("Edge %{n} starts at %{id}, which is not a step.", n: n, id: edge.from),
          edge: n
        )

      not Map.has_key?(by_id, edge.to) ->
        error(:edges, gettext("Edge %{n} goes to %{id}, which is not a step.", n: n, id: edge.to),
          edge: n
        )

      edge.on not in outcomes(by_id[edge.from]) ->
        error(
          :edges,
          gettext("Step %{id} never ends with %{on}; it can end with %{outcomes}.",
            id: edge.from,
            on: edge.on,
            outcomes: Enum.join(outcomes(by_id[edge.from]), ", ")
          ),
          edge: n
        )

      MapSet.member?(seen, {edge.from, edge.on}) ->
        error(
          :edges,
          gettext("Step %{id} already has a path for %{on}.", id: edge.from, on: edge.on),
          edge: n
        )

      true ->
        :ok
    end
  end

  defp outcomes(step) do
    {:ok, module} = StepTypes.fetch(step.type)
    module.__step_type__().outcomes ++ ["error"]
  end

  defp check_reachable([first | _] = steps, edges) do
    next = Enum.group_by(edges, & &1.from, & &1.to)
    reached = walk([first.id], next, MapSet.new([first.id]))

    case Enum.find(steps, &(not MapSet.member?(reached, &1.id))) do
      nil ->
        :ok

      step ->
        error(:steps, gettext("Nothing leads to step %{id}.", id: step.id), step: step.id)
    end
  end

  defp walk([], _next, reached), do: reached

  defp walk([id | rest], next, reached) do
    new = next |> Map.get(id, []) |> Enum.reject(&MapSet.member?(reached, &1))
    walk(rest ++ new, next, Enum.reduce(new, reached, &MapSet.put(&2, &1)))
  end

  # Without the capped edges the graph must have no cycle; Kahn's order finds one if it does.
  defp check_loops(steps, edges) do
    plain = Enum.filter(edges, &is_nil(&1.max_visits))
    incoming = Enum.frequencies_by(plain, & &1.to)
    next = Enum.group_by(plain, & &1.from, & &1.to)
    ready = for step <- steps, Map.get(incoming, step.id, 0) == 0, do: step.id

    case kahn(ready, next, incoming, 0) do
      count when count == length(steps) ->
        :ok

      _count ->
        error(
          :edges,
          gettext("A loop has no limit: give one of its edges a most-times value.")
        )
    end
  end

  defp kahn([], _next, _incoming, count), do: count

  defp kahn([id | rest], next, incoming, count) do
    {ready, incoming} =
      next
      |> Map.get(id, [])
      |> Enum.reduce({rest, incoming}, fn to, {ready, incoming} ->
        incoming = Map.update!(incoming, to, &(&1 - 1))
        if incoming[to] == 0, do: {ready ++ [to], incoming}, else: {ready, incoming}
      end)

    kahn(ready, next, incoming, count + 1)
  end

  defp check_paths(steps, by_id) do
    steps
    |> Enum.filter(&(&1.type == "condition"))
    |> Enum.flat_map(fn step -> Enum.map(step.settings.rules || [], &{step, &1.path}) end)
    |> Enum.find_value(:ok, fn {step, path} ->
      case String.split(path, ".") do
        [root | _] when root in ["input", "trigger"] ->
          nil

        ["steps", id | _] when is_map_key(by_id, id) ->
          nil

        ["steps", id | _] ->
          error(:steps, gettext("A rule reads step %{id}, which is not a step.", id: id),
            step: step.id
          )

        _ ->
          error(
            :steps,
            gettext("A rule reads %{path}; a path starts with input, trigger or steps.",
              path: path
            ),
            step: step.id
          )
      end
    end)
  end

  defp tag({:ok, _} = ok, _where), do: ok

  defp tag({:error, errors}, where),
    do: {:error, Enum.map(errors, &Map.merge(&1, Map.new(where)))}

  defp error(field, message, where \\ []),
    do:
      {:error,
       [Map.merge(%{field: field, action: :main_validator, message: message}, Map.new(where))]}

  @doc "What the Builder shows about a built step's type: its label, kind, outcomes and so on."
  @spec step_type_info(Step.t()) :: StepType.info()
  def step_type_info(%Step{type: type}) do
    {:ok, module} = StepTypes.fetch(type)
    StepType.info(module)
  end
end
