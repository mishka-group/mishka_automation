# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Document do
  @moduledoc """
  The workflow builder's document (`MishkaCmsCore.Builder.Kind.Document`): how the builder reads,
  checks and writes one workflow's draft (`MishkaAutomation.Workflow.Draft`).

  The builder edits a `MishkaCmsBuilder.Graph`; a workflow draft is groups, steps and pipes. Each
  maps to one part of the graph and back, ids kept, so a step's `steps.<id>.output` paths stay true:

  | Draft | Graph | Kept in `data` |
  |---|---|---|
  | a group (`key`, `name`, `mode`, `x`, `y`, `note`) | a container (`id`, `label`, `badge`, `x`, `y`, `note`) | `mode`, `rules`, `parent`, `place` |
  | a step (`id`, `type`, `name`, `group`) | a node (`id`, `type`, `label`, `container`) | `settings`, `timeout_seconds`, `retry`, `note` |
  | a pipe (`from`, `to`, `on`, `label`, `tone`, `max_visits`) | an edge (its kept `id`, the same) | `condition`, `at_cap` |

  A pipe keeps its edge's id for the whole session and across a save: the draft's `metadata` holds
  the ids in the pipes' order (`"pipe_ids"`), and a pipe without one is `p<n>` by its place. A
  problem the draft names by a pipe's place is pinned on the edge at that place.

  The draft's `trigger` is its own part on the canvas (`MishkaAutomationWeb.Builder.TriggerPart`):
  the node `"trigger"`, first in the first group, which goes back to the draft's `trigger` and is
  never a step. Its `meta`, `inputs`, `limits` and `metadata` ride in the graph's `meta` under
  `"draft"`, untouched, and go back as they came, but for one mark: a draft the builder saved says
  `"placed" => true` in its `metadata`. A draft without that mark whose groups all sit at the
  stage's corner (made in code, never placed) is laid out in columns on load
  (`MishkaCmsBuilder.Graph.Layout.tidy/2`); a draft the builder saved keeps its places, even one
  group or groups stacked at the corner by hand. No group is ever placed past the stage's edge,
  and a step that sits in no group goes into a group "Start".

  Every part of the canvas has its own id, but a draft may give a group the key of one of its
  steps (one group per step, `a` holding step `a`, as drafts written in code often do). Such a
  group opens under a free key (`<key>_group`), its steps and pipes with it, and the next save
  writes that key. A draft whose ids clash another way (a step called `trigger`) opens nothing
  and says so in a sentence.

  `load/1` opens the editor for whoever may change the draft; a project's viewer or runner is told
  they can see the workflow but not change it, and reads it on its pages instead. A workflow the
  actor may not read, of another site or of no project of theirs, and one that is not there, are
  refused with the same sentence, so the answer does not tell which ids exist.

  `save/2` writes the draft through the workflow's `:save_draft` as the actor, so every policy and
  every rule stays the workflow's, and hands back what `MishkaAutomation.Workflow.Draft.definition/1`
  found, each problem on its step or pipe. `check/3` holds #33's rules on a change before it is
  made; `problems/2` is what the draft as it stands would not publish with.

  The Code view and the code drawer are the draft as JSON, read back through the draft's guarded
  shape (`MishkaAutomationWeb.Builder.Code`). A step put on a pipe becomes its own group between
  the pipe's two groups (`splice/4`), and a copied step (paste, duplicate) gets the next free id
  of its own and "copy" in its name (`new_node/3` handed the node with the `copy_of` id it was
  copied from).

  Each problem of `problems/2` is pinned where it is, so the builder marks the part and a press in
  Checks chooses it: a step's on its node, its sentence led by the step's name when it is about
  one of the step's own settings ("Call it: URL is required."); a pipe's, named by its place, on
  the edge at that place, but for a pipe that joins a group with no steps yet, which is the
  group's ("Group Start has no steps yet." on the group); a group's on its container, led by the
  group's name.

  `problems/2` also holds the open to-do items the draft decides
  (`MishkaAutomation.Builder.Publishing.findings/2`), so the builder's stage stops a publish with
  them. Publishing is `publish/3` (`MishkaAutomation.Builder.Publishing`), the Preview a sandbox
  try of the draft (`preview/4`, `MishkaAutomationWeb.Builder.Preview`), and a named draft, a
  version or the live version opens through `snapshot/2` (`MishkaAutomationWeb.Builder.Snapshot`).

  The latest run of the workflow is drawn over the canvas (`topics/1`, `overlay/3`, through
  `MishkaAutomationWeb.Builder.Live`).

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :save, :start | :stop | :exception]`, a span around one
      save, with the metadata `:workflow_id` and, on `:stop`, `:outcome` (`:saved` or `:refused`)
      and `:problems` (how many the saved draft has).
  """

  @behaviour MishkaCmsCore.Builder.Kind.Document

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Defaults, Plugins, Shapes, StepTypes, Workflow}
  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomationWeb.Builder.{Library, TriggerPart}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Layout
  alias MishkaCmsBuilder.Graph.Scene

  @group_key ~r/^[a-z][a-z0-9_]*$/
  @step_name 40
  @group_name 24
  @pipe_name 28
  @base "/admin/dashboard/automation"

  @impl true
  def load(%{id: id, actor: actor}) when is_binary(id) do
    case Ash.get(Workflow, id, action: :read_any, actor: actor, load: [:live_version]) do
      {:ok, workflow} -> editable(workflow, actor)
      {:error, _refused_or_gone} -> {:error, closed()}
    end
  end

  def load(_ctx), do: {:error, closed()}

  defp closed, do: gettext("This workflow is not one you may open here.")

  defp editable(workflow, actor) do
    case Ash.can?({workflow, :save_draft, %{draft: workflow.draft}}, actor,
           tenant: workflow.site_id
         ) do
      true ->
        loaded(workflow)

      false ->
        {:error,
         gettext(
           "You can see this workflow but not change it. A project editor can open it here."
         )}
    end
  end

  defp loaded(workflow) do
    case workflow |> with_run_limit() |> to_graph() |> Graph.builder() do
      {:ok, graph} ->
        {:ok, opened(workflow, graph)}

      {:error, _errors} ->
        {:error,
         gettext(
           "This draft has two parts with the same name, so the builder cannot open it. Give every step, group and pipe its own name."
         )}
    end
  end

  defp opened(workflow, graph) do
    %{
      document: placed(graph, stringified(workflow.draft)),
      title: workflow.name,
      crumbs: [{gettext("Automation"), @base}, {gettext("Workflows"), @base <> "/workflows"}],
      back: @base <> "/workflows",
      meta: %{
        workflow_id: workflow.id,
        site_id: workflow.site_id,
        level: workflow.level,
        state: workflow.state,
        live_number: workflow.live_version && workflow.live_version.number
      }
    }
  end

  # A draft the builder saved keeps its places. One made in code whose groups were never placed
  # (all at the corner) is laid out in columns, so it opens readable.
  defp placed(graph, %{"metadata" => %{"placed" => true}}), do: graph

  defp placed(%Graph{containers: containers} = graph, _draft) do
    case Enum.all?(containers, &(&1.x <= Layout.edge() and &1.y <= Layout.edge())) do
      true -> Layout.tidy(graph)
      false -> graph
    end
  end

  @doc """
  The graph attrs (`MishkaCmsBuilder.Graph.builder/1`) of a stored draft. A step in no group, or in
  a group that is not there, goes into a group "Start".
  """
  @spec to_graph(map()) :: map()
  def to_graph(draft) when is_map(draft) do
    stored_steps = Enum.map(list(draft, "steps"), &stringified/1)
    rekeyed = rekeyed(list(draft, "groups"), stored_steps)
    groups = Enum.map(list(draft, "groups"), &rekey(&1, rekeyed, ["key", "parent"]))
    keys = MapSet.new(groups, &text(&1, "key"))
    steps = Enum.map(stored_steps, &(&1 |> rekey(rekeyed, ["group"]) |> homed(keys)))

    groups =
      case (groups == [] or Enum.any?(steps, &(&1["group"] == start_key()))) and
             not MapSet.member?(keys, start_key()) do
        true -> groups ++ [%{"key" => start_key(), "name" => gettext("Start")}]
        false -> groups
      end

    plain_draft = stringified(draft)

    trigger =
      plain_draft
      |> TriggerPart.of_draft()
      |> TriggerPart.node(first_key(groups), get_in(plain_draft, ["limits", "max_run_seconds"]))

    taken = MapSet.new([TriggerPart.id() | Enum.map(groups ++ steps, &(&1["key"] || &1["id"]))])
    pipes = Enum.map(list(draft, "pipes"), &rekey(&1, rekeyed, ["from", "to"]))

    %{
      containers: Enum.map(groups, &container(&1, keys)),
      nodes: [trigger | Enum.map(steps, &step_node/1)],
      edges: edges(pipes, get_in(plain_draft, ["metadata", "pipe_ids"]), taken),
      meta: %{"draft" => Map.take(plain_draft, ~w(meta inputs limits metadata))}
    }
  end

  # A pipe keeps the id it had on the canvas: a save writes the ids, in the pipes' order, into the
  # draft's `metadata` (`"pipe_ids"`). A pipe with no kept id, or one already taken, is `p<n>` by
  # its place.
  defp edges(pipes, kept, taken) do
    kept = if is_list(kept), do: kept, else: []

    {edges, _taken} =
      pipes
      |> Enum.with_index(1)
      |> Enum.map_reduce(taken, fn {pipe, n}, taken ->
        id = pipe_id(Enum.at(kept, n - 1), n, taken)
        {edge(pipe, id), MapSet.put(taken, id)}
      end)

    edges
  end

  defp pipe_id(kept, n, taken) do
    [kept]
    |> Stream.concat(numbered("p#{n}"))
    |> Enum.find(&free_id?(&1, taken))
  end

  defp free_id?(id, taken) when is_binary(id) and id != "",
    do: String.length(id) <= 80 and not MapSet.member?(taken, id)

  defp free_id?(_id, _taken), do: false

  # On the canvas a group, a step and the trigger each need their own id. A group whose key is
  # also a step's id opens under a free key, `<key>_group`, and its steps and pipes follow it.
  defp rekeyed(groups, steps) do
    step_ids = MapSet.new([TriggerPart.id() | Enum.map(steps, & &1["id"])])
    taken = MapSet.union(step_ids, MapSet.new(groups, &text(&1, "key")))

    {renamed, _taken} =
      Enum.reduce(groups, {%{}, taken}, fn group, {renamed, taken} ->
        key = text(group, "key")

        case is_binary(key) and MapSet.member?(step_ids, key) do
          true ->
            free = free_key(key, taken)
            {Map.put(renamed, key, free), MapSet.put(taken, free)}

          false ->
            {renamed, taken}
        end
      end)

    renamed
  end

  defp free_key(key, taken) do
    free_name(String.slice(key, 0, 16) <> "_group", taken)
  end

  # `base`, then `base_2`, `base_3`, ...: the first that is not taken.
  defp free_name(base, taken),
    do: base |> numbered() |> Enum.find(&(not MapSet.member?(taken, &1)))

  defp numbered(base) do
    Stream.iterate(1, &(&1 + 1))
    |> Stream.map(fn
      1 -> base
      n -> "#{base}_#{n}"
    end)
  end

  defp rekey(item, renamed, fields) do
    Enum.reduce(fields, stringified(item), fn field, item ->
      case Map.fetch(renamed, item[field]) do
        {:ok, key} -> Map.put(item, field, key)
        :error -> item
      end
    end)
  end

  defp start_key, do: "start"

  @doc """
  The draft of `workflow` with its own run limit in `limits.max_run_seconds`, where the trigger's
  part reads it: the limit is kept on the workflow (`MishkaAutomation.Workflow`'s
  `max_run_seconds`), and the draft the builder saves carries it back.
  """
  @spec with_run_limit(map()) :: map()
  def with_run_limit(%{draft: draft, max_run_seconds: seconds}) do
    limits = draft |> stringified() |> Map.get("limits") || %{}

    Map.put(
      stringified(draft),
      "limits",
      Map.put(stringified(limits), "max_run_seconds", seconds)
    )
  end

  defp first_key([group | _rest]), do: text(group, "key")

  defp homed(step, keys) do
    step = stringified(step)

    case MapSet.member?(keys, step["group"]) do
      true -> step
      false -> Map.put(step, "group", start_key())
    end
  end

  # A parent that is not a group of the draft is left out; the draft's problems name it.
  defp container(group, keys) do
    group = stringified(group)
    mode = group["mode"] || "in_order"
    parent = if MapSet.member?(keys, group["parent"]), do: group["parent"]
    {x, y} = Layout.clamp(round(group["x"] || 0), round(group["y"] || 0))

    %{
      id: group["key"],
      parent: parent,
      label: group["name"] || group["key"],
      badge: mode_label(mode),
      note: group["note"],
      x: x,
      y: y,
      data: %{
        "mode" => mode,
        "rules" => group["rules"] || %{},
        "place" => group["place"]
      }
    }
  end

  defp step_node(step) do
    %{
      id: step["id"],
      container: step["group"],
      type: step["type"],
      label: step["name"] || step["id"],
      line: Library.line(step),
      icon: Library.icon(step["type"]),
      tone: Library.tone(step["type"]),
      data: %{
        "settings" => step["settings"] || %{},
        "timeout_seconds" => step["timeout_seconds"],
        "retry" => step["retry"] || %{},
        "note" => step["note"]
      }
    }
  end

  defp edge(pipe, id) do
    pipe = stringified(pipe)

    %{
      id: id,
      from: pipe["from"],
      to: pipe["to"],
      on: pipe["on"],
      label: pipe_label(pipe),
      tone: pipe["tone"] || "plain",
      max_visits: pipe["max_visits"],
      data: %{
        "name" => pipe["label"],
        "condition" => pipe["condition"],
        "at_cap" => pipe["at_cap"]
      }
    }
  end

  @doc """
  The words on a pipe: its name, and for a loop its cap ("Go back, max 2", or the name with
  ", max 2").
  """
  @spec pipe_label(map()) :: String.t() | nil
  def pipe_label(%{"max_visits" => cap} = pipe) when is_integer(cap) do
    case pipe["label"] do
      name when name in [nil, ""] -> gettext("Go back, max %{cap}", cap: cap)
      name -> gettext("%{name}, max %{cap}", name: name, cap: cap)
    end
  end

  def pipe_label(pipe), do: pipe["label"]

  @doc ~s(How a group mode reads on a group's badge: "in order", "at the same time", "for each item".)
  @spec mode_label(String.t()) :: String.t()
  def mode_label("in_order"), do: gettext("in order")
  def mode_label("together"), do: gettext("at the same time")
  def mode_label("for_each"), do: gettext("for each item")

  def mode_label(key) do
    case Plugins.fetch(:group_modes, key) do
      {:ok, mode} -> String.downcase(mode.label())
      :error -> key
    end
  end

  @impl true
  def save(document, %{id: id, actor: actor}) do
    :telemetry.span([:mishka_cms, :automation_builder, :save], %{workflow_id: id}, fn ->
      result = write(document, id, actor)
      {result, stop_meta(result, id)}
    end)
  end

  defp stop_meta({:ok, %{problems: problems}}, id),
    do: %{workflow_id: id, outcome: :saved, problems: length(problems)}

  defp stop_meta(_refused, id), do: %{workflow_id: id, outcome: :refused, problems: 0}

  defp write(document, id, actor) do
    draft = to_draft(document)

    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor),
         {:ok, saved} <-
           MishkaAutomation.save_draft(workflow, draft, actor: actor, tenant: workflow.site_id) do
      {:ok, %{saved_at: saved.updated_at, problems: pinned(saved.draft_problems, document)}}
    else
      {:error, error} -> {:error, MishkaGervaz.Errors.format_flash_message(error, Workflow)}
    end
  end

  @doc """
  The draft a graph stands for: what `save/2` writes. Groups in the graph's order, steps in their
  groups' order, pipes in the edges' order, and in its `metadata` `"placed" => true` and the
  edges' ids (`"pipe_ids"`), so the next load keeps the groups where they are and every pipe its id.
  """
  @spec to_draft(map()) :: map()
  def to_draft(document) do
    kept = get_in(plain(document.meta), ["draft"]) || %{}

    metadata =
      Map.merge(kept["metadata"] || %{}, %{
        "placed" => true,
        "pipe_ids" => Enum.map(document.edges, &field(&1, :id))
      })

    groups = Enum.map(document.containers, &group/1)

    {triggers, nodes} = Enum.split_with(document.nodes, &TriggerPart.trigger?(plain(&1)))

    steps =
      for container <- document.containers,
          node <- Enum.filter(nodes, &(field(&1, :container) == field(container, :id))),
          do: step(node)

    kept
    |> Map.merge(%{
      "trigger" => trigger(triggers, kept),
      "limits" => limits(triggers, kept),
      "groups" => groups,
      "steps" => steps,
      "pipes" => Enum.map(document.edges, &pipe/1),
      "metadata" => metadata
    })
  end

  # The workflow's own run limit is set where its trigger is (`TriggerPart`), and always rides in
  # the saved draft, empty included, so `:save_draft` keeps it on the workflow; the rest of its
  # limits ride in the graph's meta.
  defp limits([node | _rest], kept),
    do: Map.put(kept["limits"] || %{}, "max_run_seconds", TriggerPart.run_limit(plain(node)))

  defp limits([], kept), do: kept["limits"] || %{}

  defp trigger([node | _rest], _kept), do: TriggerPart.of_node(plain(node))
  defp trigger([], kept), do: TriggerPart.of_draft(kept)

  defp group(container) do
    data = stored(field(container, :data))

    %{
      "key" => field(container, :id),
      "name" => field(container, :label),
      "mode" => data["mode"] || "in_order",
      "x" => field(container, :x),
      "y" => field(container, :y),
      "note" => field(container, :note),
      "parent" => field(container, :parent),
      "place" => data["place"],
      "rules" => data["rules"] || %{}
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp step(node) do
    data = stored(field(node, :data))

    %{
      "id" => field(node, :id),
      "type" => field(node, :type),
      "name" => field(node, :label),
      "group" => field(node, :container),
      "settings" => data["settings"] || %{},
      "timeout_seconds" => data["timeout_seconds"],
      "retry" => data["retry"] || %{},
      "note" => data["note"]
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp pipe(edge) do
    data = stored(field(edge, :data))

    %{
      "from" => field(edge, :from),
      "to" => field(edge, :to),
      "on" => field(edge, :on),
      "label" => data["name"],
      "tone" => edge |> field(:tone) |> to_string(),
      "max_visits" => field(edge, :max_visits),
      "at_cap" => data["at_cap"],
      "condition" => data["condition"]
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  @impl true
  def problems(document, ctx) do
    draft = to_draft(document)

    found =
      draft
      |> DraftChange.problems()
      |> pinned(document)

    found ++ MishkaAutomation.Builder.Publishing.findings(draft, ctx)
  end

  defp pinned(problems, document) do
    names = Map.new(document.containers, &{field(&1, :id), field(&1, :label)})
    steps = Map.new(document.nodes, &{field(&1, :id), field(&1, :label)})

    pipes =
      document.edges
      |> Enum.map(&field(&1, :id))
      |> Enum.with_index(1)
      |> Map.new(fn {id, n} -> {n, id} end)

    Enum.map(problems, fn problem ->
      problem = stringified(problem)

      %{message: problem["message"], level: :error}
      |> pin(problem, %{names: names, steps: steps, pipes: pipes})
    end)
  end

  defp pin(found, %{"step" => step} = problem, %{steps: steps}) when is_binary(step) do
    found
    |> Map.put(:node, step)
    |> named(problem, Map.get(steps, step) || step)
  end

  defp pin(found, %{"pipe" => _n, "group" => group}, _at) when is_binary(group),
    do: Map.put(found, :container, group)

  defp pin(found, %{"pipe" => n}, %{pipes: pipes}) when is_map_key(pipes, n),
    do: Map.put(found, :edge, pipes[n])

  defp pin(found, %{"group" => group}, %{names: names}) when is_binary(group) do
    name = Map.get(names, group, group)

    found
    |> Map.put(:container, group)
    |> Map.put(:message, gettext("%{group}: %{message}", group: name, message: found.message))
  end

  defp pin(found, _problem, _at), do: found

  defp named(found, %{"field" => field}, name) when field not in ~w(steps groups pipes),
    do:
      Map.put(found, :message, gettext("%{step}: %{message}", step: name, message: found.message))

  defp named(found, _problem, _name), do: found

  @impl true
  def check(op, document, _ctx), do: rule(op, document)

  defp rule(%{kind: :rename, id: id, label: label}, document) do
    name = String.trim(label || "")

    cond do
      name == "" -> {:error, gettext("Write a name.")}
      container?(document, id) -> at_most(name, @group_name)
      true -> at_most(name, @step_name)
    end
  end

  defp rule(%{kind: kind, id: "trigger"}, _document) when kind in [:remove_node, :move_node],
    do:
      {:error,
       gettext(
         "The trigger stays at the start of the first group. Choose another way to start in the library's Triggers."
       )}

  defp rule(%{kind: kind, container: container, index: 0}, document)
       when kind in [:move_node, :add_node] do
    case Enum.find(document.nodes, &TriggerPart.trigger?(plain(&1))) do
      %{} = trigger when container == trigger.container ->
        {:error, gettext("The trigger stays first in its group. Put the step after it.")}

      _elsewhere ->
        :ok
    end
  end

  defp rule(%{kind: :remove_container, id: id}, document) do
    {triggers, steps} = Enum.split_with(document.nodes, &TriggerPart.trigger?(plain(&1)))

    case Enum.count(steps, &(field(&1, :container) == id)) do
      0 when triggers != [] and hd(triggers).container == id ->
        {:error, gettext("The group the workflow starts in stays. Its trigger is there.")}

      0 ->
        :ok

      n ->
        {:error,
         ngettext(
           "Move its step to another group first. A group with steps cannot be removed.",
           "Move its %{count} steps to another group first. A group with steps cannot be removed.",
           n
         )}
    end
  end

  defp rule(%{kind: :nest, id: id, container: parent}, document) when parent not in [nil, ""],
    do: nest_rule(id, parent, document)

  defp rule(%{kind: :add_container, item: item}, _document) do
    case item_id(item) do
      nil -> :ok
      id -> group_key(id)
    end
  end

  defp rule(%{kind: kind, item: item}, document) when kind in [:add_edge, :set_edge] do
    pipe = plain(item)

    with :ok <- ends_rule(pipe, document), do: pipe_rule(pipe)
  end

  defp rule(_op, _document), do: :ok

  # The draft's nesting rules (`MishkaAutomation.Workflow.Draft`): a group inside a group has no
  # pipes and holds no trigger, and groups sit at most `max_depth` deep.
  defp nest_rule(id, parent, document) do
    parents =
      Map.new(document.containers, &{field(&1, :id), field(&1, :parent)}) |> Map.put(id, parent)

    deepest = document.containers |> Enum.map(&depth(field(&1, :id), parents)) |> Enum.max()
    max = Defaults.get() |> then(&min(&1.groups.max_depth, &1.ceilings.max_depth))

    cond do
      Enum.any?(document.edges, &(field(&1, :from) == id or field(&1, :to) == id)) ->
        {:error,
         gettext(
           "A group with pipes stays on the canvas: a group inside a group has no pipes; its result goes back to its parent."
         )}

      Enum.any?(
        document.nodes,
        &(TriggerPart.trigger?(plain(&1)) and field(&1, :container) == id)
      ) ->
        {:error,
         gettext("The group the workflow starts in stays on the canvas. Its trigger is there.")}

      deepest > max ->
        {:error, gettext("Groups may sit at most %{max} deep.", max: max)}

      true ->
        :ok
    end
  end

  # How deep a group sits; a circle stops where it comes back (the builder refuses it).
  defp depth(id, parents), do: depth(parents[id], parents, MapSet.new([id]))

  defp depth(nil, _parents, seen), do: MapSet.size(seen)

  defp depth(id, parents, seen) do
    case MapSet.member?(seen, id) do
      true -> MapSet.size(seen)
      false -> depth(parents[id], parents, MapSet.put(seen, id))
    end
  end

  defp group_key(id) do
    case Regex.match?(@group_key, id) and String.length(id) <= 24 do
      true -> :ok
      false -> {:error, gettext("A group's key is lower case letters, digits and _.")}
    end
  end

  # A pipe joins two groups that sit on the canvas: a group inside a group has no pipes.
  defp ends_rule(pipe, document) do
    case Enum.all?([pipe["from"], pipe["to"]], &(is_nil(&1) or top_group?(document, &1))) do
      true -> :ok
      false -> {:error, ends_refusal()}
    end
  end

  defp ends_refusal,
    do:
      gettext(
        "A pipe joins two groups on the canvas. A group inside a group has no pipes; its result goes back to its parent."
      )

  defp top_group?(document, id),
    do: Enum.any?(document.containers, &(field(&1, :id) == id and is_nil(field(&1, :parent))))

  defp pipe_rule(%{"from" => same, "to" => same} = item) when is_binary(same) do
    case item["max_visits"] do
      nil -> {:error, gettext("A pipe goes to another group. For the same group, add a loop.")}
      cap -> loop_rule(cap, item)
    end
  end

  defp pipe_rule(%{"max_visits" => cap} = item) when is_integer(cap), do: loop_rule(cap, item)
  defp pipe_rule(item), do: label_rule(item)

  defp loop_rule(cap, item) do
    ceiling = Defaults.loop_ceiling()

    case cap do
      cap when cap < 1 or cap > ceiling ->
        {:error, gettext("A loop goes round from 1 to %{max} times.", max: ceiling)}

      _cap ->
        label_rule(item)
    end
  end

  defp label_rule(%{"data" => %{"name" => name}}) when is_binary(name),
    do: at_most(name, @pipe_name)

  defp label_rule(_item), do: :ok

  defp at_most(text, max) do
    case String.length(text) <= max do
      true -> :ok
      false -> {:error, gettext("At most %{max} characters.", max: max)}
    end
  end

  defp container?(document, id), do: Enum.any?(document.containers, &(field(&1, :id) == id))

  @doc """
  The pipe a line dragged on the canvas from the group `from` to the group `to` makes. Forwards it
  is a plain pipe. Back to a group the run has already passed (one `from` is reached from), it
  would be a loop, and every loop needs a cap the admin chooses, so the "Add a loop" form opens
  with the two groups filled in. A line to its own group, or to or from a group inside a group,
  is refused with the rule's sentence.
  """
  @impl true
  def new_edge(from, to, document, _ctx) do
    cond do
      from == to ->
        {:error, gettext("A pipe goes to another group. For the same group, add a loop.")}

      not (top_group?(document, from) and top_group?(document, to)) ->
        {:error, ends_refusal()}

      reaches?(document, to, from) ->
        {:window, MishkaAutomationWeb.Builder.FormWindow.AddLoop}

      true ->
        {:ok, %{"from" => from, "to" => to, "tone" => "plain"}}
    end
  end

  # Whether the pipes lead from the group `start` to the group `target`.
  defp reaches?(document, start, target) do
    document.edges
    |> Enum.group_by(&field(&1, :from), &field(&1, :to))
    |> leads_to?(start, target)
  end

  @doc """
  Whether `next` (each group's key to the keys its pipes go to) leads from the group `start` to
  the group `target`.
  """
  @spec leads_to?(%{optional(String.t()) => [String.t()]}, String.t(), String.t()) :: boolean()
  def leads_to?(next, start, target), do: reaches?(next, [start], target, %{})

  defp reaches?(_next, [], _target, _seen), do: false
  defp reaches?(_next, [target | _rest], target, _seen), do: true

  defp reaches?(next, [id | rest], target, seen) when is_map_key(seen, id),
    do: reaches?(next, rest, target, seen)

  defp reaches?(next, [id | rest], target, seen),
    do: reaches?(next, Map.get(next, id, []) ++ rest, target, Map.put(seen, id, true))

  @impl true
  def new_node(%{copy_of: from} = node, document, _ctx),
    do: node |> plain() |> Map.put("id", from) |> copy(document)

  def new_node(%{type: type} = entry, document, _ctx) do
    case StepTypes.fetch(type) do
      {:ok, _module} ->
        {:ok,
         %{
           "id" => step_id(type, document),
           "type" => type,
           "label" => entry[:label] || type,
           "line" => Library.line(%{"type" => type, "settings" => %{}}),
           "icon" => Library.icon(type),
           "tone" => Library.tone(type),
           "data" => %{"settings" => %{}, "retry" => %{}}
         }}

      :error ->
        {:error, gettext("This step type is not installed any more.")}
    end
  end

  def new_node(%{trigger: type}, document, _ctx), do: TriggerPart.set(type, document)

  def new_node(_entry, _document, _ctx), do: {:error, gettext("This is not a step.")}

  # A copy of a step (paste, duplicate): the same type and data under the next free id of its
  # own (`fetch` → `fetch_2`), named "… copy". The trigger is never copied: a workflow has one.
  defp copy(%{"type" => type} = node, document) when is_binary(type) do
    case TriggerPart.trigger?(node) do
      true ->
        {:error,
         gettext("A workflow has one trigger. Choose another way to start in the library.")}

      false ->
        taken =
          MapSet.new(document.containers ++ document.nodes ++ document.edges, &field(&1, :id))

        label = gettext("%{name} copy", name: node["label"] || node["id"])

        copied =
          node
          |> Map.take(~w(type line icon tone data))
          |> Map.merge(%{
            "id" => node["id"] |> copy_base() |> free_name(taken),
            "label" => String.slice(label, 0, @step_name)
          })

        {:ok, copied}
    end
  end

  defp copy(_node, _document), do: {:error, gettext("This is not a step.")}

  defp copy_base(id), do: String.replace(to_string(id), ~r/_\d+$/, "")

  # A step id is the type's last word, then the first free number: `http`, `http_2`. A group's
  # key or a pipe's id is taken too, since every part of the canvas has its own id.
  defp step_id(type, document) do
    base =
      type
      |> String.split(".")
      |> List.last()
      |> String.replace(~r/[^a-z0-9]+/, "_")
      |> String.trim("_")
      |> String.slice(0, 30)

    taken = MapSet.new(document.containers ++ document.nodes ++ document.edges, &field(&1, :id))
    free_name(base, taken)
  end

  @impl true
  defdelegate code(document, ctx), to: MishkaAutomationWeb.Builder.Code

  @impl true
  defdelegate from_code(text, document, ctx), to: MishkaAutomationWeb.Builder.Code

  @impl true
  defdelegate part_code(target, document, ctx), to: MishkaAutomationWeb.Builder.Code

  @impl true
  defdelegate from_part_code(target, text, document, ctx), to: MishkaAutomationWeb.Builder.Code

  @impl true
  defdelegate snapshot(ref, ctx), to: MishkaAutomationWeb.Builder.Snapshot

  @impl true
  defdelegate publish(document, params, ctx), to: MishkaAutomation.Builder.Publishing

  @impl true
  defdelegate preview(phase, params, document, ctx), to: MishkaAutomationWeb.Builder.Preview

  @impl true
  defdelegate topics(ctx), to: MishkaAutomationWeb.Builder.Live

  @impl true
  defdelegate overlay(message, overlay, ctx), to: MishkaAutomationWeb.Builder.Live

  @doc """
  A step put on a pipe A→B, from the library or out of a group, becomes its own group between
  the two: the pipe goes into the new group and keeps its id, its condition and its words, and a
  plain pipe goes on from the new group to B. The new group sits halfway between A and B and is
  named after the step. A loop's pipe is refused: a step for a loop goes into one of the loop's
  groups. A trigger tile is refused: the workflow has one trigger, in its first group.
  """
  @impl true
  def splice(entry_or_node, edge, document, ctx) do
    edge = plain(edge)

    cond do
      is_integer(edge["max_visits"]) or to_string(edge["tone"]) == "loop" ->
        {:error, gettext("Put the step in a group of the loop instead.")}

      match?(%{trigger: _}, entry_or_node) or entry_or_node == TriggerPart.id() ->
        {:error,
         gettext("The trigger stays at the start of the first group. Choose a step to put here.")}

      true ->
        spliced(entry_or_node, edge, document, ctx)
    end
  end

  defp spliced(entry_or_node, edge, document, ctx) do
    with {:ok, step_ops, step} <- splice_step(entry_or_node, document, ctx) do
      key = splice_key(step, document)
      {x, y} = between(document, edge["from"], edge["to"])

      group = %{
        "kind" => "add_container",
        "item" => %{
          "id" => key,
          "label" => String.slice(step["label"] || key, 0, @group_name),
          "badge" => mode_label("in_order"),
          "x" => x,
          "y" => y,
          "data" => %{"mode" => "in_order", "rules" => %{}}
        }
      }

      ops =
        [group | Enum.map(step_ops, &Map.put(&1, "container", key))] ++
          [
            %{"kind" => "set_edge", "id" => edge["id"], "item" => %{"to" => key}},
            %{
              "kind" => "add_edge",
              "item" => %{"from" => key, "to" => edge["to"], "tone" => "plain"}
            }
          ]

      {:ops, ops, gettext(~s(Put "%{step}" on the pipe), step: step["label"] || key)}
    end
  end

  defp splice_step(id, document, _ctx) when is_binary(id) do
    case Enum.find(document.nodes, &(field(&1, :id) == id)) do
      nil ->
        {:error, gettext("That is no longer on the canvas.")}

      node ->
        {:ok, [%{"kind" => "move_node", "id" => id}],
         %{"id" => id, "label" => field(node, :label)}}
    end
  end

  # The builder hands the node a library entry already made (`new_node/3`'s answer); a palette
  # entry itself is made here.
  defp splice_step(%{"id" => id, "type" => type} = node, _document, _ctx)
       when is_binary(id) and is_binary(type),
       do: {:ok, [%{"kind" => "add_node", "item" => node}], node}

  defp splice_step(entry, document, ctx) do
    with {:ok, node} <- new_node(entry, document, ctx) do
      {:ok, [%{"kind" => "add_node", "item" => node}], node}
    end
  end

  # A new group's key is its step's id with `_group`, or the first free one after it.
  defp splice_key(step, document) do
    taken = MapSet.new(document.containers ++ document.nodes ++ document.edges, &field(&1, :id))

    step["id"]
    |> to_string()
    |> String.slice(0, 16)
    |> Kernel.<>("_group")
    |> free_name(MapSet.put(taken, step["id"]))
  end

  # The nearest free place to halfway between the pipe's two groups: the new group touches no
  # other (`MishkaCmsBuilder.Graph.Layout.land/3` with the workflow kind's layout options).
  defp between(document, from, to) do
    places = Map.new(document.containers, &{field(&1, :id), {field(&1, :x), field(&1, :y)}})
    {ax, ay} = Map.get(places, from, {0, 0})
    {bx, by} = Map.get(places, to, {ax + 660, ay})
    halfway = Layout.clamp(div(ax + bx, 2), div(ay + by, 2))

    case Graph.builder(document) do
      {:ok, graph} ->
        options =
          MishkaAutomationWeb.Builder.WorkflowKind |> Scene.options() |> Keyword.put(:at, halfway)

        Layout.land(graph, %{}, options)

      {:error, _unreadable} ->
        halfway
    end
  end

  defp item_id(item) do
    case plain(item) do
      %{"id" => id} when is_binary(id) and id != "" -> id
      _none -> nil
    end
  end

  defp field(%{} = item, key), do: Map.get(item, key) || Map.get(item, Atom.to_string(key))

  defp list(map, key) do
    case Map.get(map, key) || Map.get(map, String.to_existing_atom(key)) do
      list when is_list(list) -> list
      _none -> []
    end
  end

  defp text(map, key), do: stringified(map)[key]

  # An item's data as the draft keeps it: text keys all the way down. The graph keeps what an op
  # put there with the keys it came with, and an op's value may carry atom keys (a header named
  # `accept` once `:accept` exists), which the step type's check would refuse.
  defp stored(data), do: data |> plain() |> Shapes.to_data()

  defp plain(nil), do: %{}
  defp plain(%_{} = struct), do: struct |> Map.from_struct() |> stringified()
  defp plain(map) when is_map(map), do: stringified(map)

  defp stringified(map) when is_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), value} end)
end
