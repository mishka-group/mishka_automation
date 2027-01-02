# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Changed do
  @moduledoc """
  What one op of an agent did to a workflow's draft, as a sentence for a person (#323): "Added the
  step "Ask a person" to "Main".", "Set up "Fetch the page": Address, Method.". It is read from the op
  that landed and the draft before and after it (`MishkaAutomation.Builder.AgentOp`), with the names
  and the field labels the canvas shows, so nothing a model says is in it.

  The sentences are kept in rows and read by agents, so they are plain text.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Shapes
  alias MishkaAutomationWeb.Builder.{Helpers, TriggerPart}

  @doc "The sentence for `op`, which changed the graph `before` into `after_it`."
  @spec words(map(), map(), map()) :: String.t()
  # An agent may leave the group out: the step itself has it.
  def words(%{op: "add_step"}, before, after_it) do
    step = added(before.nodes, after_it.nodes)

    said(gettext_noop(~s(Added the step "{$step}" to "{$group}".)),
      step: name(step),
      group: group(after_it, step && Helpers.field(step, :container))
    )
  end

  def words(%{op: "set_up_step"} = op, before, after_it) do
    said(gettext_noop(~s(Set up "{$step}": {$fields}.)),
      step: step(before, op.step),
      fields: fields(op, node(before, op.step), node(after_it, op.step))
    )
  end

  def words(%{op: "rename_step"} = op, before, _after_it),
    do: renamed(step(before, op.step), op.name)

  def words(%{op: "move_step"} = op, before, after_it),
    do:
      said(gettext_noop(~s(Moved "{$step}" to "{$group}".)),
        step: step(before, op.step),
        group: group(after_it, op.group)
      )

  def words(%{op: "remove_step"} = op, before, _after_it),
    do: said(gettext_noop(~s(Removed the step "{$step}".)), step: step(before, op.step))

  def words(%{op: "add_group"}, before, after_it),
    do:
      said(gettext_noop(~s(Added the group "{$group}".)),
        group: name(added(before.containers, after_it.containers))
      )

  def words(%{op: "set_up_group"} = op, before, _after_it),
    do: said(gettext_noop(~s(Set up the group "{$group}".)), group: group(before, op.group))

  def words(%{op: "rename_group"} = op, before, _after_it),
    do: renamed(group(before, op.group), op.name)

  def words(%{op: "remove_group"} = op, before, _after_it),
    do: said(gettext_noop(~s(Removed the group "{$group}".)), group: group(before, op.group))

  # An agent may name the ends by a step of the group: the pipe itself has the groups.
  def words(%{op: "add_pipe"}, before, after_it) do
    pipe = added(before.edges, after_it.edges)

    said(
      gettext_noop(~s(Added a pipe from "{$from}" to "{$to}".)),
      ends(after_it, pipe && Helpers.field(pipe, :id))
    )
  end

  def words(%{op: "set_up_pipe"} = op, before, _after_it),
    do: said(gettext_noop(~s(Set up the pipe from "{$from}" to "{$to}".)), ends(before, op.pipe))

  def words(%{op: "remove_pipe"} = op, before, _after_it),
    do: said(gettext_noop(~s(Removed the pipe from "{$from}" to "{$to}".)), ends(before, op.pipe))

  def words(%{op: "copy_parts"} = op, before, _after_it) do
    said(gettext_noop("Copied {$parts}."),
      parts: Enum.map_join(op.parts, ", ", &~s("#{copied(before, &1)}"))
    )
  end

  def words(%{op: "move_pipe"} = op, before, _after_it) do
    said(
      gettext_noop(~s(The pipe from "{$from}" to "{$to}" is tried as number {$place} now.)),
      [place: op.place] ++ ends(before, op.pipe)
    )
  end

  def words(%{op: "set_trigger", start: "" <> id}, _before, after_it) do
    trigger = trigger_of(after_it, id)

    case Helpers.field(trigger, :id) == TriggerPart.main_id() do
      true ->
        main_start(trigger)

      false ->
        other_start(gettext_noop(~s("{$group}" now starts so: {$start}.)), trigger, after_it)
    end
  end

  def words(%{op: "set_trigger"}, _before, after_it),
    do: after_it |> node(TriggerPart.main_id()) |> main_start()

  def words(%{op: "add_start"}, before, after_it) do
    trigger = added(before.nodes, after_it.nodes)
    other_start(gettext_noop(~s(Added the start "{$group}": {$start}.)), trigger, after_it)
  end

  def words(%{op: "remove_start"} = op, before, _after_it) do
    trigger = trigger_of(before, op.start)

    said(gettext_noop(~s(Removed the start "{$group}".)),
      group: group(before, Helpers.field(trigger, :container))
    )
  end

  def words(%{op: "set_run_limit"} = op, _before, _after_it),
    do: said(gettext_noop("A run may take at most {$seconds} seconds now."), seconds: op.seconds)

  def words(%{op: "set_inputs"} = op, _before, _after_it) do
    case for(%{} = row <- op.fields, name = Shapes.to_data(row)["name"], do: name) do
      [] ->
        said(gettext_noop("It asks for nothing when it starts."), [])

      names ->
        said(gettext_noop("It asks for these when it starts: {$inputs}."),
          inputs: Enum.join(names, ", ")
        )
    end
  end

  @doc """
  The part of the graph `after_it` that `op` made or changed, as the canvas chooses it: its `step`,
  `group` or `pipe`, with `"new"` when it added it. One that took a part away has its id as `"gone"`,
  one about the whole workflow nothing.
  """
  @spec part(map(), map(), map()) :: %{optional(String.t()) => String.t() | true}
  def part(%{op: "add_step"}, before, after_it),
    do: new("step", added(before.nodes, after_it.nodes))

  def part(%{op: "add_group"}, before, after_it),
    do: new("group", added(before.containers, after_it.containers))

  def part(%{op: "add_pipe"}, before, after_it),
    do: new("pipe", added(before.edges, after_it.edges))

  def part(%{op: "set_trigger", start: "" <> id}, _before, after_it),
    do: %{"step" => after_it |> trigger_of(id) |> Helpers.field(:id)}

  def part(%{op: "set_trigger"}, _before, _after_it), do: %{"step" => TriggerPart.main_id()}

  def part(%{op: "add_start"}, before, after_it),
    do: new("step", added(before.nodes, after_it.nodes))

  def part(%{op: "remove_start", start: id}, before, _after_it),
    do: %{"gone" => before |> trigger_of(id) |> Helpers.field(:id)}

  def part(%{op: "copy_parts"}, before, after_it) do
    case added(before.containers, after_it.containers) do
      nil -> new("step", added(before.nodes, after_it.nodes))
      group -> new("group", group)
    end
  end

  def part(%{op: "remove_step", step: id}, _before, _after_it), do: %{"gone" => id}
  def part(%{op: "remove_group", group: id}, _before, _after_it), do: %{"gone" => id}
  def part(%{op: "remove_pipe", pipe: id}, _before, _after_it), do: %{"gone" => id}
  def part(%{step: step}, _before, _after_it) when is_binary(step), do: %{"step" => step}
  def part(%{pipe: pipe}, _before, _after_it) when is_binary(pipe), do: %{"pipe" => pipe}
  def part(%{group: group}, _before, _after_it) when is_binary(group), do: %{"group" => group}
  def part(_op, _before, _after_it), do: %{}

  defp new(_kind, nil), do: %{}
  defp new(kind, part), do: %{kind => Helpers.field(part, :id), "new" => true}

  @doc """
  The `lines` of one message, `{sentence, part}` each, with none on a part it added and took away
  again: of a second thought only what is left is told.
  """
  @spec net([{String.t(), map()}]) :: [{String.t(), map()}]
  def net(lines), do: lines |> Enum.reduce([], &heard/2) |> Enum.reverse()

  defp heard({_said, %{"gone" => id}} = line, told) do
    {since, before} = Enum.split_while(told, fn {_said, part} -> not added?(part, id) end)

    case before do
      [_added | earlier] ->
        Enum.reject(since, fn {_said, part} -> id in Map.values(part) end) ++ earlier

      [] ->
        [line | told]
    end
  end

  # What a filter finds is told once, as it finds it last.
  defp heard({_said, %{"finds" => true, "step" => id} = part} = line, told) when is_map(part),
    do: [line | Enum.reject(told, &match?({_before, %{"finds" => true, "step" => ^id}}, &1))]

  defp heard(line, told), do: [line | told]

  defp added?(part, id), do: part["new"] == true and id in Map.values(part)

  defp renamed(from, to),
    do: said(gettext_noop(~s(Renamed "{$from}" to "{$to}".)), from: from, to: to)

  defp main_start(trigger),
    do: said(gettext_noop("It now starts so: {$start}."), start: start(trigger))

  defp other_start(sentence, trigger, document),
    do:
      said(sentence,
        group: group(document, Helpers.field(trigger, :container)),
        start: start(trigger)
      )

  # The trigger a start is named by: its own id, or the id of its group.
  defp trigger_of(document, id) do
    Enum.find(
      document.nodes,
      &(TriggerPart.trigger?(Shapes.to_data(&1)) and
          id in [Helpers.field(&1, :id), Helpers.field(&1, :container)])
    )
  end

  defp copied(document, id) do
    case node(document, id) do
      nil -> group(document, id)
      node -> name(node)
    end
  end

  defp start(nil), do: TriggerPart.label(nil)

  defp start(node) do
    %{"type" => type} = trigger = TriggerPart.of_node(node)

    case Plugins.fetch(:trigger_types, type) do
      {:ok, module} -> module.title(trigger["settings"] || %{})
      :error -> TriggerPart.label(type)
    end
  end

  # The fields it set, by the labels its Setup and its Guard draw. An agent often sends a step's
  # settings whole: the ones that were so already are not told, unless all were.
  defp fields(op, node, now) do
    labels = labels(node)
    {was, is} = {settings(node), settings(now)}
    sent = op.settings |> Kernel.||(%{}) |> Map.keys() |> Enum.map(&to_string/1)
    rules = op.setup |> Kernel.||(%{}) |> Map.keys() |> Enum.map(&to_string/1)

    case Enum.reject(sent, &(was[&1] == is[&1])) ++ rules do
      [] -> sent
      changed -> Enum.uniq(changed)
    end
    |> Enum.map_join(", ", &Map.get(labels, &1, Draft.label(&1)))
  end

  defp settings(nil), do: %{}

  defp settings(node),
    do:
      node |> Helpers.field(:data) |> Kernel.||(%{}) |> Shapes.to_data() |> Map.get("settings") ||
        %{}

  defp labels(nil), do: %{}

  defp labels(node) do
    with {:ok, module} <- Plugins.fetch(:step_types, Helpers.field(node, :type)),
         true <- function_exported?(module, :labels, 0) do
      Map.new(module.labels(), fn {name, label} -> {to_string(name), label} end)
    else
      _no_words_of_its_own -> %{}
    end
  end

  defp ends(document, id) do
    pipe = Enum.find(document.edges, &(Helpers.field(&1, :id) == id))
    from = pipe && Helpers.field(pipe, :from)
    to = pipe && Helpers.field(pipe, :to)
    [from: group(document, from), to: group(document, to)]
  end

  # The part an op added: one goes anywhere among its group's, never surely last.
  defp added(before, after_it) do
    had = MapSet.new(before, &Helpers.field(&1, :id))
    Enum.find(after_it, &(Helpers.field(&1, :id) not in had))
  end

  defp step(document, id), do: document |> node(id) |> name()

  defp group(document, id) do
    document.containers |> Enum.find(&(Helpers.field(&1, :id) == id)) |> name()
  end

  defp node(document, id), do: Enum.find(document.nodes, &(Helpers.field(&1, :id) == id))

  defp name(nil), do: ""
  defp name(part), do: Helpers.field(part, :label) || Helpers.field(part, :id)

  defp said(sentence, bindings), do: plain("default", sentence, bindings)
end
