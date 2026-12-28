# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.TriggerPart do
  @moduledoc """
  How a workflow starts, as its own parts on the builder's canvas (#33): one trigger node per
  start, the first card of its start group, drawn in the Triggers colour ("A URL arrives" in the
  design). Each is one of the draft's `triggers` (`MishkaAutomation.Workflow.Trigger`), never a
  step: the engine never runs it, it has no status of its own, and it cannot be moved or renamed
  by hand.

  On the builder's graph a trigger is a node of the type `"trigger"` whose id is its start's key:
  `"trigger"` for the main one (`main_id/0`), `trigger_2`, `trigger_3`, ... for the others. Its
  `data` holds the trigger as the draft keeps it, under `"trigger"`
  (`%{"trigger" => %{"type", "settings"}}`); the main one also holds the workflow's own run limit.
  `MishkaAutomationWeb.Builder.Document` puts them there on load and takes them out on save, the
  main one first (`ordered/1`).

  The library's Triggers family (`entries/0`) sets them: pressing "Schedule" makes the chosen
  start a schedule as one undo step (`set/3`, `MishkaCmsCore.Builder.Kind.Document`'s
  `{:ops, ops, label}`): the selected trigger, or the start group holding the selected part, else
  the main one. "Add another start" (`add_start/2`) adds a start group with a trigger by hand in
  it, as one undo step, up to the site's `MishkaAutomation.Settings.Defaults.max_starts/1`. The
  Step tab sets up what a trigger starts on ("Starts as"), and removes a start other than the main
  one (`remove_start/2`), naming first the lines that meet into it (`meeting/2`).
  """
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Workflow.{Draft, Trigger}
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Builder.Helpers
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.{Layout, Scene}

  @type_name "trigger"
  @order ~w(schedule webhook event chat signal manual)
  @start_entry "trigger.start"

  @doc "The id of the main trigger's node on the builder's graph, its start's key."
  @spec main_id() :: String.t()
  def main_id, do: Trigger.main_key()

  @doc "Whether a node of the builder's graph is a trigger, the main one or another."
  @spec trigger?(map() | nil) :: boolean()
  def trigger?(%{type: @type_name}), do: true
  def trigger?(%{"type" => @type_name}), do: true
  def trigger?(_node), do: false

  @doc "Whether a node of the builder's graph is the main trigger."
  @spec main?(map() | nil) :: boolean()
  def main?(node) when is_map(node), do: trigger?(node) and Helpers.field(node, :id) == main_id()
  def main?(_node), do: false

  @doc "The trigger nodes of `nodes` in the draft's order: the main one first, then the others as they come."
  @spec ordered([map()]) :: [map()]
  def ordered(nodes) do
    {main, others} = nodes |> Enum.filter(&trigger?/1) |> Enum.split_with(&main?/1)
    main ++ others
  end

  @doc "The main trigger a draft keeps, the first of its `triggers`, or a trigger by hand when it keeps none."
  @spec of_draft(map()) :: map()
  def of_draft(%{"triggers" => [%{"type" => type} = trigger | _]}) when is_binary(type),
    do: trigger

  def of_draft(%{"triggers" => [%{"unread" => _kept} = trigger | _]}),
    do: trigger |> Map.take(["unread", "key", "group"]) |> Map.put("type", "manual")

  def of_draft(_draft), do: %{"type" => "manual"}

  @doc """
  The trigger's node `key` (its start's key): in `group`, first, with the trigger in its data,
  and for the main one the workflow's own time limit for a run (`limits.max_run_seconds`, `nil`
  for the site's), which is set up beside it.
  """
  @spec node(String.t(), map(), String.t(), integer() | nil) :: map()
  def node(key, trigger, group, run_limit \\ nil) do
    %{
      id: key,
      container: group,
      type: @type_name,
      label: label(trigger["type"]),
      line: line(trigger),
      icon: icon(trigger["type"]),
      tone: "trigger",
      data: data(key, trigger, run_limit)
    }
  end

  defp data(key, trigger, run_limit) do
    case key == main_id() do
      true -> %{"trigger" => trigger, "max_run_seconds" => run_limit}
      false -> %{"trigger" => trigger}
    end
  end

  @doc "The workflow's own time limit for a run its node holds, or `nil` for the site's."
  @spec run_limit(map()) :: non_neg_integer() | nil
  def run_limit(%_{} = node), do: node |> Map.from_struct() |> run_limit()

  def run_limit(node) do
    case stringified(node)["data"] do
      %{"max_run_seconds" => seconds} when is_integer(seconds) and seconds >= 0 -> seconds
      _none -> nil
    end
  end

  @doc "The trigger its node holds."
  @spec of_node(map()) :: map()
  def of_node(%_{} = node), do: node |> Map.from_struct() |> of_node()

  def of_node(node) do
    data = stringified(node)["data"] || %{}
    of_draft(%{"triggers" => [data["trigger"]]})
  end

  # The graph keeps what an op put in a node's data with the keys it was given, atoms or text; the
  # draft keeps text.
  defp stringified(%{} = map) when not is_struct(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), stringified(value)} end)

  defp stringified(value), do: value

  @doc """
  The Triggers family of the library: one tile per way a workflow starts, pressed to set the
  chosen start (`pick: false`), then "Add another start", pressed to add one. Carried a little, a
  tile says so on the canvas (`drag_tip`).
  """
  @spec entries() :: [map()]
  def entries do
    tip = gettext("A trigger is not dragged. Press it to change the chosen start's trigger.")

    ways =
      for type <- @order do
        %{
          key: "trigger." <> type,
          trigger: type,
          label: label(type),
          icon: icon(type),
          svg: Icons.path(icon(type)),
          line: Design.trigger_text(%{"type" => type}),
          words: words(type),
          pick: false,
          drag_tip: tip
        }
      end

    ways ++
      [
        %{
          key: @start_entry,
          start: true,
          label: gettext("Add another start"),
          icon: "plus",
          svg: Icons.path("plus"),
          line: gettext("A new start group with its own trigger and line of steps."),
          pick: false,
          drag_tip: gettext("A start is not dragged. Press it to add one below the others.")
        }
      ]
  end

  # What the Library finds a way to start by beside what its tile says.
  defp words(type) do
    case Plugins.fetch(:trigger_types, type) do
      {:ok, module} -> Plugins.asked_by(module)
      :error -> type
    end
  end

  @doc """
  The ops that make `type` the trigger of the chosen start (`chosen/2`), and the name of that
  undo step. Settings of the same type are kept; another type starts with none.
  """
  @spec set(String.t(), map(), map()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def set(type, document, ctx) do
    case type in Trigger.types() and chosen(document, ctx) do
      false ->
        {:error, gettext("This way to start is not known.")}

      nil ->
        {:error, gettext("This workflow has no group to start in. Add a group first.")}

      node ->
        current = of_node(node)
        id = Helpers.field(node, :id)

        trigger =
          case current["type"] do
            ^type -> current
            _other -> current |> Map.take(~w(key group)) |> Map.put("type", type)
          end

        {:ops,
         [
           %{"kind" => "set_data", "id" => id, "path" => ["trigger"], "value" => trigger},
           %{"kind" => "rename", "id" => id, "label" => label(type)}
         ], set_words(node, document, type)}
    end
  end

  defp set_words(node, document, type) do
    case main?(node) do
      true ->
        gettext("The workflow starts: {$how}", how: label(type))

      false ->
        gettext("\"{$start}\" starts: {$how}",
          start: start_name(document, node),
          how: label(type)
        )
    end
  end

  @doc """
  The trigger node a Triggers tile sets: the chosen one on the page (the ctx's `selection`, which
  the builder hands `new_node/3`), or the one in the start group that holds the chosen step or
  group, else the main one.
  """
  @spec chosen(map(), map()) :: map() | nil
  def chosen(document, ctx) do
    triggers = ordered(nodes(document))

    Enum.find(triggers, &(Helpers.field(&1, :container) == chosen_start(document, ctx))) ||
      List.first(triggers)
  end

  defp chosen_start(document, %{selection: {_type, id}}), do: top(document, holder(document, id))

  defp chosen_start(_document, _ctx), do: nil

  defp holder(document, id) do
    case Enum.find(nodes(document), &(Helpers.field(&1, :id) == id)) do
      nil -> id
      node -> Helpers.field(node, :container)
    end
  end

  # The top-level group `id` sits in, itself when it is one; `seen` stops a circle of parents.
  defp top(document, id), do: top(document, id, [])

  defp top(document, id, seen) when is_binary(id) do
    case Enum.find(containers(document), &(Helpers.field(&1, :id) == id)) do
      nil ->
        nil

      container ->
        parent(document, id, Helpers.field(container, :parent), seen)
    end
  end

  defp top(_document, _id, _seen), do: nil

  defp parent(_document, id, parent, _seen) when parent in [nil, ""], do: id

  defp parent(document, id, parent, seen) do
    case id in seen do
      true -> id
      false -> top(document, parent, [id | seen])
    end
  end

  @doc """
  "Add another start": a new top-level group below the others with a trigger by hand first in
  it, as one undo step, or the sentence that refuses it once the workflow has as many starts as
  its site allows (`MishkaAutomation.Settings.Defaults.max_starts/1`, the workflow's site the
  editor's session keeps).
  """
  @spec add_start(map(), map()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def add_start(document, ctx) do
    count = document |> nodes() |> Enum.count(&trigger?/1)
    max = Defaults.max_starts(Document.site_of(ctx))

    case count < max do
      true ->
        {:ops, start_ops(document, count + 1), gettext("Added a start")}

      false ->
        {:error,
         gettext(
           ".input {$count :number}\n.match $count\none {{This site allows one start in a workflow.}}\n* {{This site allows at most {$count} starts in a workflow. Remove one to add another.}}",
           count: max
         )}
    end
  end

  defp start_ops(document, n) do
    taken = document |> parts() |> MapSet.new(&Helpers.field(&1, :id))
    key = Enum.find(Stream.map(Stream.iterate(2, &(&1 + 1)), &"trigger_#{&1}"), &free?(&1, taken))
    group = Enum.find(Stream.map(Stream.iterate(n, &(&1 + 1)), &"start_#{&1}"), &free?(&1, taken))
    {x, y} = below(document)
    trigger = %{"type" => "manual", "key" => key, "group" => group}

    item =
      key |> node(trigger, group) |> Map.new(fn {name, value} -> {to_string(name), value} end)

    [
      %{
        "kind" => "add_container",
        "item" => %{
          "id" => group,
          "label" => plain("default", gettext_noop("Start {$n}"), n: n),
          "badge" => Document.mode_label("in_order"),
          "x" => x,
          "y" => y,
          "data" => %{"mode" => "in_order", "rules" => %{}}
        }
      },
      %{
        "kind" => "add_node",
        "container" => group,
        "index" => 0,
        "item" => item
      }
    ]
  end

  defp free?(id, taken), do: not MapSet.member?(taken, id)

  # Under every group on the stage, at its left edge: each start's line reads from the left.
  defp below(document) do
    case Graph.builder(document) do
      {:ok, graph} ->
        options = Scene.options(MishkaAutomationWeb.Builder.WorkflowKind)
        %{h: h} = Layout.bounds(graph, options)
        Layout.land(graph, %{}, Keyword.put(options, :at, {Layout.edge(), h}))

      {:error, _unreadable} ->
        {Layout.edge(), Layout.edge()}
    end
  end

  @doc """
  The ops that remove the start whose trigger node is `id`, as one undo step: the trigger node,
  and its start group too when it holds nothing else (no step, no group inside it), with the
  pipes of that group. Otherwise the group stays with its steps, which no start reaches any more, as the Audit says,
  and every pipe that joins another line into or out of the start's line goes with the trigger:
  that line is in no start's line any more, so such a pipe would join nothing. Nothing else is
  removed. The main start is never removed. The ops go through the editor's
  session with `params: %{"remove_start" => id}`, which `check/3` reads to let the trigger go.
  """
  @spec remove_start(map(), String.t()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def remove_start(document, id) do
    case Enum.find(nodes(document), &(Helpers.field(&1, :id) == id and trigger?(&1))) do
      nil ->
        {:error, gettext("That start is no longer on the canvas.")}

      node ->
        case main?(node) do
          true -> {:error, main_stays()}
          false -> {:ops, removal_ops(document, node), removed_words(document, node)}
        end
    end
  end

  @doc "The sentence that keeps the main start."
  @spec main_stays() :: String.t()
  def main_stays,
    do:
      gettext(
        "The main start stays: the workflow starts there. Choose another way to start in the library's Triggers."
      )

  defp removal_ops(document, node) do
    id = Helpers.field(node, :id)
    group = Helpers.field(node, :container)
    trigger_op = %{"kind" => "remove_node", "id" => id}

    case alone?(document, id, group) do
      true ->
        pipes = Enum.uniq(own_ops(document, group) ++ meet_ops(document, id))
        [trigger_op | pipes] ++ [%{"kind" => "remove_container", "id" => group}]

      false ->
        [trigger_op | meet_ops(document, id)]
    end
  end

  # The pipes that leave or enter the start's own group.
  defp own_ops(document, group) do
    for edge <- edges(document),
        group in [Helpers.field(edge, :from), Helpers.field(edge, :to)],
        do: %{"kind" => "remove_edge", "id" => Helpers.field(edge, :id)}
  end

  # The pipes that join another line into or out of the line of the start `id`.
  defp meet_ops(document, id) do
    line = document |> Document.to_draft() |> Draft.lines() |> Map.get(id, MapSet.new())

    for edge <- edges(document),
        Document.meet?(edge),
        MapSet.member?(line, Helpers.field(edge, :from)) or
          MapSet.member?(line, Helpers.field(edge, :to)),
        do: %{"kind" => "remove_edge", "id" => Helpers.field(edge, :id)}
  end

  defp alone?(document, id, group) do
    not Enum.any?(
      nodes(document),
      &(Helpers.field(&1, :container) == group and Helpers.field(&1, :id) != id)
    ) and
      not Enum.any?(containers(document), &(Helpers.field(&1, :parent) == group))
  end

  defp removed_words(document, node),
    do: gettext("Removed the start \"{$start}\"", start: start_name(document, node))

  @doc """
  The names of the other starts whose lines meet into the line of the start `id` (a pipe that
  joins another line enters one of its groups, `MishkaAutomation.PipeKind.meets?/1`): the lines
  that lose their way in when it is removed. Each is its start group's name, in the starts' order.
  """
  @spec meeting(map(), String.t()) :: [String.t()]
  def meeting(document, id) do
    draft = Document.to_draft(document)
    lines = Draft.lines(draft)
    own = Map.get(lines, id, MapSet.new())

    froms =
      for edge <- edges(document),
          Document.meet?(edge),
          MapSet.member?(own, Helpers.field(edge, :to)),
          {key, line} <- lines,
          key != id,
          MapSet.member?(line, Helpers.field(edge, :from)),
          into: MapSet.new(),
          do: key

    for {key, name} <- Draft.start_names(draft["triggers"], draft["groups"]),
        MapSet.member?(froms, key),
        do: name
  end

  @doc "The name a start is known by: its start group's name."
  @spec start_name(map(), map()) :: String.t()
  def start_name(document, node) do
    group = Helpers.field(node, :container)

    Enum.find_value(containers(document), group, fn container ->
      Helpers.field(container, :id) == group && Helpers.field(container, :label)
    end)
  end

  defp nodes(%{nodes: nodes}) when is_list(nodes), do: nodes
  defp nodes(%{"nodes" => nodes}) when is_list(nodes), do: nodes
  defp nodes(_document), do: []

  defp containers(%{containers: containers}) when is_list(containers), do: containers
  defp containers(%{"containers" => containers}) when is_list(containers), do: containers
  defp containers(_document), do: []

  defp edges(%{edges: edges}) when is_list(edges), do: edges
  defp edges(%{"edges" => edges}) when is_list(edges), do: edges
  defp edges(_document), do: []

  defp parts(document), do: containers(document) ++ nodes(document) ++ edges(document)

  @doc "The name of a way to start, as the library's tile and the card say it."
  @spec label(String.t() | nil) :: String.t()
  def label("schedule"), do: gettext("Schedule")
  def label("webhook"), do: gettext("Webhook")
  def label("event"), do: gettext("CMS event")
  def label("chat"), do: gettext("Chat message")
  def label("signal"), do: gettext("Signal")
  def label(_manual), do: gettext("By hand")

  @doc "The design icon of a way to start."
  @spec icon(String.t() | nil) :: String.t()
  def icon(type) do
    case Enum.find(Design.trigger_kinds(), &(Atom.to_string(&1) == type)) do
      nil -> "play"
      kind -> Design.trigger_kind(kind).icon
    end
  end

  @doc ~s(The small line under the trigger's name: what it starts on, "On a schedule · 0 9 * * 1".)
  @spec line(map()) :: String.t()
  def line(trigger), do: Design.trigger_text(trigger)

  @doc "The guarded module of the trigger's settings, or `nil` when it takes none."
  @spec settings_module(map()) :: module() | nil
  def settings_module(%{"type" => type}) when is_binary(type) do
    case type in Trigger.types() do
      true -> Trigger.settings_module(type)
      false -> nil
    end
  end

  def settings_module(_trigger), do: nil

  @doc "Whether `trigger` is set up: it takes no settings, or its settings build with its module."
  @spec set_up?(map()) :: boolean()
  def set_up?(trigger) do
    case settings_module(trigger) do
      nil -> true
      module -> match?({:ok, _built}, module.builder(trigger["settings"] || %{}))
    end
  end
end
