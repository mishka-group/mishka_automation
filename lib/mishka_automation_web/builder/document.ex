# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Document do
  @moduledoc """
  The workflow builder's document (`MishkaCmsCore.Builder.Kind.Document`): how the builder reads,
  checks and writes one workflow's draft (`MishkaAutomation.Workflow.Draft`).

  The draft's stamp is `{draft_revision, {memory_mark, run_limit_mark}}`: the workflow's
  `draft_revision` and the marks of the memory limits (`limits.memory`) and of the run limit
  (`limits.max_run_seconds`) the session's document holds. `load/1` answers it as
  `stamp`, `save/2` writes from the one in `ctx.stamp` and answers the next. A session holding an
  older draft than the record's is refused with "Someone saved a newer draft; reload to see it.",
  and its edits stay unsaved in the builder. "How it runs" writes the memory limits without moving
  the revision (#163); the mark tells the save what the session left them as
  (`MishkaAutomation.Resources.Changes.SaveDraft`): untouched, the workflow keeps the ones it
  holds; changed in the Code view, the person's are saved, unless the workflow's changed since the
  session read them, which is refused the same way. The run limit is the workflow's too, on its
  Settings tab and beside the trigger here: a new one saved there comes into the open session as one
  undo step (`overlay/3`), and a save writes it only when the session changed it. How the workflow runs
  (`run_mode`) and its level are never in the document, which outlives a page: the Audit reads them
  from the workflow, and the Level chip shows the live one (`MishkaAutomationWeb.Builder.Live.level/1`). A restore moves the stamp, and so do
  new people who answer its cards on the Settings tab, which the open session takes with it; a rename, a level change or a publish leaves
  it, so none of them makes a save stale, and a save writes the workflow's own `meta` (its name
  and what it does), so it never puts back the name a rename replaced.

  The builder edits a `MishkaCmsBuilder.Graph`; a workflow draft is groups, steps and pipes. Each
  maps to one part of the graph and back, ids kept, so a step's `steps.<id>.output` paths stay true:

  | Draft | Graph | Kept in `data` |
  |---|---|---|
  | a group (`key`, `name`, `mode`, `x`, `y`, `note`, `parent`, `place`) | a container (`id`, `label`, `badge`, `x`, `y`, `parent`, `place`) | `mode`, `rules`, `note` (the canvas draws it, `MishkaAutomationWeb.Builder.Nodes.group/1`) |
  | a step (`id`, `type`, `name`, `group`) | a node (`id`, `type`, `label`, `container`) | `settings`, `timeout_seconds`, `retry`, `note`, `sandbox`, `fallback`, `review`, `ends_on` |
  | a pipe (`from`, `to`, `on`, `label`, `kind`, `tone`, `max_visits`, `route`) | an edge (its kept `id`, `from`, `to`, `on`, `tone`, `max_visits`; `label` the words on its badge) | `kind`, `name`, `condition`, `at_cap`, `route` |

  A pipe's kind (`MishkaAutomation.PipeKind`) decides its tone and, when it has no name, the
  words on its badge ("If approved"; an approval's failure path "If rejected or expired", since a
  card nobody answers in time ends as rejected); a stored pipe that names no kind is read from what it holds
  (`MishkaAutomation.PipeKind.read_kind/2`). `convert/5` makes a pipe another kind as one undo
  step, from the Pipe tab (`MishkaAutomation.Builder.PipeSetup`), its "When" line
  (`MishkaAutomation.Builder.PipeRule`) and the right-press menu
  (`MishkaAutomation.Hooks.PipeMenu`).

  A pipe keeps its edge's id for the whole session and across a save: the draft's `metadata` holds
  the ids in the pipes' order (`"pipe_ids"`), and a pipe without one is `p<n>` by its place. A
  problem the draft names by a pipe's place is pinned on the edge at that place.

  Each of the draft's `triggers` is its own part on the canvas
  (`MishkaAutomationWeb.Builder.TriggerPart`): a node of the type `"trigger"` whose id is its
  start's key (`"trigger"` for the main one, the first), first in its start group, never a step.
  The nodes go back as the draft's `triggers`, the main one first, each other one with its `key`
  and the `group` it starts in; the main one keeps the workflow's own run limit. A trigger whose
  group is not among the draft's opens in a group of its own. Its `meta`, `inputs`, `knowledge`,
  `limits` and `metadata` ride in the graph's `meta` under `"draft"`, untouched, and go back as they came, but
  for one mark: a draft the builder saved says `"placed" => true` in its `metadata`. A draft without that mark whose groups
  all sit at the stage's corner (made in code, never placed) is laid out in columns on load
  (`MishkaCmsBuilder.Graph.Layout.tidy/2`); a draft the builder saved keeps its places, even one
  group or groups stacked at the corner by hand. No group is ever placed past the stage's edge,
  and a step that sits in no group goes into a group "Start".

  Every part of the canvas has its own id, but a draft may give a group the key of one of its
  steps (one group per step, `a` holding step `a`, as drafts written in code often do). Such a
  group opens under a free key (`<key>_group`), its steps and pipes with it, and the next save
  writes that key; the builder says so in a toast when the page opens and after the Code view's
  Apply (`renamed_groups/1`, `renamed_words/1`). A draft whose ids clash another way (a step
  called `trigger`, or named as another start's key) opens nothing and says so in a sentence.

  `load/1` opens the editor for whoever may change the draft. A refusal is `{sentence, back}`, the
  page the builder sends the person to with the sentence: a project's viewer or runner is told
  they can see the workflow but not change it, and goes to its own page; a workflow the actor may
  not read, of another site or of no project of theirs, and one that is not there, are refused
  with the same sentence and the workflows list, so the answer does not tell which ids exist.
  Its `meta` says whether the person may save the workflow as a template
  (`may_save_template?`, `MishkaAutomation.Hooks.SaveTemplate.editor?/1`), read in the same query,
  so the top bar's "Save as a template" asks nothing of the database when it is drawn, and
  whether they may lower its level (`may_lower?`, a publisher of its project,
  `MishkaAutomation.Hooks.WorkflowPage.publisher?/1`), for the Level drawer.

  `save/2` writes the draft through the workflow's `:save_draft` as the actor, so every policy and
  every rule stays the workflow's, and hands back what `MishkaAutomation.Workflow.Draft.definition/1`
  found, each problem on its step or pipe. `check/3` holds #33's rules on a change before it is
  made, and refuses a change that adds a Lua script or changes one (a Run a Lua script step's
  code, a group's Lua expression) for a person without the script permission, in the sentence the
  save would refuse it with (`MishkaAutomation.Resources.Validations.ScriptWriter`); `problems/2` is what the draft as it stands would not publish with. A line drawn from one
  trigger's line into another's is a pipe that joins another line (`MishkaAutomation.PipeKind.Meet`),
  and a line leaves to another line once. A trigger is never moved by hand; the main start is
  never removed, and another start only from its Step tab (`TriggerPart.remove_start/2`, whose
  ops carry `params: %{"remove_start" => id}`).

  The Code view and the code drawer are the draft as JSON, read back through the draft's guarded
  shape (`MishkaAutomationWeb.Builder.Code`). A step put on a pipe becomes its own group between
  the pipe's two groups (`splice/4`), keyed by the step's id with `_group` (or the first free key
  after it) and placed at the free place nearest halfway between them, touching no other group
  (`MishkaCmsBuilder.Graph.Layout.land/3` with the workflow kind's layout options). A copied step
  (paste, duplicate) gets the same type and data under the next free id of its own (`fetch` →
  `fetch_2`) and "copy" in its name (`new_node/3` handed the node with the `copy_of` id it was
  copied from); a trigger is never copied: "Add another start" adds one. A library entry the
  builder already made comes to `new_node/3` as it is; a palette entry is made there.

  An item's data is written to the draft with text keys all the way down: an op's value may carry
  atom keys (a header named `accept` once `:accept` exists), which the step type's check would
  refuse.

  Each problem of `problems/2` is pinned where it is, so the builder marks the part and a press in
  Checks chooses it: a step's on its node; a pipe's, named by its place, on the edge at that
  place, but for a pipe that joins a group with no steps yet, which is the group's; a group's on
  its container; a trigger's, named by its place in `triggers`, on its node. The Audit's row
  names the part, so its sentence does not ("URL is required."); `save/2`'s problems, read away from the canvas, lead with the step's or group's name ("Call it:
  URL is required.", `MishkaAutomationWeb.Builder.Audit.pinned/2`).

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
    * `[:mishka_cms, :automation_builder, :pipe_kind, :changed]`, `%{count: 1}`, once the Pipe
      tab or its "When" line made a pipe another kind and the session stored it
      (`kind_changed/4`), with `:from`, `:to` and `:workflow_id`.
  """

  @behaviour MishkaCmsCore.Builder.Kind.Document

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3, unmark: 1]

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Coding.Machines.Named
  alias MishkaAutomation.Connection
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Hooks.SaveTemplate
  alias MishkaAutomation.{PipeColour, PipeKind, Plugins, Shapes, StepType, Topics, Workflow}
  alias MishkaAutomation.Resources.Changes.SaveDraft
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Workflow.{Answerers, Draft, OwnWords, Readable, RunsOn, TypedKeys}
  alias MishkaAutomationWeb.Builder.Helpers

  alias MishkaAutomationWeb.Builder.Audit
  alias MishkaAutomationWeb.Builder.{Library, Live, StepRail, TriggerPart}
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilder.EditorSession.Keeper
  alias MishkaCmsBuilder.Graph.Layout
  alias MishkaCmsBuilder.Graph.Scene
  alias MishkaCmsBuilderWeb.Live.KindHost

  @group_key ~r/^[a-z][a-z0-9_]*$/
  @step_name 40
  @group_name 24
  @pipe_name 28
  @base "/admin/dashboard/automation"

  @impl true
  def load(%{id: id, actor: actor} = ctx) when is_binary(id) do
    case Ash.get(Workflow, id,
           action: :read_any,
           actor: actor,
           load: [:live_version, :project, :site, :actor_role]
         ) do
      {:ok, workflow} ->
        with {:ok, opened} <- editable(workflow, actor) do
          may_save_template? = SaveTemplate.editor?(%{record: workflow, actor: actor})

          new_opened =
            opened
            |> Map.put(:chips, Live.chips(workflow, actor))
            |> Map.put(:zone, RunList.zone(workflow.site_id))
            |> put_in([:meta, :may_save_template?], may_save_template?)
            |> put_in(
              [:meta, :may_lower?],
              MishkaAutomation.Hooks.WorkflowPage.publisher?(%{record: workflow, actor: actor})
            )

          open_chip(ctx[:params])
          {:ok, new_opened}
        end

      {:error, _refused_or_gone} ->
        {:error, closed()}
    end
  end

  def load(_ctx), do: {:error, closed()}

  # The chip of the step's tab the address names (`MishkaAutomationWeb.Routes.builder_path/2`), opened
  # by the page once it has drawn the tab. A session outlives its page, so it does not hold this.
  defp open_chip(%{"step" => _chosen, "chip" => chip}) when is_binary(chip),
    do: StepRail.open_chip(chip)

  defp open_chip(_no_chip), do: :ok

  defp closed,
    do: {gettext("This workflow is not one you may open here."), @base <> "/workflows"}

  # AN ARCHIVED WORKFLOW HAS NO DRAFT TO EDIT (`:save_draft` and `:go_live` refuse it): its own
  # page shows it read-only, with Restore as the one way back.
  defp editable(%{state: :archived} = workflow, _actor) do
    {:error,
     {gettext("\"{$name}\" is archived, so it can't be changed. Restore it to edit it again.",
        name: workflow.name
      ), MishkaAutomationWeb.Routes.workflow_path(workflow.id)}}
  end

  defp editable(workflow, actor) do
    case Ash.can?({workflow, :save_draft, %{draft: workflow.draft}}, actor,
           tenant: workflow.site_id
         ) do
      true ->
        loaded(workflow)

      false ->
        {:error,
         {gettext("You can see this workflow but not change it."),
          MishkaAutomationWeb.Routes.workflow_path(workflow.id)}}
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
    read = Readable.of(workflow)

    %{
      document: placed(graph, read),
      title: workflow.name,
      crumbs: [{gettext("Workflows"), @base <> "/workflows"}],
      back: @base <> "/workflows",
      saved_at: workflow.updated_at,
      stamp: stamp(workflow.draft_revision, workflow.draft, workflow.max_run_seconds),
      meta: %{
        workflow_id: workflow.id,
        site_id: workflow.site_id,
        level: workflow.level,
        template_key: workflow.template_key,
        state: workflow.state,
        live_number: workflow.live_version && workflow.live_version.number,
        renamed_groups: renamed_groups(read)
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
  a group that is not there, goes into a group "Start"; an end of a pipe that is no group there
  opens as an empty group of that name, so the pipe can be mended on the canvas.
  """
  @spec to_graph(map()) :: map()
  def to_graph(draft) when is_map(draft) do
    {read, unread} = Readable.split(draft)
    draft = read |> Readable.mark(unread) |> id_given("groups", "key") |> id_given("steps", "id")
    stored_steps = Enum.map(list(draft, "steps"), &Value.string_keys/1)
    trigger_keys = for start <- Draft.starts(Value.string_keys(draft)), start.key, do: start.key
    rekeyed = rekeyed(list(draft, "groups"), stored_steps, trigger_keys)
    pipes = Enum.map(list(draft, "pipes"), &rekey(&1, rekeyed, ["from", "to"]))

    groups =
      draft
      |> list("groups")
      |> Enum.map(&rekey(&1, rekeyed, ["key", "parent"]))
      |> ends_given(pipes)

    keys = MapSet.new(groups, &text(&1, "key"))
    steps = Enum.map(stored_steps, &(&1 |> rekey(rekeyed, ["group"]) |> homed(keys)))

    groups =
      case (groups == [] or Enum.any?(steps, &(&1["group"] == start_key()))) and
             not MapSet.member?(keys, start_key()) do
        true -> groups ++ [%{"key" => start_key(), "name" => gettext("Start")}]
        false -> groups
      end

    plain_draft = draft |> Value.string_keys() |> rekey_triggers(rekeyed)
    {triggers, groups} = trigger_nodes(plain_draft, groups)

    taken =
      MapSet.new(
        Enum.map(triggers, & &1.id) ++ Enum.map(groups ++ steps, &(&1["key"] || &1["id"]))
      )

    places =
      Map.new(groups, fn group ->
        key = text(group, "key")

        {key, group |> group_place(steps) |> Map.put(:name, group["name"] || key)}
      end)

    %{
      containers: Enum.map(groups, &container(&1, keys, leads(triggers))),
      nodes: triggers ++ Enum.map(steps, &step_node(&1, Answerers.of(plain_draft))),
      edges: edges(pipes, get_in(plain_draft, ["metadata", "pipe_ids"]), taken, places),
      meta: %{
        "draft" =>
          plain_draft
          |> Map.take(~w(meta inputs knowledge limits metadata unread))
          |> without_own()
      }
    }
  end

  # A pipe that joins no group would keep the whole draft from opening too.
  defp ends_given(groups, pipes) do
    there = Enum.map(groups, &text(&1, "key"))
    ends = pipes |> Enum.flat_map(&[text(&1, "from"), text(&1, "to")]) |> Enum.uniq()

    groups ++ for key <- ends -- there, is_binary(key), do: %{"key" => key, "name" => key}
  end

  # A part with no name of its own would keep the whole draft from opening: it gets a free one.
  defp id_given(draft, list, key) do
    items = list(draft, list)
    base = String.trim_trailing(list, "s")

    {items, _taken} =
      Enum.map_reduce(items, MapSet.new(items, & &1[key]), fn item, taken ->
        case item[key] do
          empty when empty in [nil, ""] ->
            free = free_name(base <> "_1", taken)
            {Map.put(item, key, free), MapSet.put(taken, free)}

          _named ->
            {item, taken}
        end
      end)

    Map.put(draft, list, items)
  end

  # How it runs and its level are the workflow's own, never its draft's: a version's definition
  # carries them, and so may a draft written by hand or by an agent.
  defp without_own(%{"limits" => %{} = limits} = draft),
    do: Map.put(draft, "limits", Map.drop(limits, ["run_mode", "level"]))

  defp without_own(draft), do: draft

  # One node per start (`MishkaAutomation.Workflow.Draft.starts/1`), in its start group, the main
  # one with the workflow's run limit. A start whose group is not among `groups` gets one.
  defp trigger_nodes(draft, groups) do
    run_limit = get_in(draft, ["limits", "max_run_seconds"])
    starts = Draft.starts(%{"triggers" => draft["triggers"], "groups" => groups})

    Enum.map_reduce(starts, groups, fn start, groups ->
      key = start.key || "trigger_#{start.place}"
      limit = if start.place == 1, do: run_limit
      trigger = TriggerPart.of_draft(%{"triggers" => [start.trigger]})

      case Enum.any?(groups, &(text(&1, "key") == start.group)) do
        true ->
          {TriggerPart.node(key, trigger, start.group, limit), groups}

        false ->
          group = start.group || key <> "_start"

          {TriggerPart.node(key, trigger, group, limit),
           groups ++ [%{"key" => group, "name" => gettext("Start")}]}
      end
    end)
  end

  # The group each trigger starts in follows its group's key on the canvas.
  defp rekey_triggers(%{"triggers" => [_ | _] = triggers} = draft, rekeyed),
    do: Map.put(draft, "triggers", Enum.map(triggers, &rekey(&1, rekeyed, ["group"])))

  defp rekey_triggers(draft, _rekeyed), do: draft

  # A pipe keeps the id it had on the canvas: a save writes the ids, in the pipes' order, into the
  # draft's `metadata` (`"pipe_ids"`). A pipe with no kept id, or one already taken, is `p<n>` by
  # its place.
  defp edges(pipes, kept, taken, places) do
    kept = if is_list(kept), do: kept, else: []

    {edges, _taken} =
      pipes
      |> Enum.with_index(1)
      |> Enum.map_reduce(taken, fn {pipe, n}, taken ->
        id = pipe_id(Enum.at(kept, n - 1), n, taken)
        {edge(pipe, id, places), MapSet.put(taken, id)}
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

  @doc """
  The groups of a stored draft that open on the canvas under another key, each `{key, new_key}`
  in the draft's group order: a group whose key is also a step's id (or a start's key) opens as
  `<key>_group` (`to_graph/1`), and the next save writes that key.
  """
  @spec renamed_groups(map()) :: [{String.t(), String.t()}]
  def renamed_groups(draft) when is_map(draft) do
    steps = Enum.map(list(draft, "steps"), &Value.string_keys/1)
    trigger_keys = for start <- Draft.starts(Value.string_keys(draft)), start.key, do: start.key
    renamed = rekeyed(list(draft, "groups"), steps, trigger_keys)

    for group <- list(draft, "groups"),
        key = text(group, "key"),
        Map.has_key?(renamed, key),
        do: {key, renamed[key]}
  end

  def renamed_groups(_draft), do: []

  @doc """
  The sentence that tells a person which groups opened under another key and why
  (`renamed_groups/1`), or `nil` when none did.
  """
  @spec renamed_words([{String.t(), String.t()}]) :: String.t() | nil
  def renamed_words([]), do: nil

  def renamed_words(renamed) do
    Enum.map_join(renamed, " ", fn {key, new_key} ->
      gettext(
        ~s(The group "{$key}" is now "{$new_key}": a step or a start already has the id "{$key}", and every part of the canvas needs its own.),
        key: key,
        new_key: new_key
      )
    end)
  end

  # On the canvas a group, a step and a trigger each need their own id. A group whose key is
  # also a step's id opens under a free key, `<key>_group`, and its steps and pipes follow it.
  defp rekeyed(groups, steps, trigger_keys) do
    step_ids = MapSet.new(trigger_keys ++ Enum.map(steps, & &1["id"]))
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

  @doc """
  `base`, or the first of `base_2`, `base_3`, ... that no part of `document` holds as its id: the
  id of a part an agent adds (`MishkaAutomation.Builder.AgentOp`).
  """
  @spec free_id(String.t(), map()) :: String.t()
  def free_id(base, document), do: free_name(base, taken_ids(document))

  defp taken_ids(document),
    do:
      MapSet.new(document.containers ++ document.nodes ++ document.edges, &Helpers.field(&1, :id))

  # `base`, then `base_2`, `base_3`, ...: the first that is not taken.
  defp free_name(base, taken),
    do: base |> numbered() |> Enum.find(&(not MapSet.member?(taken, &1)))

  # Two steps of one name can't be told apart in the list of a run's steps.
  defp free_label(label, document) do
    taken = MapSet.new(document.nodes, &Helpers.field(&1, :label))

    case MapSet.member?(taken, label) do
      true ->
        2
        |> Stream.iterate(&(&1 + 1))
        |> Stream.map(&"#{label} #{&1}")
        |> Enum.find(&(not MapSet.member?(taken, &1)))

      false ->
        label
    end
  end

  defp numbered(base) do
    Stream.iterate(1, &(&1 + 1))
    |> Stream.map(fn
      1 -> base
      n -> "#{base}_#{n}"
    end)
  end

  defp rekey(item, renamed, fields) do
    Enum.reduce(fields, Value.string_keys(item), fn field, item ->
      case Map.fetch(renamed, item[field]) do
        {:ok, key} -> Map.put(item, field, key)
        :error -> item
      end
    end)
  end

  defp start_key, do: "start"

  @doc """
  The draft of `workflow` with its own run limit in `limits.max_run_seconds`, where the trigger's
  part reads it: it is kept on the workflow (`MishkaAutomation.Workflow`'s `max_run_seconds`), and
  the draft the builder saves carries it back.
  """
  @spec with_run_limit(map()) :: map()
  def with_run_limit(%{draft: draft, max_run_seconds: seconds}) do
    draft = Value.string_keys(draft)

    case draft["limits"] || %{} do
      %{} = limits ->
        limits = limits |> Value.string_keys() |> Map.put("max_run_seconds", seconds)
        Map.put(draft, "limits", limits)

      _wrong_kind ->
        draft
    end
  end

  defp homed(step, keys) do
    step = Value.string_keys(step)

    case MapSet.member?(keys, step["group"]) do
      true -> step
      false -> Map.put(step, "group", start_key())
    end
  end

  # A parent that is not a group of the draft is left out; the draft's problems name it. A group's
  # place counts its parent's steps, a container's its parent's nodes, a trigger first among them.
  defp container(group, keys, leads) do
    group = Value.string_keys(group)
    mode = group["mode"] || "in_order"
    parent = if MapSet.member?(keys, group["parent"]), do: group["parent"]
    {x, y} = Layout.clamp(round(group["x"] || 0), round(group["y"] || 0))

    %{
      id: group["key"],
      parent: parent,
      place: parent && shifted(group["place"], leads[parent] || 0),
      label: group["name"] || group["key"],
      badge: mode_label(mode),
      x: x,
      y: y,
      data:
        Map.reject(
          %{
            "mode" => mode,
            "rules" => group["rules"] || %{},
            "note" => group["note"],
            "level" => group["level"],
            "budget" => group["budget"],
            "unread" => group["unread"],
            "runs_on" => group["runs_on"]
          },
          fn {_key, value} -> is_nil(value) end
        )
    }
  end

  defp step_node(step, people) do
    %{
      id: step["id"],
      container: step["group"],
      type: step["type"],
      label: step["name"] || step["id"],
      line: Library.line(step, people),
      icon: Library.icon(step["type"]),
      tone: Library.tone(step["type"]),
      data:
        unread(
          step,
          Map.merge(OwnWords.take(step), %{
            "settings" => step["settings"] || %{},
            "timeout_seconds" => step["timeout_seconds"],
            "retry" => step["retry"] || %{},
            "note" => step["note"],
            "sandbox" => step["sandbox"],
            "fallback" => step["fallback"],
            "review" => step["review"],
            "ends_on" => step["ends_on"],
            "checks" => step["checks"]
          })
        )
    }
  end

  # The values of the wrong kind a stored part held (`MishkaAutomation.Workflow.Readable`) go with
  # it on the canvas, apart from its data, until `saved_draft/1` puts them back.
  defp unread(%{"unread" => kept}, data), do: Map.put(data, "unread", kept)
  defp unread(_part, data), do: data

  # A pipe opens with its kind (read from what it holds when it names none), drawn in the colour a
  # person picked for it or else its kind's tone, its words its name or else its kind's badge.
  defp edge(pipe, id, places) do
    pipe = Value.string_keys(pipe)
    place = Map.get(places, pipe["from"], place(nil, nil, nil))
    kind = PipeKind.read_kind(pipe, place.failures)
    pipe = Map.put(pipe, "kind", kind)
    target = get_in(places, [pipe["to"], :name])

    %{
      id: id,
      from: pipe["from"],
      to: pipe["to"],
      on: pipe["on"],
      label: pipe_words(pipe, place |> labelled() |> Map.put(:target, target)),
      tone: drawn_tone(kind, pipe["tone"]),
      max_visits: pipe["max_visits"],
      data:
        unread(pipe, %{
          "kind" => kind,
          "target" => entered(kind, target),
          "name" => pipe["label"],
          "condition" => pipe["condition"],
          "script" => pipe["script"],
          "language" => pipe["language"],
          "at_cap" => pipe["at_cap"],
          "keep_rounds" => pipe["keep_rounds"],
          "route" => pipe["route"]
        })
    }
  end

  # The place of `group`: what its last stored step in `steps` ends with.
  defp group_place(group, steps) do
    key = text(group, "key")

    case steps |> Enum.filter(&(&1["group"] == key)) |> List.last() do
      nil -> place(text(group, "mode"), nil, nil)
      last -> place(text(group, "mode"), last["type"], last["settings"])
    end
  end

  # What a pipe leaving a group can follow: the outcomes of the group's last step (with `error`)
  # in order (a classify step's from its labels, `StepType.outcomes/2`); a together or
  # for-each group ends on its join, whose outcome is `ok`; a group with no step yet has none.
  defp place(_mode, nil, _settings), do: %{outcomes: [], failures: ["error"]}

  defp place(mode, type, settings) when mode in [nil, "in_order"] do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        info = module.info()

        %{
          outcomes: StepType.outcomes(module, settings) ++ ["error"],
          own: StepType.own_outcomes(module, settings),
          failures: StepType.failures(info),
          expires?:
            info.waits and "rejected" in info.outcomes and "timed_out" not in info.outcomes
        }

      :error ->
        %{outcomes: ["error"], failures: ["error"]}
    end
  end

  defp place(_mode, _type, _settings), do: %{outcomes: ["ok", "error"], failures: ["error"]}

  # A step that waits on a card with no outcome of its own for an expiry (an approval) ends an
  # expired card as `rejected`, so its failure path reads "If rejected or expired".
  defp labelled(place),
    do: Map.put(place, :labels, Map.new(place.outcomes, &{&1, outcome_words(&1, place)}))

  defp outcome_words("rejected", %{expires?: true}), do: gettext("If rejected or expired")
  defp outcome_words(outcome, _place), do: PipeKind.words(outcome)

  defp kind_tone(kind, stored) do
    case Plugins.fetch(:pipe_kinds, kind) do
      {:ok, module} -> module.info().tone
      :error -> stored || "plain"
    end
  end

  # The colour a pipe is drawn in: the one a person picked (`MishkaAutomation.PipeColour`), kept
  # on a pipe forwards only, else its kind's tone.
  defp drawn_tone(kind, stored) do
    case colourable?(kind) and PipeColour.pickable?(stored) do
      true -> stored
      false -> kind_tone(kind, stored)
    end
  end

  # A loop keeps its amber and a pipe that joins another line its kind's colour.
  defp colourable?(kind) do
    case Plugins.fetch(:pipe_kinds, kind) do
      {:ok, module} -> not (PipeKind.back?(module) or PipeKind.meets?(module))
      :error -> false
    end
  end

  # The tone a pipe of `kind` stores: the picked colour `tone` when it is not the kind's own, so
  # a draft keeps only what a person chose.
  defp stored_tone(kind, tone) do
    tone = tone && to_string(tone)

    case tone == kind_tone(kind, nil) do
      true -> nil
      false -> tone
    end
  end

  @doc """
  The words on a pipe's badge (`pipe` as the draft keeps it, its `kind` set): its name, a loop's
  name or "Go back" with its cap ("Redo, max 2"); a pipe with no name shows its kind's badge
  ("If approved", `status == "ok"`), or nothing for an `always` pipe.
  """
  @spec pipe_words(map(), map()) :: String.t() | nil
  def pipe_words(%{"max_visits" => cap} = pipe, _ctx) when is_integer(cap), do: pipe_label(pipe)

  def pipe_words(%{"label" => name}, _ctx) when is_binary(name) and name != "", do: name

  def pipe_words(pipe, ctx) do
    case Plugins.fetch(:pipe_kinds, pipe["kind"] || "always") do
      {:ok, module} -> module.badge(pipe, ctx)
      :error -> nil
    end
  end

  @doc """
  What the pipe kinds know about the edge `id` of `document` where it stands
  (`MishkaAutomation.PipeKind`'s ctx): whether it goes back (`back?`: to its own group, or to a
  group that leads to the one it leaves, loops left out), whether it goes from one trigger's line
  into another's (`meets?`, the lines read without it), the outcomes and failures of the last step
  of the group it leaves, their words, the document, and `extra` (`site_id`, `actor`).
  """
  @spec pipe_ctx(map(), String.t(), map()) :: map()
  def pipe_ctx(document, id, extra \\ %{}) do
    edge = Enum.find(document.edges, &(Helpers.field(&1, :id) == id)) || %{}
    from = Helpers.field(edge, :from)

    document
    |> place_of(from)
    |> labelled()
    |> Map.merge(%{
      target: group_name(document, Helpers.field(edge, :to)),
      back?: back?(document, edge),
      meets?: meets?(document, edge),
      paths: paths(document, edge),
      document: document,
      step_ids: Enum.map(document.nodes, &Helpers.field(&1, :id))
    })
    |> Map.merge(extra)
  end

  @doc """
  The paths beside the edge `edge` out of its group, on the same outcome (`MishkaAutomation.PipeKind`
  ctx `:paths`): how many condition lines come before it and after it in the draft's order, the
  order a run tries them in, and whether another of them is the group's Otherwise line (kind
  `always`). Loops and lines that join another line are no paths.
  """
  @spec paths(map(), map()) :: %{
          before: non_neg_integer(),
          after: non_neg_integer(),
          otherwise?: boolean()
        }
  def paths(_document, edge) when edge == %{}, do: %{before: 0, after: 0, otherwise?: false}

  def paths(document, edge) do
    id = Helpers.field(edge, :id)
    {from, on} = {Helpers.field(edge, :from), Helpers.field(edge, :on)}

    siblings =
      Enum.filter(document.edges, fn other ->
        Helpers.field(other, :from) == from and Helpers.field(other, :on) == on and
          not loop?(other) and not meet?(other)
      end)

    {before, rest} = Enum.split_while(siblings, &(Helpers.field(&1, :id) != id))
    later = Enum.drop(rest, 1)

    %{
      before: Enum.count(before, &condition?/1),
      after: Enum.count(later, &condition?/1),
      otherwise?: Enum.any?(before ++ later, &(path_kind(&1) == "always"))
    }
  end

  defp condition?(edge), do: path_kind(edge) == "condition"
  defp path_kind(edge), do: stored(Helpers.field(edge, :data))["kind"] || "always"

  # The name of the group a pipe that joins another line enters, kept on the edge so its badge can
  # show the whole words when it cuts them; `nil` for any other kind.
  defp entered(kind, target) do
    case Plugins.fetch(:pipe_kinds, kind) do
      {:ok, module} -> if PipeKind.meets?(module), do: target
      :error -> nil
    end
  end

  defp group_name(document, id) do
    Enum.find_value(document.containers, fn container ->
      if Helpers.field(container, :id) == id, do: Helpers.field(container, :label)
    end)
  end

  defp place_of(document, from) do
    mode =
      Enum.find_value(document.containers, fn container ->
        if Helpers.field(container, :id) == from,
          do: stored(Helpers.field(container, :data))["mode"]
      end)

    last = last_step(document, from)
    place(mode, last && Helpers.field(last, :type), last && node_settings(last))
  end

  @doc "The last step of the group `group` of `document`, whose outcomes the group's pipes follow."
  @spec last_step(map(), String.t()) :: map() | nil
  def last_step(document, group) do
    document.nodes
    |> Enum.filter(
      &(Helpers.field(&1, :container) == group and not TriggerPart.trigger?(plain(&1)))
    )
    |> List.last()
  end

  defp node_settings(node), do: stored(Helpers.field(node, :data))["settings"]

  defp back?(_document, edge) when edge == %{}, do: false

  defp back?(document, edge) do
    {from, to} = {Helpers.field(edge, :from), Helpers.field(edge, :to)}

    forward =
      Enum.reject(
        document.edges,
        &(Helpers.field(&1, :id) == Helpers.field(edge, :id) or loop?(&1))
      )

    from == to or
      forward
      |> Enum.group_by(&Helpers.field(&1, :from), &Helpers.field(&1, :to))
      |> leads_to?(to, from)
  end

  defp loop?(edge) do
    is_integer(Helpers.field(edge, :max_visits)) or
      back_kind?(stored(Helpers.field(edge, :data))["kind"])
  end

  defp back_kind?(key) when is_binary(key) do
    case Plugins.fetch(:pipe_kinds, key) do
      {:ok, kind} -> PipeKind.back?(kind)
      :error -> false
    end
  end

  defp back_kind?(_none), do: false

  defp meets?(_document, edge) when edge == %{}, do: false

  defp meets?(document, edge) do
    id = Helpers.field(edge, :id)
    without = %{document | edges: Enum.reject(document.edges, &(Helpers.field(&1, :id) == id))}
    crosses?(lines(without), Helpers.field(edge, :from), Helpers.field(edge, :to))
  end

  # Each start's line of `document` as the draft reads it (`MishkaAutomation.Workflow.Draft.lines/1`):
  # its groups along every pipe but those that join another line.
  defp lines(document), do: document |> to_draft() |> Draft.lines()

  defp line_key(lines, group),
    do: Enum.find_value(lines, fn {key, line} -> MapSet.member?(line, group) && key end)

  defp crosses?(lines, from, to) do
    case {line_key(lines, from), line_key(lines, to)} do
      {nil, _to} -> false
      {_from, nil} -> false
      {same, same} -> false
      {_from, _to} -> true
    end
  end

  @doc "Whether the edge `edge` is a pipe that joins another line (`MishkaAutomation.PipeKind.meets?/1`)."
  @spec meet?(map()) :: boolean()
  def meet?(edge) do
    case Plugins.fetch(:pipe_kinds, stored(Helpers.field(edge, :data))["kind"] || "always") do
      {:ok, kind} -> PipeKind.meets?(kind)
      :error -> false
    end
  end

  @doc """
  The pipe the edge `id` of `document` is, as the pipe kinds read it: `from`, `to`, `on`,
  `condition`, `script`, `max_visits`, `at_cap`, `keep_rounds`, its name as `label`, and its `kind`.
  """
  @spec pipe_of(map(), String.t()) :: map() | nil
  def pipe_of(document, id) do
    case Enum.find(document.edges, &(Helpers.field(&1, :id) == id)) do
      nil -> nil
      edge -> pipe_of(edge)
    end
  end

  @doc "The pipe `edge` is, as `pipe_of/2` reads it, for a caller already walking the edges."
  @spec pipe_of(map()) :: map()
  def pipe_of(edge) do
    data = stored(Helpers.field(edge, :data))

    %{
      "from" => Helpers.field(edge, :from),
      "to" => Helpers.field(edge, :to),
      "on" => Helpers.field(edge, :on),
      "max_visits" => Helpers.field(edge, :max_visits),
      "label" => data["name"],
      "condition" => data["condition"],
      "script" => data["script"],
      "language" => data["language"],
      "at_cap" => data["at_cap"],
      "keep_rounds" => data["keep_rounds"],
      "kind" => data["kind"] || "always"
    }
  end

  @doc """
  The pipe kinds the edge `id` may be made where it stands (`offered?/2` of each, the core's and
  the extensions' on `automation:pipe_kinds`), its own kind among them.
  """
  @spec pipe_kinds(map(), String.t(), map()) :: [module()]
  def pipe_kinds(document, id, extra \\ %{}) do
    pipe = pipe_of(document, id) || %{}
    ctx = pipe_ctx(document, id, extra)

    Enum.filter(
      Plugins.all(:pipe_kinds),
      &(Plugins.key(&1) == pipe["kind"] or fits?(&1, pipe, ctx))
    )
  end

  # A kind for a pipe that goes back (`PipeKind.back?/1`) is offered only for one that does, a kind
  # for a pipe that joins another line (`PipeKind.meets?/1`) only for one across lines, any other
  # only for one that goes forwards inside a line, and then as the kind's own `offered?/2` says.
  defp fits?(kind, pipe, ctx),
    do:
      PipeKind.back?(kind) == (ctx[:back?] == true) and
        PipeKind.meets?(kind) == (ctx[:meets?] == true) and kind.offered?(pipe, ctx)

  @doc """
  Makes the edge `id` of `document` a pipe of the kind `key`, with the kind's `params` (an
  outcome as `on`, a `condition`, `max_visits`, `at_cap`) and, when `params` holds it, its
  `name`: the ops of one undo step (one `set_edge` for what the canvas draws, then the kind, its
  condition, `at_cap` and name in the edge's data) and the History's words, or the sentence the
  kind refuses with.
  """
  @spec convert(map(), String.t(), String.t(), map(), map()) ::
          {:ops, [map()], String.t()} | {:error, String.t()}
  def convert(document, id, key, params, extra \\ %{}) do
    with {:ok, pipe} <- found_pipe(document, id),
         {:ok, kind} <- found_kind(key),
         ctx = pipe_ctx(document, id, extra),
         :ok <- offered(kind, pipe, ctx),
         {:ok, fields} <- kind.apply(pipe, params, ctx),
         {:ok, name} <- pipe_name(params, pipe) do
      next =
        Map.merge(pipe, %{
          "kind" => key,
          "label" => name,
          "on" => fields[:on],
          "condition" => fields[:condition],
          "script" => fields[:script],
          "language" => fields[:language],
          "max_visits" => fields[:max_visits],
          "at_cap" => fields[:at_cap],
          "keep_rounds" => fields[:keep_rounds]
        })

      tone = kept_tone(document, id, pipe["kind"], kind)
      {:ops, edge_ops(id, next, tone, ctx), made_words(pipe["kind"], kind)}
    end
  end

  @quick %{
    "success" => gettext_noop("Success"),
    "reject" => gettext_noop("Reject"),
    "otherwise" => gettext_noop("Otherwise")
  }

  @doc """
  The quick picks of the line menu's "What is this path?" field, `[{id, words, tone}]`: Success
  (green), Reject (red) and Otherwise (grey), each one press that names the line, sets its kind
  and its colour together (`name_path/4`).
  """
  @spec quick_picks() :: [{String.t(), String.t(), String.t()}]
  def quick_picks do
    [
      {"success", Gettext.gettext(MishkaCmsCore.Gettext, @quick["success"]), "ok"},
      {"reject", Gettext.gettext(MishkaCmsCore.Gettext, @quick["reject"]), "no"},
      {"otherwise", Gettext.gettext(MishkaCmsCore.Gettext, @quick["otherwise"]), "plain"}
    ]
  end

  @doc """
  The quick picks of the pipe `id` of `document`: first a chip for each outcome the step it
  leaves has from its own settings (`MishkaAutomation.StepType.own_outcomes/2`, a classify step's
  labels) that no other pipe out of its group follows yet, then `quick_picks/0`. A press on one
  of the first makes the pipe that outcome's success path (`name_path/4`).
  """
  @spec quick_picks(map(), String.t(), map()) :: [{String.t(), String.t(), String.t()}]
  def quick_picks(document, id, extra \\ %{}) do
    from = document |> the_edge(id) |> Helpers.field(:from)

    followed =
      for edge <- document.edges,
          Helpers.field(edge, :from) == from and Helpers.field(edge, :id) != id,
          do: Helpers.field(edge, :on)

    own =
      for {on, words} <- own_outcomes(document, id, extra),
          on not in followed,
          do: {on, words, "ok"}

    Enum.uniq_by(own ++ quick_picks(), fn {_key, words, _tone} -> words end)
  end

  # `[{outcome, its words}]` for the outcomes the step before the pipe has from its settings.
  defp own_outcomes(document, id, extra) do
    ctx = pipe_ctx(document, id, extra)
    for on <- Map.get(ctx, :own, []), do: {on, unmark(Map.fetch!(ctx.labels, on))}
  end

  @doc """
  Names the pipe `id` of `document` with `words`, typed in the line menu's field or a quick pick
  pressed there (`quick_picks/3`), as one undo step:

    * an outcome the step before it has from its own settings (a classify step's label, by its
      words or its key): the success path on that outcome, whose badge says it;
    * "Success": the success path where the step before it has outcomes, else a condition line,
      green;
    * "Reject": the failure path where the step before it has outcomes, else the group's Otherwise
      line while it has none, else a condition line, red;
    * "Otherwise": the group's Otherwise line, grey, with no name of its own (refused when another
      line out of the group already is);
    * any other words: the line's name, its kind and colour kept.

  Answers the ops and the History's words, `:none` when nothing changes, or the sentence that
  says why not.
  """
  @spec name_path(map(), String.t(), String.t(), map()) ::
          {:ops, [map()], String.t()} | :none | {:error, String.t()}
  def name_path(document, id, words, extra \\ %{}) do
    words = String.trim(words)

    with {:ok, pipe} <- found_pipe(document, id),
         nil <- own_outcome(document, id, words, extra),
         :ok <- at_most(words, @pipe_name) do
      keys = document |> pipe_kinds(id, extra) |> Enum.map(&Plugins.key/1)
      picked(quick(words), document, id, {pipe, keys, words}, extra)
    else
      {:own, on} ->
        document |> convert(id, "success", %{"name" => "", "on" => on}, extra) |> named()

      error ->
        error
    end
  end

  defp own_outcome(document, id, words, extra) do
    said = words |> unmark() |> String.downcase()

    document
    |> own_outcomes(id, extra)
    |> Enum.find_value(fn {on, shown} ->
      if said in [on, String.downcase(shown)], do: {:own, on}
    end)
  end

  defp quick(words) do
    said = String.downcase(words)

    Enum.find_value(quick_picks(), fn {key, shown, _tone} ->
      if said in [String.downcase(shown), String.downcase(Map.fetch!(@quick, key))], do: key
    end)
  end

  defp picked("success", document, id, {_pipe, keys, words}, extra),
    do: retoned(document, id, outcome_or("success", keys), %{"name" => words}, "ok", extra)

  defp picked("reject", document, id, {pipe, keys, words}, extra) do
    kind =
      cond do
        "failure" in keys ->
          "failure"

        pipe["kind"] == "always" or not paths(document, the_edge(document, id)).otherwise? ->
          "always"

        true ->
          "condition"
      end

    retoned(document, id, kind, %{"name" => words}, "no", extra)
  end

  defp picked("otherwise", document, id, {pipe, _keys, _words}, extra) do
    case pipe["kind"] != "always" and paths(document, the_edge(document, id)).otherwise? do
      true ->
        {:error,
         gettext("{$group} already has an Otherwise line. Give this one a condition.",
           group: group_name(document, pipe["from"])
         )}

      false ->
        retoned(document, id, "always", %{"name" => ""}, "plain", extra)
    end
  end

  defp picked(nil, document, id, {pipe, _keys, words}, extra) do
    case pipe["label"] == words do
      true -> :none
      false -> convert(document, id, pipe["kind"], %{"name" => words}, extra) |> named()
    end
  end

  defp outcome_or(kind, keys) do
    case kind in keys do
      true -> kind
      false -> "condition"
    end
  end

  # A pick sets the colour too, over the one the kind keeps.
  defp retoned(document, id, kind, params, tone, extra) do
    case convert(document, id, kind, params, extra) do
      {:ops, [%{"item" => item} = edge | ops], _said} ->
        {:ops, [%{edge | "item" => Map.put(item, "tone", tone)} | ops], gettext("Named the path")}

      other ->
        other
    end
  end

  defp named({:ops, ops, _said}), do: {:ops, ops, gettext("Named the path")}
  defp named(other), do: other

  @doc """
  Moves the condition line `id` of `document` one place earlier (`:earlier`) or later (`:later`)
  in the order a run tries the condition lines out of its group, past the condition line beside
  it on the same outcome: one `move_edge` op (`index` among the lines leaving the group), one
  undo step; `:none` when it is first or last already, or the sentence that says why not.
  """
  @spec move_path(map(), String.t(), :earlier | :later) ::
          {:ops, [map()], String.t()} | :none | {:error, String.t()}
  def move_path(document, id, direction) do
    with {:ok, out, paths, at} <- tried_paths(document, id) do
      case {direction, at} do
        {:earlier, 0} -> :none
        {:earlier, at} -> moved(out, id, Enum.at(paths, at - 1))
        {:later, at} -> moved(out, id, Enum.at(paths, at + 1))
      end
    end
  end

  @doc """
  Puts the condition line `id` of `document` at `place` in that order, 1 the one a run tries first;
  a place past the last is the last. `:none` when it is there already.
  """
  @spec place_path(map(), String.t(), pos_integer()) ::
          {:ops, [map()], String.t()} | :none | {:error, String.t()}
  def place_path(document, id, place) do
    with {:ok, out, paths, at} <- tried_paths(document, id) do
      case min(place, length(paths)) - 1 do
        ^at -> :none
        to -> moved(out, id, Enum.at(paths, to))
      end
    end
  end

  # The lines that leave the group of the condition line `id`, those of them a run tries in turn with it,
  # and its place among these.
  defp tried_paths(document, id) do
    with {:ok, pipe} <- found_pipe(document, id),
         :ok <- condition_line(pipe) do
      on = document |> the_edge(id) |> Helpers.field(:on)
      out = Enum.filter(document.edges, &(Helpers.field(&1, :from) == pipe["from"]))

      paths =
        Enum.filter(out, &(Helpers.field(&1, :on) == on and condition?(&1) and not loop?(&1)))

      {:ok, out, paths, Enum.find_index(paths, &(Helpers.field(&1, :id) == id))}
    end
  end

  defp moved(_out, _id, nil), do: :none

  defp moved(out, id, beside) do
    index = Enum.find_index(out, &(Helpers.field(&1, :id) == Helpers.field(beside, :id)))

    {:ops, [%{"kind" => "move_edge", "id" => id, "index" => index}],
     gettext("Changed the order of the paths")}
  end

  defp condition_line(%{"kind" => "condition"}), do: :ok

  defp condition_line(_pipe),
    do: {:error, gettext("Only a condition line has a place in its group's order.")}

  defp the_edge(document, id),
    do: Enum.find(document.edges, %{}, &(Helpers.field(&1, :id) == id))

  # A picked colour stays through a change of kind; a pipe in its kind's colour takes the new
  # kind's, as does a loop or a pipe that joins another line.
  defp kept_tone(document, id, was, kind) do
    tone = document |> edge_tone(id) |> to_string()
    key = Plugins.key(kind)

    case colourable?(key) and tone != kind_tone(was, nil) and PipeColour.pickable?(tone) do
      true -> tone
      false -> kind.info().tone
    end
  end

  defp edge_tone(document, id) do
    Enum.find_value(document.edges, fn edge ->
      if Helpers.field(edge, :id) == id, do: Helpers.field(edge, :tone)
    end)
  end

  @doc """
  Gives the pipe `id` of `document` the colour `tone`: a pickable colour of the palette
  (`MishkaAutomation.PipeColour.palette/0`) or a `"#rrggbb"` value of its own. One `set_edge`, one
  undo step, the History's "Changed the pipe's colour"; or the sentence that says why not (a loop
  keeps its amber, a line that joins another line its kind's colour). The line menu's dots, its
  custom colour and the Pipe tab's Colour field all save it.
  """
  @spec recolour(map(), String.t(), String.t() | nil, map()) ::
          {:ops, [map()], String.t()} | :none | {:error, String.t()}
  def recolour(document, id, tone, _extra \\ %{}) do
    tone = tone && String.downcase(String.trim(tone))

    with {:ok, pipe} <- found_pipe(document, id),
         :ok <- colour_rule(pipe["kind"], tone) do
      case to_string(edge_tone(document, id)) == tone do
        true ->
          :none

        false ->
          {:ops, [%{"kind" => "set_edge", "id" => id, "item" => %{"tone" => tone}}], recoloured()}
      end
    end
  end

  @doc "The History's words for a change of a pipe's colour (`recolour/4`)."
  @spec recoloured() :: String.t()
  def recoloured, do: gettext("Changed the pipe's colour")

  defp colour_rule(kind, tone) do
    cond do
      not colourable?(kind) and back_kind?(kind) ->
        {:error, gettext("A loop keeps its amber, so it never reads as a line forwards.")}

      not colourable?(kind) ->
        {:error, gettext("A line that joins another line keeps its own colour.")}

      PipeColour.pickable?(tone) ->
        :ok

      true ->
        {:error,
         gettext("Choose a colour of the row, or a colour of its own written as #rrggbb.")}
    end
  end

  defp found_pipe(document, id) do
    case pipe_of(document, id) do
      nil -> {:error, gettext("That pipe is no longer on the canvas.")}
      pipe -> {:ok, pipe}
    end
  end

  defp found_kind(key) do
    case Plugins.fetch(:pipe_kinds, key) do
      {:ok, kind} -> {:ok, kind}
      :error -> {:error, gettext("This kind of pipe is not installed.")}
    end
  end

  defp offered(kind, pipe, ctx) do
    cond do
      Plugins.key(kind) == pipe["kind"] or fits?(kind, pipe, ctx) ->
        :ok

      ctx.back? ->
        {:error,
         gettext("This pipe goes back to an earlier group, so it stays a loop with its cap.")}

      PipeKind.back?(kind) ->
        {:error, gettext("Only a pipe that goes back to an earlier group is a loop.")}

      ctx[:meets?] ->
        {:error,
         gettext(
           "This pipe goes into another trigger's line, so it stays a pipe that joins another line."
         )}

      PipeKind.meets?(kind) ->
        {:error,
         gettext("Only a pipe from one trigger's line into another's joins another line.")}

      true ->
        {:error,
         gettext("The step before this pipe has no outcome for \"{$kind}\".",
           kind: kind.info().label
         )}
    end
  end

  defp pipe_name(%{"name" => name}, _pipe) when is_binary(name) do
    case String.trim(name) do
      "" -> {:ok, nil}
      name -> with :ok <- at_most(name, @pipe_name), do: {:ok, name}
    end
  end

  defp pipe_name(_params, pipe), do: {:ok, pipe["label"]}

  defp edge_ops(id, next, tone, ctx) do
    [
      %{
        "kind" => "set_edge",
        "id" => id,
        "item" => %{
          "on" => next["on"],
          "tone" => tone,
          "max_visits" => next["max_visits"],
          "label" => pipe_words(next, ctx)
        }
      }
      | for(
          {path, value} <- [
            {"kind", next["kind"]},
            {"condition", next["condition"]},
            {"script", next["script"]},
            {"language", next["language"]},
            {"at_cap", next["at_cap"]},
            {"keep_rounds", next["keep_rounds"]},
            {"name", next["label"]}
          ],
          do: %{"kind" => "set_data", "id" => id, "path" => [path], "value" => value}
        )
    ]
  end

  defp made_words(was, kind) do
    case was == Plugins.key(kind) do
      true -> pipe_changed()
      false -> PipeKind.made_words(kind)
    end
  end

  @doc "The History's words for a change of a pipe that keeps its kind (`convert/5`)."
  @spec pipe_changed() :: String.t()
  def pipe_changed, do: gettext("Changed the pipe")

  @doc """
  Says on telemetry that a pipe was made another kind, once the session stored it: `result` is
  what `MishkaCmsBuilder.DocumentSession.apply_ops/4` answered for `convert/5`'s ops, and is
  answered as it came. A refused change, or one that kept the kind, says nothing.
  """
  @spec kind_changed(result, String.t() | nil, String.t(), map()) :: result when result: term()
  def kind_changed({:ok, _session} = result, from, to, extra) when from != to do
    :telemetry.execute(
      [:mishka_cms, :automation_builder, :pipe_kind, :changed],
      %{count: 1},
      %{from: from, to: to, workflow_id: extra[:workflow_id]}
    )

    result
  end

  def kind_changed(result, _from, _to, _extra), do: result

  @doc """
  The site of the workflow a builder `ctx` edits: the one the editor keeps in its session's `meta`
  (`ctx.token`; a master's own site is none), else the one the press was made in.
  """
  @spec site_of(map()) :: String.t() | nil
  def site_of(%{token: token} = ctx) when is_binary(token) do
    case DocumentSession.fetch(token) do
      {:ok, session} -> (session.meta || %{})[:site_id] || ctx[:site_id]
      :error -> ctx[:site_id]
    end
  end

  def site_of(ctx), do: ctx[:site_id]

  @doc """
  The words on a pipe: its name, and for a loop its cap, the runs of its group with the first
  ("At most 3 runs", or the name with ", at most 3 runs", the pipe kind's badge words) and
  ", then fails" when its `at_cap` fails the run in place of taking the other pipe.
  """
  @spec pipe_label(map()) :: String.t() | nil
  def pipe_label(%{"max_visits" => cap} = pipe) when is_integer(cap) do
    case {pipe["label"], pipe["at_cap"]} do
      {name, "fail"} when name in [nil, ""] ->
        plain("default", gettext_noop("At most {$cap} runs, then fails"), cap: cap)

      {name, _other_pipe} when name in [nil, ""] ->
        plain("default", gettext_noop("At most {$cap} runs"), cap: cap)

      {name, "fail"} ->
        plain("default", gettext_noop("{$name}, at most {$cap} runs, then fails"),
          name: name,
          cap: cap
        )

      {name, _other_pipe} ->
        plain("default", gettext_noop("{$name}, at most {$cap} runs"), name: name, cap: cap)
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
      {:ok, mode} -> String.downcase(mode.info().label)
      :error -> key
    end
  end

  @impl true
  def save(document, %{id: id, actor: actor} = ctx) do
    :telemetry.span([:mishka_cms, :automation_builder, :save], %{workflow_id: id}, fn ->
      result = write(document, id, actor, ctx[:stamp])
      {result, stop_meta(result, id)}
    end)
  end

  defp stop_meta({:ok, %{problems: problems}}, id),
    do: %{workflow_id: id, outcome: :saved, problems: length(problems)}

  defp stop_meta(_refused, id), do: %{workflow_id: id, outcome: :refused, problems: 0}

  # THE SAVE DESCENDS FROM THE SESSION'S STAMP: `:save_draft` writes only over a workflow that
  # still holds it, so a draft someone saved since is refused, never written over. The draft's
  # `meta` (its name and what it does) is the workflow's, never the session's copy: the builder
  # does not edit it, and a rename writes it at once without moving the stamp.
  defp write(document, id, actor, stamp) do
    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor),
         draft = held_meta(saved_draft(document), workflow),
         params = descended(%{draft: draft}, stamp),
         {:ok, saved} <- MishkaAutomation.Scope.update(workflow, :save_draft, params, actor) do
      {:ok,
       %{
         saved_at: saved.updated_at,
         stamp: stamp(saved.draft_revision, draft, run_limit_of(document)),
         problems: Audit.pinned(saved.draft_problems, document)
       }}
    else
      {:error, error} -> {:error, refusal(error)}
    end
  end

  defp run_limit_of(document), do: get_in(to_draft(document), ["limits", "max_run_seconds"])

  defp held_meta(draft, %{draft: %{"meta" => %{} = meta}}), do: Map.put(draft, "meta", meta)
  defp held_meta(draft, _workflow), do: draft

  defp descended(params, {revision, {memory, run_limit}}) when is_integer(revision),
    do: Map.merge(params, %{stamp: revision, memory_mark: memory, run_limit_mark: run_limit})

  defp descended(params, stamp) when is_integer(stamp), do: Map.put(params, :stamp, stamp)
  defp descended(params, _no_stamp), do: params

  # The draft stamp: the workflow's `draft_revision` and the marks of what the session's document
  # holds of its settings (`MishkaAutomation.Resources.Changes.SaveDraft`).
  defp stamp(revision, draft, run_limit),
    do: {revision, {SaveDraft.memory_mark(draft), SaveDraft.run_limit_mark(run_limit)}}

  defp refusal(%Ash.Error.Invalid{errors: errors} = error) do
    case Enum.any?(errors, &match?(%Ash.Error.Changes.StaleRecord{}, &1)) do
      true -> gettext("Someone saved a newer draft; reload to see it.")
      false -> MishkaGervaz.Errors.extract_error_message(error, Workflow)
    end
  end

  defp refusal(error), do: MishkaGervaz.Errors.extract_error_message(error, Workflow)

  @doc """
  Each start of `document` with the name a person knows it by, the main one first: `{key, name}`,
  its start group's name (`MishkaAutomation.Workflow.Draft.start_names/2`). The rule forms say
  them as what `trigger.start` holds.
  """
  @spec start_names(map()) :: [{String.t() | nil, String.t()}]
  def start_names(document) do
    draft = to_draft(document)
    Draft.start_names(draft["triggers"], draft["groups"])
  end

  @doc """
  The draft a graph stands for, as its readers take it. Groups in the graph's order, steps in their
  groups' order, pipes in the edges' order, and in its `metadata` `"placed" => true` and the
  edges' ids (`"pipe_ids"`), so the next load keeps the groups where they are and every pipe its id.
  A stored value of the wrong kind is not in it (`MishkaAutomation.Workflow.Readable`);
  `saved_draft/1` has it.
  """
  @spec to_draft(map()) :: map()
  def to_draft(document), do: document |> marked_draft() |> Readable.unmark() |> elem(0)

  @doc """
  `to_draft/1` with the stored values of the wrong kind in their places, for what must lose nothing
  a person wrote before they mend it: a save, the check and the Code view.
  """
  @spec saved_draft(map()) :: map()
  def saved_draft(document) do
    {draft, unread} = document |> marked_draft() |> Readable.unmark()
    Readable.whole(draft, unread)
  end

  @doc "`to_draft/1` with each part's values of the wrong kind in the part, under `\"unread\"`."
  @spec marked_draft(map()) :: map()
  def marked_draft(document) do
    kept = get_in(plain(document.meta), ["draft"]) || %{}

    metadata =
      Map.merge(kept["metadata"] || %{}, %{
        "placed" => true,
        "pipe_ids" => Enum.map(document.edges, &Helpers.field(&1, :id))
      })

    {triggers, nodes} = Enum.split_with(document.nodes, &TriggerPart.trigger?(plain(&1)))
    leads = leads(triggers)
    groups = Enum.map(document.containers, &group(&1, leads))

    triggers = triggers |> Enum.map(&plain/1) |> TriggerPart.ordered()

    steps =
      for container <- document.containers,
          node <-
            Enum.filter(nodes, &(Helpers.field(&1, :container) == Helpers.field(container, :id))),
          do: step(node)

    kept
    |> Map.merge(%{
      "triggers" => draft_triggers(triggers, groups),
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
  defp limits(triggers, kept) do
    case Enum.find(triggers, &TriggerPart.main?/1) do
      nil -> kept["limits"] || %{}
      main -> Map.put(kept["limits"] || %{}, "max_run_seconds", TriggerPart.run_limit(main))
    end
  end

  # The main trigger names its group only when it is not the first top-level one, as the draft
  # reads a main trigger with none; every other one names its key and its group.
  defp draft_triggers([], _groups), do: [TriggerPart.of_draft(%{})]

  defp draft_triggers(nodes, groups) do
    for node <- nodes do
      trigger = TriggerPart.of_node(node)
      group = node["container"]

      case TriggerPart.main?(node) do
        true when is_map_key(trigger, "group") -> Map.put(trigger, "group", group)
        true -> main_group(trigger, group, Draft.start_group(groups))
        false -> Map.merge(trigger, %{"key" => node["id"], "group" => group})
      end
    end
  end

  defp main_group(trigger, first, first), do: trigger
  defp main_group(trigger, group, _first), do: Map.put(trigger, "group", group)

  # How many trigger nodes lead each group, by its key.
  defp leads(triggers), do: Enum.frequencies_by(triggers, &Helpers.field(&1, :container))

  defp shifted(nil, _by), do: nil
  defp shifted(place, by), do: max(place + by, 0)

  defp group(container, leads) do
    data = stored(Helpers.field(container, :data))
    parent = Helpers.field(container, :parent)

    %{
      "key" => Helpers.field(container, :id),
      "name" => Helpers.field(container, :label),
      "mode" => data["mode"] || "in_order",
      "x" => Helpers.field(container, :x),
      "y" => Helpers.field(container, :y),
      "note" => data["note"],
      "parent" => parent,
      "place" => parent && shifted(Helpers.field(container, :place), -(leads[parent] || 0)),
      "rules" => data["rules"] || %{},
      "level" => data["level"],
      "budget" => data["budget"],
      "unread" => data["unread"],
      "runs_on" => data["runs_on"]
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp step(node) do
    data = stored(Helpers.field(node, :data))

    %{
      "id" => Helpers.field(node, :id),
      "type" => Helpers.field(node, :type),
      "name" => Helpers.field(node, :label),
      "group" => Helpers.field(node, :container),
      "settings" => data["settings"] || %{},
      "timeout_seconds" => data["timeout_seconds"],
      "retry" => data["retry"] || %{},
      "note" => data["note"],
      "sandbox" => data["sandbox"],
      "fallback" => data["fallback"],
      "review" => data["review"],
      "ends_on" => if(data["ends_on"] != [], do: data["ends_on"]),
      "checks" => if(data["checks"] != [], do: data["checks"]),
      "unread" => data["unread"]
    }
    |> Map.merge(OwnWords.take(data))
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp pipe(edge) do
    data = stored(Helpers.field(edge, :data))

    %{
      "from" => Helpers.field(edge, :from),
      "to" => Helpers.field(edge, :to),
      "on" => Helpers.field(edge, :on),
      "label" => data["name"],
      "kind" => data["kind"] || "always",
      "tone" => stored_tone(data["kind"] || "always", Helpers.field(edge, :tone)),
      "max_visits" => Helpers.field(edge, :max_visits),
      "at_cap" => data["at_cap"],
      "keep_rounds" => data["keep_rounds"],
      "condition" => data["condition"],
      "script" => data["script"],
      "language" => data["language"],
      "route" => route(data["route"]),
      "unread" => data["unread"]
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  # A pipe's hand-set route as the draft keeps it: text keys, none when nothing is set.
  defp route(%{} = route) when map_size(route) > 0,
    do: Map.new(route, fn {key, value} -> {to_string(key), value} end)

  defp route(_none), do: nil

  @impl true
  def problems(document, ctx), do: Audit.findings(document, ctx)

  @doc """
  Where lines meet, marked on the canvas: for each pipe that joins another line
  (`meet?/1`), "<start> joins here" on the first step of the group it enters (on the group when it
  has no steps yet), the start being the one whose line the pipe leaves; a pipe into a group in
  no start's line marks nothing. Each mark names that start's group as its target, so pressing
  the chip takes the reader there (`%{text:, target:}`, `MishkaCmsBuilderWeb.Live.GraphCanvas`).
  A start that stands alone (`MishkaAutomation.Workflow.Draft.alone/1`) is marked too, "Starts here" on
  the step a run begins at all the same.
  The builder asks again only when the document changes, so a mark follows an add, a delete and
  an undo.
  """
  @impl true
  def marks(document, _ctx) do
    draft = to_draft(document)
    lines = Draft.lines(draft)
    names = Map.new(Draft.start_names(draft["triggers"], draft["groups"]))
    groups = Map.new(Draft.starts(draft), &{&1.key, &1.group})

    for edge <- document.edges,
        meet?(edge),
        key = line_key(lines, Helpers.field(edge, :from)),
        is_binary(key),
        is_binary(line_key(lines, Helpers.field(edge, :to))),
        reduce: begins(draft) do
      marks ->
        mark = %{text: gettext("{$start} joins here", start: names[key]), target: groups[key]}
        Map.update(marks, landing(draft, Helpers.field(edge, :to)), [mark], &(&1 ++ [mark]))
    end
  end

  defp begins(draft) do
    case Draft.alone(draft) do
      nil ->
        %{}

      %{start: start, begins: group} ->
        %{landing(draft, group) => [%{text: gettext("Starts here"), target: start}]}
    end
  end

  defp landing(draft, group) do
    Enum.find_value(draft["steps"] || [], group, &(&1["group"] == group && &1["id"]))
  end

  @impl true
  def fix(rule, fix, targets, document, ctx), do: Audit.fix(rule, fix, targets, document, ctx)

  @doc """
  The palette's colours (`MishkaAutomation.PipeColour.edge_colours/0`), then the tones of the
  installed pipe kinds that are their own (`MishkaAutomation.PipeKind.edge_colours/0`), so the
  canvas draws every colour a person may pick, and an extension's kind of pipe in its own colour,
  beside the workflow's four tones.
  """
  @impl true
  def edge_colours, do: PipeColour.edge_colours() ++ PipeKind.edge_colours()

  @doc """
  Whether the group `container` goes with its last step when that step is deleted (the builder's
  `MishkaCmsBuilderWeb.Live.GraphCanvas.removal/3`): every group but a start group
  (`MishkaAutomationWeb.Builder.Audit.start_groups/1`). A group added empty stays until it is
  removed itself.
  """
  @spec remove_emptied?(map(), map(), map()) :: boolean()
  def remove_emptied?(container, document, _ctx),
    do: not MapSet.member?(Audit.start_groups(document), Helpers.field(container, :id))

  @doc """
  The people the workflow of `document` names to answer its cards, whom a step that names nobody asks
  (`MishkaAutomation.Workflow.Answerers.of/1`).
  """
  @spec answerers(map()) :: [String.t()]
  def answerers(document),
    do: Answerers.of(get_in(plain(Helpers.field(document, :meta) || %{}), ["draft"]) || %{})

  @doc """
  What the group `id` of `document`, or the nearest one around it, says under "Runs on", with that group's name
  (`MishkaAutomation.Workflow.RunsOn.of/2`); nil for none, and for no group.
  """
  @spec runs_on(map(), String.t() | nil) :: {String.t(), String.t()} | nil
  def runs_on(_document, nil), do: nil

  def runs_on(document, id) do
    groups =
      for group <- Helpers.field(document, :containers) do
        %{
          "key" => Helpers.field(group, :id),
          "parent" => Helpers.field(group, :parent),
          "name" => Helpers.field(group, :label),
          "runs_on" => stored(Helpers.field(group, :data))["runs_on"]
        }
      end

    RunsOn.of(%{"groups" => groups}, id)
  end

  @doc """
  What the group `id` of `document` holds at any depth: its steps, a start's trigger not counted,
  and the groups inside it. Takes the builder's graph or its plain maps.
  """
  @spec held(map(), String.t()) :: %{steps: non_neg_integer(), groups: non_neg_integer()}
  def held(document, id) do
    inner = inner_groups(document, id)
    within = MapSet.new([id | inner])

    steps =
      Enum.count(document.nodes, fn node ->
        MapSet.member?(within, Helpers.field(node, :container)) and
          not TriggerPart.trigger?(plain(node))
      end)

    %{steps: steps, groups: length(inner)}
  end

  @doc """
  The groups inside the group `id` of `document` at any depth, the deepest last: each group's own
  inner groups come after it.
  """
  @spec inner_groups(map(), String.t()) :: [String.t()]
  def inner_groups(document, id) do
    kids =
      for container <- document.containers,
          Helpers.field(container, :parent) == id,
          do: Helpers.field(container, :id)

    kids ++ Enum.flat_map(kids, &inner_groups(document, &1))
  end

  @doc """
  Whether the group `id` may be removed from `document`, or the sentence that says why not: a
  group holding a step at any depth, or a group inside it, or the trigger a start begins with
  stays. The Group tab asks it before it offers to remove the group, and `check/3` refuses the
  same.
  """
  @spec removable(map(), String.t()) :: :ok | {:error, String.t()}
  def removable(document, id) do
    start? =
      Enum.any?(
        document.nodes,
        &(Helpers.field(&1, :container) == id and TriggerPart.trigger?(plain(&1)))
      )

    case {held(document, id), start?} do
      {%{steps: n}, _start?} when n > 0 ->
        {:error,
         gettext(
           ".input {$count :number}\n.match $count\none {{Move its step to another group first. A group with steps cannot be removed.}}\n* {{Move its {$count} steps to another group first. A group with steps cannot be removed.}}",
           count: n
         )}

      {%{groups: n}, _start?} when n > 0 ->
        {:error,
         gettext(
           ".input {$count :number}\n.match $count\none {{Take its inner group out first. A group holding groups cannot be removed.}}\n* {{Take its {$count} inner groups out first. A group holding groups cannot be removed.}}",
           count: n
         )}

      {_held, true} ->
        {:error, gettext("The group a start begins in stays. Its trigger is there.")}

      {_held, false} ->
        :ok
    end
  end

  @impl true
  def check(op, document, ctx) do
    with :ok <- kind_rule(op, document, ctx),
         :ok <- written_rule(op, document, ctx),
         :ok <- agent_rule(op, document, ctx),
         do: op_rule(op, document, ctx)
  end

  # NO CHANGE LEAVES A VALUE OF THE WRONG KIND ON THE CANVAS, whoever makes it: the pages that read
  # the canvas read its blocks as what they are. What a stored draft held already is set aside
  # (`to_graph/1`), so a draft put in place by a catch-up passes.
  defp kind_rule(_op, _document, %{catch_up: true}), do: :ok

  defp kind_rule(op, document, _ctx) do
    {now, _unread} = op |> written(document) |> Readable.unmark()

    case Readable.refusals(now) do
      [] -> :ok
      [sentence | _more] -> {:error, sentence}
    end
  end

  # What `op` writes, as a draft of it alone; a graph that is none is refused where it is applied.
  defp written(%{kind: :replace, graph: graph}, _document) do
    case Graph.builder(graph) do
      {:ok, graph} -> marked_draft(graph)
      {:error, _errors} -> %{}
    end
  end

  defp written(op, document) do
    {_before, now} = parts(op, document)
    Map.merge(now, triggers_after(op, document))
  end

  defp triggers_after(%{kind: :add_node, item: item}, _document) do
    case TriggerPart.trigger?(plain(item)) do
      true -> %{"triggers" => [stored(Helpers.field(item, :data))["trigger"]]}
      false -> %{}
    end
  end

  defp triggers_after(%{kind: :set_data, id: id, path: [_ | _] = path, value: value}, document) do
    case trigger_node(document, id) do
      nil ->
        %{}

      node ->
        data = node |> Helpers.field(:data) |> stored() |> data_at(path, Shapes.to_data(value))
        %{"triggers" => [data["trigger"]]}
    end
  end

  defp triggers_after(_op, _document), do: %{}

  @budget ~w(max_run_seconds max_steps max_cost max_parallel max_items max_depth max_branches step_seconds)

  # AN AGENT NEVER LOOSENS A LEVEL OR A LIMIT, and the settings it writes build (ADR 0031): an op
  # that can touch them (`ctx.agent` set, the builder's `MishkaCmsBuilder.AgentKindDocument`) is
  # tried on a copy, and the draft it would leave is compared with the draft before it. A
  # catch-up puts another person's saved draft in place, which is never the agent's writing.
  defp agent_rule(_op, _document, %{catch_up: true}), do: :ok

  defp agent_rule(%{kind: kind} = op, document, %{agent: agent} = ctx)
       when is_binary(agent) and kind in [:replace, :set_data, :add_container, :add_node] do
    with {:ok, graph} <- Graph.builder(document),
         {:ok, next} <- tried(Graph.Op.apply_to(op, graph)) do
      with :ok <- budget_rule(to_draft(document), to_draft(next), held_level(ctx)),
           do: built_rule(op, next)
    else
      _not_applied -> :ok
    end
  end

  defp agent_rule(_op, _document, _ctx), do: :ok

  defp tried({:ok, graph}), do: {:ok, graph}
  defp tried({:ok, graph, _focus}), do: {:ok, graph}
  defp tried(refused), do: refused

  # The workflow's level, as the session read it with the workflow (`load/1`'s `meta`).
  defp held_level(%{token: token}) when is_binary(token) do
    case DocumentSession.fetch(token) do
      {:ok, %{meta: %{level: level}}} when is_integer(level) -> level
      _none -> nil
    end
  end

  defp held_level(_ctx), do: nil

  # Each limit an empty value leaves to a default (`MishkaAutomation.Workflow.Definition.Limits`):
  # compared as that default, so an agent may lower it.
  defp budget_rule(before, next, level) do
    {:ok, defaults} = MishkaAutomation.Workflow.Definition.Limits.builder(%{})
    defaults = Shapes.to_data(defaults)
    was = Map.merge(defaults, before["limits"] || %{}, fn _key, kept, set -> set || kept end)
    now = Map.merge(defaults, next["limits"] || %{}, fn _key, kept, set -> set || kept end)

    case Enum.find(@budget, &looser?(&1, was[&1], now[&1])) do
      nil -> levels_rule(before, next, level || was["level"])
      field -> {:error, loosened(field)}
    end
  end

  # A group's level is its own, else the workflow's; an agent's change leaves none above where it
  # was, and a new group none above the workflow's. The workflow's own level is never the draft's
  # to change (`MishkaAutomation.Resources.Changes.SaveDraft` keeps it).
  defp levels_rule(before, next, top) do
    was = Map.new(before["groups"] || [], &{&1["key"], &1["level"] || top})

    case Enum.find(
           next["groups"] || [],
           &raised?(&1["level"] || top, Map.get(was, &1["key"], top))
         ) do
      nil ->
        group_budgets_rule(before, next)

      group ->
        {:error,
         gettext("An agent does not raise the level of the group {$group}.",
           group: group["name"] || group["key"]
         )}
    end
  end

  # A group's budget, once a person set one, is never raised or taken away by an agent.
  defp group_budgets_rule(before, next) do
    was = Map.new(before["groups"] || [], &{&1["key"], &1["budget"]})

    case Enum.find(next["groups"] || [], &spends_more?(&1["budget"], was[&1["key"]])) do
      nil ->
        :ok

      group ->
        {:error,
         gettext("An agent does not raise or clear the budget for the group {$group}.",
           group: group["name"] || group["key"]
         )}
    end
  end

  defp spends_more?(_now, nil), do: false
  defp spends_more?(nil, _was), do: true
  defp spends_more?(now, was), do: now > was

  defp raised?(level, was) when is_integer(level) and is_integer(was), do: level > was
  defp raised?(level, nil), do: is_integer(level)
  defp raised?(_level, _was), do: false

  # Whether `now` lets a run go further than `was`. The level and every limit count up; `0` is no
  # limit for a time, an empty cost is no limit, and any other empty limit is the site's or the
  # app's, which an agent neither clears to nor sets from.
  defp looser?(_field, same, same), do: false
  # Empty is 1,000 on the run's own line, with what a for-each makes beside it.
  defp looser?("max_steps", was, nil), do: is_number(was)
  defp looser?("max_steps", nil, now), do: now > 1_000
  defp looser?(field, was, now), do: field |> rank(now) |> above?(rank(field, was))

  defp rank(field, 0) when field in ["max_run_seconds", "step_seconds"], do: :none
  defp rank("max_cost", nil), do: :none
  defp rank(_field, nil), do: :default
  defp rank(_field, value), do: value

  defp above?(:none, _was), do: true
  defp above?(_now, :none), do: false
  defp above?(:default, _was), do: true
  defp above?(_now, :default), do: true
  defp above?(now, was) when is_number(now) and is_number(was), do: now > was
  defp above?(_now, _was), do: true

  defp loosened(field),
    do:
      gettext(
        "An agent may lower {$field} or keep it; raising it, clearing it or setting one the workflow leaves to the site waits for a person.",
        field: field
      )

  # The settings an agent writes on a step or a trigger build with its type's settings, as a
  # publish asks; a new step that keeps the library's seed is set up later.
  defp built_rule(%{kind: :set_data, id: id, path: ["settings" | _rest]}, next),
    do: next |> node_of(id) |> step_built(next)

  defp built_rule(%{kind: :set_data, id: id, path: ["trigger", "settings" | _rest]}, next),
    do: next |> node_of(id) |> trigger_built()

  defp built_rule(%{kind: :add_node, item: item}, next) do
    node = node_of(next, item_id(item) || Helpers.field(List.last(next.nodes), :id))
    type = node && Helpers.field(node, :type)

    case {node, type && Plugins.fetch(:step_types, type)} do
      {nil, _type} -> :ok
      {_node, {:ok, module}} -> if seeded?(node, module), do: :ok, else: step_built(node, next)
      _other -> :ok
    end
  end

  defp built_rule(_op, _next), do: :ok

  defp seeded?(node, module),
    do:
      stored(Helpers.field(node, :data))["settings"] in [
        nil,
        %{},
        Shapes.to_data(StepType.seed(module))
      ]

  defp node_of(graph, id), do: Enum.find(graph.nodes, &(Helpers.field(&1, :id) == id))

  defp step_built(nil, _document), do: :ok

  defp step_built(node, document) do
    case TriggerPart.trigger?(plain(node)) do
      true ->
        trigger_built(node)

      false ->
        step = node |> step() |> Answerers.fill(answerers(document))

        case MishkaAutomation.Workflow.Definition.build_step(step) do
          {:ok, _built} -> :ok
          {:error, [%{} = error | _rest]} -> {:error, setting_words(error)}
          {:error, _errors} -> {:error, gettext("These settings are not valid.")}
        end
    end
  end

  defp trigger_built(nil), do: :ok

  defp trigger_built(node) do
    trigger = TriggerPart.of_node(node)

    case TriggerPart.settings_module(trigger) do
      nil ->
        :ok

      module ->
        case module.builder(trigger["settings"] || %{}) do
          {:ok, _built} -> :ok
          {:error, [%{} = error | _rest]} -> {:error, setting_words(error)}
          {:error, _errors} -> {:error, gettext("These settings are not valid.")}
        end
    end
  end

  defp setting_words(%{field: field, message: message}) when not is_nil(field),
    do: gettext("{$field}: {$message}", field: to_string(field), message: to_string(message))

  defp setting_words(%{message: message}), do: to_string(message)

  defp op_rule(%{kind: :remove_node, id: id} = op, document, ctx) do
    case trigger_node(document, id) do
      nil -> rule(op, document)
      node -> remove_trigger_rule(node, ctx)
    end
  end

  defp op_rule(op, document, _ctx), do: rule(op, document)

  # Code is written only with its language's permission, in a language on for the site
  # (`ScriptWriter`): a change that adds a script or changes one is refused before it lands, in
  # the workflow's own sentence; moving, renaming or
  # removing one is anyone's who edits the workflow. A catch-up (`ctx.catch_up`) puts in place a
  # draft the workflow already holds, another person's saved one, so its scripts are not this
  # person's writing; the workflow's `:save_draft` still refuses a script that differs from it.
  # A machine a step names for the first time is asked about the same way
  # (`MishkaAutomation.Coding.Machines.Named.refused/4`), and a key typed into a step's headers is
  # never taken in (`MishkaAutomation.Workflow.TypedKeys`).
  defp written_rule(_op, _document, %{catch_up: true}), do: :ok

  defp written_rule(op, document, ctx) do
    {before, after_op} = parts(op, document)
    code = &ScriptWriter.scripts/1

    case ScriptWriter.refused(code.(after_op), code.(before), ctx[:actor], %{}, site_of(ctx)) ||
           machine_refused(after_op, before, ctx) || key_refused(after_op, before) do
      nil -> :ok
      sentence -> {:error, sentence}
    end
  end

  defp key_refused(after_op, before) do
    with {_step, _n, sentence} <- TypedKeys.refused(after_op, before), do: sentence
  end

  defp machine_refused(after_op, before, ctx) do
    case Named.ids(after_op) -- Named.ids(before) do
      [] ->
        nil

      _named ->
        Named.refused(after_op, before, placed(ctx), ctx[:actor])
    end
  end

  defp placed(%{id: "" <> id, actor: actor}) do
    case Ash.get(Workflow, id, action: :read_any, actor: actor) do
      {:ok, workflow} -> Map.take(workflow, [:site_id, :project_id])
      {:error, _gone} -> %{site_id: nil, project_id: nil}
    end
  end

  defp placed(ctx), do: %{site_id: site_of(ctx), project_id: nil}

  # What the parts an op adds, changes or puts in place are, before it and after it, as a draft of them alone.
  defp parts(%{kind: :add_node, item: item}, _document), do: {%{}, part_draft(:node, item)}

  defp parts(%{kind: :add_container, item: item}, _document),
    do: {%{}, part_draft(:container, item)}

  defp parts(%{kind: :add_edge, item: item}, _document), do: {%{}, part_draft(:edge, item)}

  defp parts(%{kind: :set_data, id: id, path: [_ | _] = path, value: value}, document) do
    case part(document, id) do
      nil ->
        {%{}, %{}}

      {kind, item} ->
        data = item |> Helpers.field(:data) |> stored() |> data_at(path, Shapes.to_data(value))
        {part_draft(kind, item), part_draft(kind, Map.put(plain(item), "data", data))}
    end
  end

  defp parts(%{kind: :replace, graph: graph}, document),
    do: {graph_draft(document), graph_draft(graph)}

  defp parts(_op, _document), do: {%{}, %{}}

  defp part(document, id) do
    case Enum.find(document.nodes, &(Helpers.field(&1, :id) == id)) do
      nil ->
        case Enum.find(document.containers, &(Helpers.field(&1, :id) == id)) do
          nil -> edge_part(document, id)
          container -> {:container, container}
        end

      node ->
        {:node, node}
    end
  end

  defp edge_part(document, id) do
    case Enum.find(document.edges, &(Helpers.field(&1, :id) == id)) do
      nil -> nil
      edge -> {:edge, edge}
    end
  end

  defp part_draft(:node, node), do: %{"steps" => [step(node)]}
  defp part_draft(:container, group), do: %{"groups" => [group(group, %{})]}
  defp part_draft(:edge, edge), do: %{"pipes" => [pipe(edge)]}

  defp graph_draft(graph) do
    %{
      "steps" => graph |> Helpers.field(:nodes) |> List.wrap() |> Enum.map(&step/1),
      "groups" => graph |> Helpers.field(:containers) |> List.wrap() |> Enum.map(&group(&1, %{})),
      "pipes" => graph |> Helpers.field(:edges) |> List.wrap() |> Enum.map(&pipe/1)
    }
  end

  # `MishkaCmsBuilder.Graph.Op`'s `:set_data`: `value` at `path` in an item's data, `nil` taking
  # the key out.
  defp data_at(data, [key], nil), do: Map.delete(data, key)
  defp data_at(data, [key], value), do: Map.put(data, key, value)

  defp data_at(data, [key | rest], value) do
    inner =
      case Map.get(data, key) do
        %{} = map -> map
        _other -> %{}
      end

    Map.put(data, key, data_at(inner, rest, value))
  end

  # The main start stays; another start goes only from its Step tab, whose ops name it.
  defp remove_trigger_rule(node, ctx) do
    id = Helpers.field(node, :id)

    cond do
      TriggerPart.main?(plain(node)) -> {:error, TriggerPart.main_stays()}
      (ctx[:params] || %{})["remove_start"] == id -> :ok
      true -> {:error, gettext("Remove a start from its Step tab.")}
    end
  end

  defp trigger_node(document, id) do
    Enum.find(document.nodes, &(Helpers.field(&1, :id) == id and TriggerPart.trigger?(plain(&1))))
  end

  defp rule(%{kind: :rename, id: id, label: label}, document) do
    name = String.trim(label || "")

    cond do
      name == "" -> {:error, gettext("Write a name.")}
      container?(document, id) -> at_most(name, @group_name)
      true -> at_most(name, @step_name)
    end
  end

  defp rule(%{kind: :move_node, id: id} = op, document) do
    case trigger_node(document, id) do
      nil ->
        first_rule(op, document)

      _trigger ->
        {:error,
         gettext(
           "A trigger stays first in its start group. Choose another way to start in the library's Triggers."
         )}
    end
  end

  defp rule(%{kind: :add_node, item: item} = op, document) do
    case TriggerPart.trigger?(plain(item)) do
      true -> start_rule(op, document)
      false -> first_rule(op, document)
    end
  end

  defp rule(%{kind: :remove_container, id: id}, document), do: removable(document, id)

  defp rule(%{kind: :nest, id: id, container: parent}, document) when parent not in [nil, ""],
    do: nest_rule(id, parent, document)

  defp rule(%{kind: :add_container, item: item}, _document) do
    case item_id(item) do
      nil -> :ok
      id -> group_key(id)
    end
  end

  defp rule(%{kind: :add_edge, item: item}, document) do
    pipe = plain(item)

    with :ok <- ends_rule(pipe, document),
         :ok <- place_rule(pipe, nil, document),
         :ok <- kind_rule(pipe),
         :ok <- meet_rule(pipe, nil, document),
         do: pipe_rule(pipe)
  end

  defp rule(%{kind: :set_edge, id: id, item: item}, document) do
    changes = plain(item)
    stored = edge_of(document, id)
    pipe = Map.merge(stored, changes)

    with :ok <- ends_rule(pipe, document),
         :ok <- moved_rule(pipe, stored, id, document),
         :ok <- kind_rule(changes),
         :ok <- meet_rule(pipe, id, document),
         do: pipe_rule(pipe)
  end

  defp rule(_op, _document), do: :ok

  # A trigger stays first in its group: no step goes before it.
  defp first_rule(%{container: container, index: 0}, document) when is_binary(container) do
    case Enum.any?(
           document.nodes,
           &(TriggerPart.trigger?(plain(&1)) and Helpers.field(&1, :container) == container)
         ) do
      true -> {:error, gettext("The trigger stays first in its group. Put the step after it.")}
      false -> :ok
    end
  end

  defp first_rule(_op, _document), do: :ok

  # A trigger begins a group of its own on the canvas, which holds nothing yet.
  defp start_rule(%{container: container}, document) when is_binary(container) do
    case top_group?(document, container) and
           not Enum.any?(document.nodes, &(Helpers.field(&1, :container) == container)) do
      true -> :ok
      false -> {:error, start_refusal()}
    end
  end

  defp start_rule(_op, _document), do: {:error, start_refusal()}

  defp start_refusal,
    do:
      gettext(
        "A trigger begins a group of its own. Press \"Add another start\" in the library's Triggers."
      )

  # The draft's nesting rules (`MishkaAutomation.Workflow.Draft`): a group inside a group has no
  # pipes and holds no trigger, and groups sit at most `max_depth` deep.
  defp nest_rule(id, parent, document) do
    parents =
      Map.new(document.containers, &{Helpers.field(&1, :id), Helpers.field(&1, :parent)})
      |> Map.put(id, parent)

    deepest =
      document.containers |> Enum.map(&depth(Helpers.field(&1, :id), parents)) |> Enum.max()

    max = Defaults.get() |> then(&min(&1.groups.max_depth, &1.ceilings.max_depth))

    cond do
      Enum.any?(document.edges, &(Helpers.field(&1, :from) == id or Helpers.field(&1, :to) == id)) ->
        {:error,
         gettext(
           "A group with pipes stays on the canvas: a group inside a group has no pipes; its result goes back to its parent."
         )}

      Enum.any?(
        document.nodes,
        &(TriggerPart.trigger?(plain(&1)) and Helpers.field(&1, :container) == id)
      ) ->
        {:error,
         gettext("The group the workflow starts in stays on the canvas. Its trigger is there.")}

      deepest > max ->
        {:error, gettext("Groups may sit at most {$max} deep.", max: max)}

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
    do:
      Enum.any?(
        document.containers,
        &(Helpers.field(&1, :id) == id and is_nil(Helpers.field(&1, :parent)))
      )

  # A pipe's kind is one installed on `automation:pipe_kinds`.
  defp kind_rule(%{"data" => %{} = data}) do
    case Value.string_keys(data) do
      %{"kind" => kind} when is_binary(kind) ->
        case Plugins.fetch(:pipe_kinds, kind) do
          {:ok, _kind} -> :ok
          :error -> {:error, gettext("This kind of pipe is not installed.")}
        end

      _no_kind ->
        :ok
    end
  end

  defp kind_rule(_pipe), do: :ok

  defp edge_of(document, id) do
    case Enum.find(document.edges, &(Helpers.field(&1, :id) == id)) do
      nil -> %{}
      edge -> Map.take(plain(edge), ~w(from to max_visits data))
    end
  end

  # A `set_edge` that carries an end elsewhere (a reconnect, code, a plugin's fix) is judged
  # where the whole pipe now goes, as a line drawn there is; one that leaves both ends is not.
  defp moved_rule(%{"from" => from, "to" => to}, %{"from" => from, "to" => to}, _id, _document),
    do: :ok

  defp moved_rule(pipe, _stored, id, document), do: place_rule(pipe, id, document)

  # Where a pipe from `from` to `to` may go, `id` its own edge when it is already on the canvas: a
  # pipe to its own group or back to a group the run passed is a loop and needs its cap, and two
  # groups are joined one way by one pipe.
  defp place_rule(%{"from" => from, "to" => to} = pipe, id, document)
       when is_binary(from) and is_binary(to) do
    case {joins(from, to, id, document), pipe["max_visits"]} do
      {:taken, _cap} -> {:error, taken_refusal()}
      {:forward, _cap} -> :ok
      {_back, cap} when is_integer(cap) -> :ok
      {:own, nil} -> {:error, own_refusal()}
      {:back, nil} -> {:error, back_refusal()}
    end
  end

  defp place_rule(_pipe, _id, _document), do: :ok

  # Where a pipe from `from` to `to` goes among the other pipes (the edge `id` left out): to its
  # own group, between two groups a pipe already joins that way, back to a group the run passed
  # (loops left out, as `back?/2` reads it), or forwards.
  defp joins(same, same, _id, _document), do: :own

  defp joins(from, to, id, document) do
    others = Enum.reject(document.edges, &(id != nil and Helpers.field(&1, :id) == id))

    cond do
      Enum.any?(others, &(Helpers.field(&1, :from) == from and Helpers.field(&1, :to) == to)) ->
        :taken

      others
      |> Enum.reject(&loop?/1)
      |> Enum.group_by(&Helpers.field(&1, :from), &Helpers.field(&1, :to))
      |> leads_to?(to, from) ->
        :back

      true ->
        :forward
    end
  end

  # A line leaves to another line once, from its last group: a pipe that joins another line is
  # refused when another one (the edge `id` left out) already leaves the same line, or when its
  # group has other pipes onwards; a pipe onwards is refused from a group a meet leaves.
  defp meet_rule(%{"from" => from} = pipe, id, document) when is_binary(from) do
    case meet?(pipe) do
      true -> with :ok <- once_rule(from, id, document), do: last_rule(pipe, id, document)
      false -> last_rule(pipe, id, document)
    end
  end

  defp meet_rule(_pipe, _id, _document), do: :ok

  # The draft's "last group" rule (`MishkaAutomation.Workflow.Draft.check/1`) on a change: the
  # group a meet leaves has no other pipe a run may take onwards (a loop, a failure path or a
  # meet is not one), the edge `id` left out.
  defp last_rule(%{"from" => from} = pipe, id, document) do
    others =
      Enum.filter(
        document.edges,
        &(Helpers.field(&1, :from) == from and Helpers.field(&1, :id) != id)
      )

    clash =
      case {meet?(pipe), onward?(pipe)} do
        {true, _onward} -> Enum.any?(others, &onward?/1)
        {false, true} -> Enum.any?(others, &meet?/1)
        {false, false} -> false
      end

    case clash do
      true -> {:error, last_refusal(from, document)}
      false -> :ok
    end
  end

  # A pipe a run may take onwards: not a loop, a failure path or a pipe that joins another line.
  defp onward?(edge) do
    not loop?(edge) and
      case Plugins.fetch(:pipe_kinds, stored(Helpers.field(edge, :data))["kind"] || "always") do
        {:ok, kind} -> not PipeKind.meets?(kind) and kind.info().tone != "no"
        :error -> true
      end
  end

  defp last_refusal(group, document) do
    name =
      Enum.find_value(
        document.containers,
        group,
        &(Helpers.field(&1, :id) == group && Helpers.field(&1, :label))
      )

    gettext(
      "A line joins another line from its last group, and {$group} has other pipes onwards.",
      group: name
    )
  end

  defp once_rule(from, id, document) do
    lines = lines(document)
    line = line_key(lines, from)

    taken =
      Enum.any?(document.edges, fn edge ->
        Helpers.field(edge, :id) != id and meet?(edge) and
          line_key(lines, Helpers.field(edge, :from)) == line
      end)

    case line != nil and taken do
      true -> {:error, once_refusal()}
      false -> :ok
    end
  end

  defp once_refusal,
    do:
      gettext(
        "A line leaves to another line once, from its last group. This line already joins another line."
      )

  defp own_refusal,
    do: gettext("A pipe goes to another group. For the same group, add a loop.")

  defp taken_refusal,
    do: gettext("These groups already have a pipe. Choose it to change what it does.")

  defp back_refusal,
    do:
      gettext(
        "This pipe would go back to an earlier group. A pipe back is a loop: add a loop with its cap."
      )

  defp pipe_rule(%{"from" => same, "to" => same} = item) when is_binary(same) do
    case item["max_visits"] do
      nil -> {:error, own_refusal()}
      cap -> loop_rule(cap, item)
    end
  end

  defp pipe_rule(%{"max_visits" => cap} = item) when is_integer(cap), do: loop_rule(cap, item)
  defp pipe_rule(item), do: label_rule(item)

  defp loop_rule(cap, item) do
    ceiling = Defaults.loop_ceiling()

    case cap do
      cap when cap < 2 or cap > ceiling ->
        {:error, MishkaAutomation.Workflow.Draft.loop_words(ceiling)}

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
      false -> {:error, gettext("At most {$max} characters.", max: max)}
    end
  end

  defp container?(document, id),
    do: Enum.any?(document.containers, &(Helpers.field(&1, :id) == id))

  @doc """
  The pipe a line dragged on the canvas from the group `from` to the group `to` makes. Forwards it
  is a plain pipe, and from one trigger's line into another's a pipe that joins another line (the
  first kind with `MishkaAutomation.PipeKind.meets?/1`), refused when its line already joins
  another or its group has other pipes onwards; a plain pipe is refused from a group a meet
  leaves. Back to a group the run has already passed (one `from` is reached from), it
  would be a loop, and every loop needs a cap the admin chooses, so the "Add a loop" form opens
  with the two groups filled in. A line to its own group, to or from a group inside a group, or
  between two groups a pipe already joins that way, is refused with the rule's sentence.
  """
  @impl true
  def new_edge(from, to, document, _ctx) do
    with :ok <- ends_rule(%{"from" => from, "to" => to}, document) do
      case joins(from, to, nil, document) do
        :own ->
          {:error, own_refusal()}

        :taken ->
          {:error, taken_refusal()}

        :back ->
          {:window, MishkaAutomationWeb.Builder.FormWindow.AddLoop}

        :forward ->
          forward_edge(from, to, document)
      end
    end
  end

  defp forward_edge(from, to, document) do
    case crosses?(lines(document), from, to) and
           Enum.find(Plugins.all(:pipe_kinds), &PipeKind.meets?/1) do
      kind when is_atom(kind) and kind not in [nil, false] ->
        meet_edge(kind, from, to, document)

      _inside ->
        pipe = path_edge(from, to, document)
        with :ok <- last_rule(pipe, nil, document), do: {:ok, pipe}
    end
  end

  @free ~w(blue purple teal pink ok no)

  # A line drawn out of a group is its Otherwise line, plain, while it has none; beside one it is
  # a condition line in the first colour no line out of the group has yet.
  defp path_edge(from, to, document) do
    siblings = Enum.filter(document.edges, &(Helpers.field(&1, :from) == from and not loop?(&1)))

    case Enum.any?(siblings, &(path_kind(&1) == "always" and is_nil(Helpers.field(&1, :on)))) do
      false ->
        %{"from" => from, "to" => to, "tone" => "plain", "data" => %{"kind" => "always"}}

      true ->
        used = Enum.map(siblings, &to_string(Helpers.field(&1, :tone)))
        tone = Enum.find(@free, "blue", &(&1 not in used))
        label = PipeKind.Condition.badge(%{}, %{})

        %{
          "from" => from,
          "to" => to,
          "tone" => tone,
          "label" => label,
          "data" => %{"kind" => "condition"}
        }
    end
  end

  defp meet_edge(kind, from, to, document) do
    key = Plugins.key(kind)

    pipe = %{
      "from" => from,
      "to" => to,
      "tone" => kind.info().tone,
      "label" =>
        kind.badge(%{"from" => from, "to" => to, "kind" => key}, %{
          meets?: true,
          target: group_name(document, to)
        }),
      "data" => %{"kind" => key}
    }

    with :ok <- meet_rule(pipe, nil, document), do: {:ok, pipe}
  end

  @doc """
  Whether `next` (each group's key to the keys its pipes go to) leads from the group `start` to
  the group `target`.
  """
  @spec leads_to?(%{optional(String.t()) => [String.t()]}, String.t(), String.t()) :: boolean()
  def leads_to?(next, start, target), do: reaches?(next, [start], target, %{})

  @doc """
  The groups of `document` a run passes before the group `id`, along its pipes onwards (loops
  left out), in the draft's order with those whose pipe enters `id` first: where a loop from `id`
  may go back to.
  """
  @spec earlier_groups(map(), String.t()) :: [String.t()]
  def earlier_groups(document, id) do
    onwards = Enum.reject(document.edges, &loop?/1)
    entering = for edge <- onwards, Helpers.field(edge, :to) == id, do: Helpers.field(edge, :from)

    before =
      onwards
      |> Enum.map(&{Helpers.field(&1, :to), Helpers.field(&1, :from)})
      |> Workflow.Definition.reach([id])
      |> MapSet.delete(id)

    document.containers
    |> Enum.map(&Helpers.field(&1, :id))
    |> Enum.filter(&MapSet.member?(before, &1))
    |> Enum.sort_by(&(&1 not in entering))
  end

  @doc """
  The groups a loop made on the line `id` ("Make it a loop" in its menu) may go back to, as `{id,
  name}`: the line's source group first, then every other group a run passes before the line's
  target (`earlier_groups/2`), each kept only when the editor's rules take a loop from the
  target back to it (`check/3`, with the builder's `ctx`). None on a line no longer there.
  """
  @spec loop_choices(map(), String.t(), map()) :: [{String.t(), String.t()}]
  def loop_choices(document, id, ctx) do
    case pipe_of(document, id) do
      %{"from" => from, "to" => to} when is_binary(from) and is_binary(to) ->
        for back <- Enum.uniq([from | earlier_groups(document, to)]),
            match?({:ok, _loop}, loop_op(document, to, back, ctx)),
            do: {back, group_name(document, back) || back}

      _gone ->
        []
    end
  end

  @doc """
  "Make it a loop" on the line `id`: one new loop pipe from the line's target group back to
  `back` (one of `loop_choices/3`; `nil` takes the first, the line's source group whenever a loop
  may go back there), with the "+ Loop" form's defaults (`MishkaAutomation.Builder.Edits.loop_defaults/0`:
  "Redo", at most 3 runs, no condition) and the same op the form makes
  (`MishkaAutomation.Builder.Edits.made/2`), checked by the editor's rules (`check/3`): the ops
  of one undo step, the History's words, the toast's sentence and the new pipe's `id` (given to
  its op, so the toast's Edit settings opens that pipe), or the sentence that says why not.
  """
  @spec loop_back(map(), String.t(), String.t() | nil, map()) ::
          {:ok, %{ops: [map()], label: String.t(), said: String.t(), id: String.t()}}
          | {:error, String.t()}
  def loop_back(document, id, back, ctx) do
    with {:ok, %{"to" => to}} <- found_pipe(document, id),
         {:ok, back} <- loop_target(loop_choices(document, id, ctx), back) do
      loop_op(document, to, back, ctx)
    end
  end

  defp loop_target([{first, _name} | _rest], nil), do: {:ok, first}

  defp loop_target(choices, back) when is_binary(back) do
    case List.keymember?(choices, back, 0) do
      true -> {:ok, back}
      false -> {:error, loop_refusal()}
    end
  end

  defp loop_target(_none, _back), do: {:error, loop_refusal()}

  defp loop_refusal,
    do: gettext("The editor's rules take no loop back from this line's group to that one.")

  defp loop_op(document, from, to, ctx) do
    defaults = MishkaAutomation.Builder.Edits.loop_defaults()

    id = Graph.Op.new_id("e")

    %{op: op} =
      MishkaAutomation.Builder.Edits.made(:add_loop, Map.merge(defaults, %{from: from, to: to}))

    op = put_in(op, ["item", "id"], id)

    with {:ok, built} <- Graph.Op.build(op),
         :ok <- check(built, document, ctx) do
      {:ok,
       %{
         ops: [op],
         id: id,
         label: gettext("Made it a loop"),
         said:
           gettext(
             "The loop \"{$name}\" was added: at most {$runs} runs, no condition. Edit settings changes them.",
             name: defaults.name,
             runs: defaults.rounds
           )
       }}
    end
  end

  defp reaches?(_next, [], _target, _seen), do: false
  defp reaches?(_next, [target | _rest], target, _seen), do: true

  defp reaches?(next, [id | rest], target, seen) when is_map_key(seen, id),
    do: reaches?(next, rest, target, seen)

  defp reaches?(next, [id | rest], target, seen),
    do: reaches?(next, Map.get(next, id, []) ++ rest, target, Map.put(seen, id, true))

  @impl true
  def new_node(%{locked: sentence}, _document, _ctx) when is_binary(sentence),
    do: {:error, sentence}

  def new_node(%{copy_of: from} = node, document, _ctx),
    do: node |> plain() |> Map.put("id", from) |> copy(document)

  def new_node(%{type: type} = entry, document, _ctx) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        settings = MishkaAutomation.StepType.seed(module)
        label = free_label(entry[:label] || type, document)
        step = %{"type" => type, "name" => label, "settings" => settings}

        {:ok,
         %{
           "id" => step_id(type, document),
           "type" => type,
           "label" => label,
           "line" => Library.line(step, answerers(document)),
           "icon" => Library.icon(type),
           "tone" => Library.tone(type),
           "data" => %{"settings" => settings, "retry" => %{}}
         }}

      :error ->
        {:error, unknown_type(type, Plugins.nearest(:step_types, type))}
    end
  end

  def new_node(%{start: true}, document, ctx), do: TriggerPart.add_start(document, ctx)
  def new_node(%{trigger: type}, document, ctx), do: TriggerPart.set(type, document, ctx)

  def new_node(_entry, _document, _ctx), do: {:error, gettext("This is not a step.")}

  defp unknown_type(type, nil), do: gettext("There is no step type {$type}.", type: type)

  defp unknown_type(type, near),
    do: gettext("There is no step type {$type}. Did you mean {$near}?", type: type, near: near)

  defp copy(%{"type" => type} = node, document) when is_binary(type) do
    case TriggerPart.trigger?(node) do
      true ->
        {:error,
         gettext(
           "A trigger is not copied. Press \"Add another start\" in the library's Triggers."
         )}

      false ->
        taken = taken_ids(document)

        label = plain("default", gettext_noop("{$name} copy"), name: node["label"] || node["id"])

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

    free_name(base, taken_ids(document))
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

  @doc """
  What the open builder follows: the site's runs, for the latest run over the canvas
  (`MishkaAutomationWeb.Builder.Live.topics/1`), and its own workflow's row
  (`"automation:workflow:<id>"`), so a draft saved outside its session shows the line
  "A newer draft was saved" with Reload (`overlay/3`), and the talk with the assistant about it
  (`MishkaAutomation.Topics.assistant/1`). The versions are the Versions tab's own table to follow.
  """
  @impl true
  def topics(%{id: id} = ctx) when is_binary(id),
    do: [~s(automation:workflow:#{id}) | Topics.assistant(id) ++ Live.topics(ctx)]

  def topics(ctx), do: Live.topics(ctx)

  @doc """
  The latest run drawn over the canvas (`MishkaAutomationWeb.Builder.Live.overlay/3`). The first
  `:opened` of a page (an overlay that has drawn no run yet) also says, as a toast, which groups
  the draft opened under another key (`renamed_groups/1`, kept in the session's `meta` on load).
  """
  @impl true
  def overlay(:opened, overlay, ctx) when not is_map_key(overlay, :run) do
    say_renamed(ctx)
    Live.overlay(:opened, overlay, ctx)
  end

  def overlay(
        %Phoenix.Socket.Broadcast{
          payload: %{data: %Workflow{id: id, draft_revision: revision} = workflow} = change
        } = message,
        overlay,
        %{id: id} = ctx
      ) do
    if not take_answerers(workflow, change, ctx), do: weigh(revision, ctx)
    take_run_limit(workflow, change, ctx)
    _forwarded = Live.overlay(message, overlay, ctx)

    next = overlay |> settings_of(workflow) |> staged(workflow, change)

    case switched?(workflow, change) do
      true -> {:ok, next, :audit}
      false -> followed(next, overlay)
    end
  end

  def overlay({:automation_newer_draft, revision}, overlay, _ctx),
    do: {:ok, overlay |> outside(revision) |> Map.put(:newer_draft, revision)}

  # The window the Audit's "Connect it" opened made its connection, so the finding is gone.
  def overlay({:form_saved, :create, %Connection{name: name}}, overlay, _ctx) do
    KindHost.close_window()
    KindHost.flash(:info, gettext("{$name} is connected.", name: to_string(name)))
    {:ok, overlay, :audit}
  end

  def overlay(message, overlay, ctx),
    do: Live.overlay(message, overlay, ctx)

  # The Publish button and the pill of every open page follow a publish, a roll back, an archive and
  # a restore made anywhere (a pause changes neither), and a draft that leaves the live version or
  # comes back to it. The message says whether one of them happened, so any other change reads
  # nothing; the versions' numbers are not in it, so the stage is read again, once and off the page.
  # The page that made the change reads its own.
  defp staged(overlay, workflow, change) do
    stands = {workflow.live_version_id, workflow.state == :archived}

    case stood(overlay, change) do
      %{stands: ^stands} = same ->
        drafted(same, workflow, change)

      moved ->
        if Map.get(change, :from) != self(), do: KindHost.refresh_stage()

        moved
        |> went_live(workflow)
        |> Map.merge(%{stands: stands, staged_revision: workflow.draft_revision})
    end
  end

  # Whether its Settings tab changed what a publish of the same draft would make: how it runs, or
  # what happens when a step fails.
  defp switched?(workflow, %{changeset: %{data: %Workflow{} = was}}) do
    held = &Map.take(&1, [:run_mode, :step_retries])
    held.(workflow) != held.(was)
  end

  defp switched?(_workflow, _change), do: false

  # Where the workflow stood when the page last read its stage: before the first message, what that
  # message's change began from.
  defp stood(%{stands: _stands} = overlay, _change), do: overlay

  defp stood(overlay, %{changeset: %{data: %Workflow{} = was}}),
    do:
      Map.merge(overlay, %{
        stands: {was.live_version_id, was.state == :archived},
        staged_revision: was.draft_revision
      })

  defp stood(overlay, _change), do: overlay

  # A publish and a roll back make the draft the live version: its mark is what a later draft is
  # compared with. An archive and a restore change neither.
  defp went_live(%{stands: {id, _archived?}} = overlay, %{live_version_id: id}), do: overlay

  defp went_live(overlay, workflow),
    do: Map.merge(overlay, %{live_mark: Publishing.mark(workflow), live?: true})

  # Of the drafts that are saved, the one that leaves the live version ("Publish v2") and the one
  # that comes back to it ("v1 is live") read the stage again, and none between: another page saved
  # it, or an agent or the assistant in the session of this one. A page opened after the publish
  # takes the first draft it hears change as the live one.
  defp drafted(%{stands: {nil, _archived?}} = overlay, _workflow, _change), do: overlay

  defp drafted(%{staged_revision: read} = overlay, %{draft_revision: read} = workflow, change) do
    case switched?(workflow, change) do
      true -> compared(overlay, workflow, change)
      false -> overlay
    end
  end

  defp drafted(overlay, workflow, change), do: compared(overlay, workflow, change)

  defp compared(overlay, workflow, change) do
    live_mark = overlay[:live_mark] || began(change)
    live? = Publishing.mark(workflow) == live_mark

    if live? == overlay[:live?] do
      overlay
    else
      KindHost.refresh_stage()

      Map.merge(overlay, %{
        live_mark: live_mark,
        live?: live?,
        staged_revision: workflow.draft_revision
      })
    end
  end

  defp began(%{changeset: %{data: %Workflow{} = was}}), do: Publishing.mark(was)
  defp began(_change), do: nil

  # A draft saved outside the session of the page that edits: the stage is read again for it.
  defp outside(%{stands: {nil, _archived?}} = overlay, _revision), do: overlay
  defp outside(%{staged_revision: read} = overlay, revision) when revision <= read, do: overlay

  defp outside(overlay, revision) do
    KindHost.refresh_stage()
    Map.put(overlay, :staged_revision, revision)
  end

  # What is written to the workflow at once, by another page of the builder or anywhere else, shows
  # here too: its name in the top bar, its level on the chip, who hears of failures in the
  # Workflow tab and who answers the cards of the steps that name nobody (the overlay's `name`, `level`,
  # `tell_owner` and `answerers`). The message carries the row, so nothing is read.
  defp settings_of(overlay, workflow) do
    if overlay[:name] != workflow.name, do: KindHost.retitle(workflow.name)

    overlay
    |> Map.merge(Map.take(workflow, [:name, :level, :tell_owner]))
    |> Map.put(:answerers, Answerers.of(workflow.draft || %{}))
  end

  defp followed(same, same), do: :ignore
  defp followed(next, _overlay), do: {:ok, next}

  # A DRAFT SAVED OUTSIDE THIS SESSION is one the session's stamp is behind once the save running
  # for the session, if any, is over (`MishkaCmsBuilder.EditorSession.Keeper.fetch/2`), so the
  # session's own save never reads as someone else's. That wait is a task's, never the page's: the
  # page answers `{:automation_newer_draft, revision}` when it comes. The message itself still goes
  # on to the page's tables (the Versions tab follows the workflow too).
  defp weigh(revision, %{token: token}) when is_integer(revision) and is_binary(token) do
    page = self()

    Task.Supervisor.start_child(MishkaCmsCore.Runtime.TaskSupervisor, fn ->
      case Keeper.fetch(token, DocumentSession) do
        {:ok, %{stamp: {held, _mark}}} when is_integer(held) and revision > held ->
          send(page, {:automation_newer_draft, revision})

        _same_or_gone ->
          :ok
      end
    end)
  end

  defp weigh(_revision, _ctx), do: :ok

  # WHO ANSWERS ITS CARDS, changed on the Settings tab, is a change of the draft the session of the page that
  # edits takes, as one undo step, with the draft's new stamp, so its next save goes on. It can only
  # when it stood at the draft that change began from and holds the people that one named; else its page
  # hears of a newer draft, as of any other. A page that only watches follows the one that edits.
  defp take_answerers(
         %{draft: %{} = draft, draft_revision: revision} = workflow,
         %{
           action: %{name: name},
           changeset: %{data: %Workflow{draft: %{} = was, draft_revision: read} = before}
         },
         %{token: token, id: id, actor: actor}
       )
       when name in [:update_settings, :master_update_settings] and revision > read and
              is_binary(token) do
    page = self()
    seconds = if workflow.max_run_seconds != before.max_run_seconds, do: workflow.max_run_seconds

    change = %{
      draft: draft,
      was: was,
      read: read,
      revision: revision,
      at: workflow.updated_at,
      problems: workflow.draft_problems,
      seconds: seconds
    }

    Task.Supervisor.start_child(MishkaCmsCore.Runtime.TaskSupervisor, fn ->
      with nil <- DocumentSession.locked(token, page),
           {:ok, %{stamp: {held, _marks}} = session} when held < revision <-
             Keeper.fetch(token, DocumentSession),
           :error <- answered(session, change, actor: actor, params: %{"id" => id}, page: page) do
        send(page, {:automation_newer_draft, revision})
      end
    end)

    true
  end

  defp take_answerers(_workflow, _change, _ctx), do: false

  defp answered(%{stamp: {read, marks}, token: token} = session, %{read: read} = change, opts) do
    label = gettext("Who answers its cards, set in Settings")

    with %{} = op <- answerers_op(session.document, change),
         ops = [op | List.wrap(change.seconds && run_limit_op(session, change.seconds))],
         {:ok, next} <- DocumentSession.apply_ops(token, ops, label, [catch_up: true] ++ opts),
         {:ok, next} <- followed_on(session, next, opts[:page]) do
      # Nothing is left to save when the session held only what was saved.
      as_of = if session.dirty? or tl(ops) != [], do: -1, else: next.revision
      problems = Audit.pinned(change.problems, next.document)
      stamped = %{stamp: {change.revision, marks}, saved_at: change.at, problems: problems}
      DocumentSession.mark_saved(token, as_of: as_of, saved: stamped)
    else
      _not_taken -> :error
    end
  end

  defp answered(_behind, _change, _opts), do: :error

  # The op puts the whole graph in place, so a change that landed since the session was read is brought
  # back, and the page is told of the newer draft instead.
  defp followed_on(%{revision: read}, %{revision: next} = session, _page) when next == read + 1,
    do: {:ok, session}

  defp followed_on(_read, %{token: token}, page) do
    DocumentSession.undo(token, page: page)
    :error
  end

  defp answerers_op(document, %{draft: draft, was: was}) do
    if Enum.sort(answerers(document)) == Enum.sort(Answerers.of(was)) do
      graph = Graph.dump(document)
      meta = graph.meta || %{}
      held = Answerers.put_people(meta["draft"] || %{}, Answerers.people(draft))
      %{"kind" => "replace", "graph" => %{graph | meta: Map.put(meta, "draft", held)}}
    end
  end

  # A run limit saved on the Settings tab is the one beside the trigger, so the session of the page
  # that edits takes it, as one undo step, unless the person has another one there not written yet. A
  # draft's save moves the revision, a setting's does not. A page that only watches follows the one
  # that edits.
  defp take_run_limit(
         %{draft_revision: revision, max_run_seconds: seconds},
         %{changeset: %{data: %Workflow{draft_revision: revision, max_run_seconds: was}}},
         %{token: token, id: id, actor: actor}
       )
       when seconds != was and is_binary(token) do
    page = self()

    Task.Supervisor.start_child(MishkaCmsCore.Runtime.TaskSupervisor, fn ->
      with nil <- DocumentSession.locked(token, page),
           {:ok, session} <-
             Keeper.fetch(token, DocumentSession),
           %{} = op <- run_limit_op(session, seconds) do
        DocumentSession.apply_ops(token, [op], gettext("Time limit for a run, set in Settings"),
          actor: actor,
          params: %{"id" => id},
          page: page
        )
      end
    end)
  end

  defp take_run_limit(_workflow, _change, _ctx), do: :ok

  defp run_limit_op(%{document: document, stamp: {_revision, {_memory, mark}}}, seconds) do
    with %{} = main <- Enum.find(document.nodes, &TriggerPart.main?(plain(&1))),
         held = TriggerPart.run_limit(main),
         true <- held != seconds and SaveDraft.run_limit_mark(held) == mark do
      %{
        "kind" => "set_data",
        "id" => Helpers.field(main, :id),
        "path" => ["max_run_seconds"],
        "value" => seconds
      }
    end
  end

  defp run_limit_op(_session, _seconds), do: nil

  defp say_renamed(%{token: token}) when is_binary(token) do
    with {:ok, session} <- DocumentSession.fetch(token),
         words when is_binary(words) <-
           renamed_words((session.meta || %{})[:renamed_groups] || []) do
      KindHost.flash(:info, words)
    end
  end

  defp say_renamed(_ctx), do: :ok

  @doc """
  A step put on a pipe A→B, from the library or out of a group, becomes its own group between
  the two: the pipe goes into the new group and keeps its id, its condition and its words, and a
  plain pipe goes on from the new group to B. The new group sits halfway between A and B and is
  named after the step. A loop's pipe is refused: a step for a loop goes into one of the loop's
  groups. A trigger, a trigger tile and "Add another start" are refused: a trigger begins its own
  start group.
  """
  @impl true
  def splice(entry_or_node, edge, document, ctx) do
    edge = plain(edge)

    cond do
      loop?(edge) ->
        {:error, gettext("Put the step in a group of the loop instead.")}

      match?(%{trigger: _}, entry_or_node) or match?(%{start: true}, entry_or_node) or
          (is_binary(entry_or_node) and trigger_node(document, entry_or_node) != nil) ->
        {:error, gettext("A trigger stays first in its start group. Choose a step to put here.")}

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
              "item" => %{
                "from" => key,
                "to" => edge["to"],
                "tone" => "plain",
                "data" => %{"kind" => "always"}
              }
            }
          ]

      {:ops, ops, gettext("Put \"{$step}\" on the pipe", step: step["label"] || key)}
    end
  end

  defp splice_step(id, document, _ctx) when is_binary(id) do
    case Enum.find(document.nodes, &(Helpers.field(&1, :id) == id)) do
      nil ->
        {:error, gettext("That is no longer on the canvas.")}

      node ->
        {:ok, [%{"kind" => "move_node", "id" => id}],
         %{"id" => id, "label" => Helpers.field(node, :label)}}
    end
  end

  defp splice_step(%{"id" => id, "type" => type} = node, _document, _ctx)
       when is_binary(id) and is_binary(type),
       do: {:ok, [%{"kind" => "add_node", "item" => node}], node}

  defp splice_step(entry, document, ctx) do
    with {:ok, node} <- new_node(entry, document, ctx) do
      {:ok, [%{"kind" => "add_node", "item" => node}], node}
    end
  end

  defp splice_key(step, document) do
    taken =
      MapSet.new(document.containers ++ document.nodes ++ document.edges, &Helpers.field(&1, :id))

    step["id"]
    |> to_string()
    |> String.slice(0, 16)
    |> Kernel.<>("_group")
    |> free_name(MapSet.put(taken, step["id"]))
  end

  defp between(document, from, to) do
    places =
      Map.new(
        document.containers,
        &{Helpers.field(&1, :id), {Helpers.field(&1, :x), Helpers.field(&1, :y)}}
      )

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

  defp list(map, key) do
    case Map.get(map, key) || Map.get(map, String.to_existing_atom(key)) do
      list when is_list(list) -> list
      _none -> []
    end
  end

  defp text(map, key), do: Value.string_keys(map)[key]

  defp stored(data), do: data |> plain() |> Shapes.to_data()

  defp plain(nil), do: %{}
  defp plain(%_{} = struct), do: struct |> Map.from_struct() |> Value.string_keys()
  defp plain(map) when is_map(map), do: Value.string_keys(map)
end
