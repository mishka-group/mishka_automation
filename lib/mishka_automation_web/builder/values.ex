# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Values do
  @moduledoc """
  What the steps of a draft hand on and read, as the builder shows it (#155), read from the open
  draft's graph:

    * `readable/1`: for each top-level group a pipe may leave, the nodes whose result a rule may
      read there, the toolbar's "Add a condition and a pipe" offers;
    * `earlier/2`: for one step, the values the steps before it give, with the step's name, the
      path and the kind of the value, which "+ Value from a step" offers;
    * `uses/2`: the paths one step reads, as the Publish check judges them
      (`MishkaAutomation.Workflow.Definition.uses/1`), its chip "Uses from earlier steps";
    * `gives/1`: what one step hands on, read from its type's output and its own settings
      (`MishkaAutomation.StepType.Output.entries/2`), its chip "Gives to later steps".

  A step runs after the trigger, after the steps of every group before its own along the draft's
  pipes (loops left out), and after the steps of its own group that come before it. A step inside
  a for-each group, at any depth, is never read from outside it: its result is one item's, gone
  after the group's join; its own group's earlier steps are read inside it.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.WorkflowInputs
  alias MishkaAutomation.{PipeKind, Plugins, Shapes}
  alias MishkaAutomation.StepType.Output
  alias MishkaAutomation.Workflow.Definition
  alias MishkaAutomationWeb.Builder.TriggerPart
  alias MishkaCmsBuilder.Graph

  # An input's type in the words the values of a step are given in (`MishkaAutomation.StepType.Output`).
  @input_kinds %{
    "integer" => "number",
    "float" => "number",
    "boolean" => "true | false",
    "multi_select" => "[…]",
    "list" => "[…]",
    "group" => "{…}"
  }

  @typedoc "A value a step may read: who gives it, its path and the kind of its value."
  @type value :: %{
          from: String.t(),
          from_id: String.t() | nil,
          path: String.t(),
          kind: String.t(),
          doc: String.t() | nil
        }

  @doc "Per top-level group id, the nodes whose result a rule leaving it may read, in the draft's order."
  @spec readable(Graph.t()) :: %{String.t() => [Graph.Node.t()]}
  def readable(graph) do
    homes = homes(graph)
    backwards = backwards(graph)

    for %{id: id, parent: nil} <- graph.containers, into: %{} do
      before = Definition.reach(backwards, [id])
      {id, Enum.filter(graph.nodes, &outside?(&1, homes[&1.id], before))}
    end
  end

  @doc """
  The values the steps before the step `id` give: what the trigger started the run with first, each
  input the workflow declares (`input.<name>`), all of it (`input`) and the run's own number
  (`run.number`), then each earlier step's output values (its whole `output` when its type does not
  say what it holds).
  """
  @spec earlier(Graph.t(), String.t()) :: [value()]
  def earlier(graph, id) do
    case Graph.get(graph, id) do
      %Graph.Node{} = node ->
        homes = homes(graph)
        {top, _each?} = homes[id]
        before = Definition.reach(backwards(graph), [top])
        place = Enum.find_index(graph.nodes, &(&1.id == id))

        graph.nodes
        |> Enum.with_index()
        |> Enum.filter(fn {other, at} ->
          before?(other, at, {node, place, together?(graph, node)}, homes, before)
        end)
        |> Enum.flat_map(fn {other, _at} -> declared(other, graph) ++ given(other) end)
        |> Enum.uniq_by(& &1.path)

      _none ->
        []
    end
  end

  @doc """
  The paths the step `node` reads, each with the step it reads from (its name, or nil for the
  run's `input`, `trigger` and `run`), as `MishkaAutomation.Workflow.Definition.uses/1` finds them.
  """
  @spec uses(Graph.t(), Graph.Node.t()) :: [%{path: String.t(), from: String.t() | nil}]
  def uses(graph, %Graph.Node{type: type, data: data}) do
    step = data |> Kernel.||(%{}) |> Shapes.to_data() |> Map.put("type", type)

    for {path, _at} <- Definition.uses(step) do
      %{path: path, from: from(graph, path)}
    end
  end

  @doc "What the step `node` hands on: one value per field of its type's output, or its whole output."
  @spec gives(Graph.Node.t()) :: [value()]
  def gives(%Graph.Node{} = node), do: node |> given() |> Enum.map(&Map.put(&1, :from, nil))

  # The inputs the workflow declares on its Workflow tab, as a run hands them on.
  defp declared(node, graph) do
    fields = graph |> WorkflowInputs.of() |> WorkflowInputs.fields()

    for %{"name" => name} = field <- fields, name not in [nil, ""], TriggerPart.trigger?(node) do
      %{
        from: node.label,
        from_id: nil,
        path: "input." <> name,
        kind: Map.get(@input_kinds, field["type"], "text"),
        doc: field["help"] || field["label"]
      }
    end
  end

  defp given(node) do
    case TriggerPart.trigger?(node) do
      true ->
        [
          %{
            from: node.label,
            from_id: nil,
            path: "input",
            kind: "{…}",
            doc: gettext("What it started with.")
          },
          %{
            from: node.label,
            from_id: nil,
            path: "run.number",
            kind: "number",
            doc: gettext("The run's number in this site, a new one for each run.")
          }
        ]

      false ->
        outputs(node)
    end
  end

  defp outputs(%Graph.Node{id: id, label: label, type: type, data: data}) do
    base = "steps.#{id}.output"

    entries =
      case Plugins.fetch(:step_types, type) do
        {:ok, module} -> Output.entries(module, settings(data)) || Output.entries(module)
        :error -> []
      end

    case entries do
      [] ->
        [%{from: label, from_id: id, path: base, kind: "any", doc: nil}]

      entries ->
        for entry <- entries,
            do: %{
              from: label,
              from_id: id,
              path: base <> "." <> entry.name,
              kind: entry.kind,
              doc: entry.doc
            }
    end
  end

  @doc """
  A value as a chip says it: the step's name and the value's own name, "Coding agent · subject"; what
  no step gives by its path. The path itself is the chip's title.
  """
  @spec words(value()) :: String.t()
  def words(%{from_id: id, from: from, path: path}) when is_binary(id) do
    case String.replace_prefix(path, "steps.#{id}.output", "") do
      "" -> from
      "." <> name -> from <> " · " <> String.replace_prefix(name, "output.", "")
      _another -> path
    end
  end

  def words(%{path: path}), do: path

  defp settings(data), do: Shapes.to_data(data || %{})["settings"] || %{}

  defp from(graph, "steps." <> rest) do
    case Graph.get(graph, hd(String.split(rest, "."))) do
      %Graph.Node{label: label} -> label
      _none -> nil
    end
  end

  defp from(_graph, _path), do: nil

  # A node runs before `node` when it is the trigger, a step of a group before its top-level
  # group (not inside a for-each), or a step of its own group placed before it, unless that group
  # runs its steps at the same time.
  defp before?(other, at, {node, place, together?}, homes, before) do
    cond do
      other.id == node.id -> false
      TriggerPart.trigger?(other) -> true
      other.container == node.container -> at < place and not together?
      elem(homes[other.id], 0) == elem(homes[node.id], 0) -> false
      true -> outside?(other, homes[other.id], before)
    end
  end

  defp together?(graph, %{container: id}) do
    case Graph.get(graph, id) do
      %Graph.Container{data: data} -> Shapes.to_data(data || %{})["mode"] == "together"
      _none -> false
    end
  end

  defp outside?(node, {top, each?}, before),
    do: TriggerPart.trigger?(node) or (MapSet.member?(before, top) and not each?)

  # Each node's top-level group, and whether a for-each group holds it on the way up.
  defp homes(graph) do
    parents = Map.new(graph.containers, &{&1.id, &1.parent})
    modes = Map.new(graph.containers, &{&1.id, Shapes.to_data(&1.data || %{})["mode"]})
    Map.new(graph.nodes, &{&1.id, home_of(&1.container, parents, modes, [])})
  end

  defp home_of(nil, _parents, _modes, _seen), do: {nil, false}

  defp home_of(id, parents, modes, seen) do
    case {id in seen, parents[id]} do
      {true, _parent} ->
        {nil, false}

      {false, nil} ->
        {id, modes[id] == "for_each"}

      {false, parent} ->
        {top, each?} = home_of(parent, parents, modes, [id | seen])
        {top, each? or modes[id] == "for_each"}
    end
  end

  defp backwards(graph), do: for(edge <- graph.edges, forward?(edge), do: {edge.to, edge.from})

  # A pipe that runs forwards: not a loop back to a group the run passed.
  defp forward?(%Graph.Edge{max_visits: cap}) when is_integer(cap), do: false

  defp forward?(edge) do
    case Plugins.fetch(:pipe_kinds, Shapes.to_data(edge.data || %{})["kind"] || "always") do
      {:ok, kind} -> not PipeKind.back?(kind)
      :error -> true
    end
  end
end
