# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.KnowledgeAudit do
  @moduledoc """
  Knowledge's findings in the workflow editor's Audit, added on `builder:audit:checks` by
  `MishkaAutomation.Hooks.KnowledgeAuditChecks` as another extension adds its own:

  | Rule | Level | Group | About |
  |---|---|---|---|
  | `knowledge_write` | error | Steps | a Keep a note step, or the workflow's "Knowledge it writes", names a memory the person may not keep notes in, or one of a linked system, which keeps no notes; a run fails that step with the same reason (`MishkaAutomation.StepType.KnowledgeSave`) |
  | `knowledge_notes` | warning | Steps | a step adds notes before it asks (`notes.on`) and the person may read none of the memories it would look in, so it is given none |
  | `knowledge_unread` | warning | Steps | the workflow names the memories its searches read, and a Keep a note step keeps its notes in one they do not read, so a later run's Search knowledge never finds them |

  The person is the editor's (`ctx.actor`) on the editor's site: the memories they may keep notes
  in (`MishkaAutomation.Builder.KnowledgeSetup.writable_choices/1`) and the names of the memories
  the draft names, two reads, and one more for the project's memory when a step keeps in it by
  default and the workflow names what it reads. A step that adds notes costs one read of the
  memories the person may read (`readable/1`). A draft with neither reads nothing.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.KnowledgeSetup
  alias MishkaAutomation.Knowledge.{StepMemories, Systems}
  alias MishkaAutomation.{KnowledgeMemory, Workflow}
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}

  @doc "The Knowledge findings of the workflow `document` for the editor's `ctx`, see the moduledoc."
  @spec findings(map(), map()) :: [map()]
  def findings(document, ctx) do
    draft = Document.to_draft(document)
    steps = List.wrap(draft["steps"])
    saves = Enum.filter(steps, &(&1["type"] == "knowledge.save"))
    knowledge = draft["knowledge"] || %{}
    writes = blank(knowledge["writes"])

    kept =
      checked({saves, writes, Document.site_of(ctx), ctx[:actor]}, steps, knowledge, ctx)

    steps
    |> Enum.filter(&match?(%{"settings" => %{"notes" => %{"on" => true}}}, &1))
    |> given(knowledge, %{site_id: Document.site_of(ctx), actor: ctx[:actor]})
    |> Enum.concat(kept)
    |> Enum.map(&Map.merge(&1, %{editors: [WorkflowKind.key()], priority: 200}))
  end

  # The steps that add notes and look in no memory the person may read.
  defp given([], _knowledge, _person), do: []

  defp given(steps, knowledge, %{site_id: site_id, actor: actor} = person)
       when is_binary(site_id) and is_map(actor) do
    may = person |> KnowledgeSetup.readable() |> Enum.map(& &1.id)

    for step <- steps, not looks?(step, knowledge, may), do: given_finding(step)
  end

  defp given(_steps, _knowledge, _no_person), do: []

  defp looks?(step, knowledge, may) do
    case StepMemories.reads(step["settings"]["notes"]["memory_ids"], knowledge["reads"]) do
      nil -> may != []
      named -> Enum.any?(named, &(&1 in may))
    end
  end

  defp given_finding(step),
    do: %{
      key: "knowledge-notes-#{step["id"]}",
      rule: "knowledge_notes",
      level: :warning,
      group: gettext("Steps"),
      node: step["id"],
      message: gettext("It reads notes before it asks, and there is no memory it may read"),
      detail:
        gettext(
          "A run reads what its person may read. You may read none of the memories this step looks in, so it would be given no note and no lesson."
        ),
      suggestion:
        gettext("Pick a memory you may read under Add notes and lessons, or turn the switch off."),
      fixes: []
    }

  defp checked({[], nil, _site_id, _actor}, _steps, _knowledge, _ctx), do: []

  defp checked({saves, _writes, site_id, actor}, steps, knowledge, ctx)
       when is_binary(site_id) and is_map(actor),
       do: found(saves, steps, knowledge, %{site_id: site_id, actor: actor, id: ctx[:id]})

  defp checked(_no_person, _steps, _knowledge, _ctx), do: []

  defp found(saves, steps, knowledge, ctx) do
    writes = blank(knowledge["writes"])
    named = Enum.map(saves, &blank(get_in(&1, ["settings", "memory_id"])))
    may = ctx |> KnowledgeSetup.writable_choices() |> MapSet.new(&elem(&1, 1))
    memories = memories(Enum.reject([writes | named], &is_nil/1), ctx.site_id)

    workflow_write(writes, may, memories) ++
      Enum.flat_map(saves, &step_write(&1, may, memories)) ++
      unread(saves, steps, knowledge, memories, Map.put(ctx, :may, may))
  end

  defp workflow_write(nil, _may, _memories), do: []

  defp workflow_write(id, may, memories) do
    case refused(id, may, memories) do
      nil -> []
      {name, why} -> [write_finding("knowledge-write-workflow", nil, name, why)]
    end
  end

  defp step_write(step, may, memories) do
    case blank(get_in(step, ["settings", "memory_id"])) do
      nil ->
        []

      id ->
        case refused(id, may, memories) do
          nil -> []
          {name, why} -> [write_finding("knowledge-write-#{step["id"]}", step["id"], name, why)]
        end
    end
  end

  # Why the person may not keep notes in the memory `id`, or nil when they may.
  defp refused(id, may, memories) do
    memory = Map.get(memories, id)

    cond do
      memory && Systems.linked?(memory.system) ->
        {memory.name, gettext("It reads its pages where they are, so it keeps no notes.")}

      MapSet.member?(may, id) ->
        nil

      memory ->
        {memory.name, gettext("You may not keep notes in it.")}

      true ->
        {gettext("a memory that is gone"), gettext("It is not on this site any more.")}
    end
  end

  defp write_finding(key, node, name, why),
    do:
      %{
        key: key,
        rule: "knowledge_write",
        level: :error,
        group: gettext("Steps"),
        message: gettext("Its notes cannot be kept in {$memory}", memory: name),
        detail: why,
        suggestion:
          gettext(
            "Pick a memory you may keep notes in under Keep it in, or Knowledge it writes on the Workflow tab."
          ),
        fixes: []
      }
      |> pinned(node)

  defp pinned(finding, nil), do: finding
  defp pinned(finding, node), do: Map.merge(finding, %{node: node, field: "memory_id"})

  # A search that reads only the memories the workflow names never finds a note kept elsewhere.
  defp unread(saves, steps, knowledge, memories, ctx) do
    reads = List.wrap(knowledge["reads"])
    searches? = Enum.any?(steps, &(&1["type"] == "knowledge.search"))

    case reads != [] and searches? and saves != [] do
      true ->
        project = lazy_project_memory(saves, knowledge, ctx)

        Enum.flat_map(saves, &unread_step(&1, knowledge, reads, project, memories, ctx))

      false ->
        []
    end
  end

  defp unread_step(step, knowledge, reads, project, memories, ctx) do
    target =
      StepMemories.writes(get_in(step, ["settings", "memory_id"]), knowledge["writes"]) ||
        project.()

    # A memory that takes no notes is its own error already.
    case is_binary(target) and target not in reads and
           is_nil(refused(target, ctx.may, memories)) do
      true -> [unread_finding(step, memory_name(target, memories, ctx.site_id))]
      false -> []
    end
  end

  defp unread_finding(step, name),
    do: %{
      key: "knowledge-unread-#{step["id"]}",
      rule: "knowledge_unread",
      level: :warning,
      group: gettext("Steps"),
      node: step["id"],
      message: gettext("Its searches never read {$memory}, where it keeps notes", memory: name),
      detail:
        gettext(
          "The workflow's searches read only the memories it names under Knowledge it reads, so a later run does not find the notes this step keeps."
        ),
      suggestion:
        gettext(
          "Add {$memory} to Knowledge it reads on the Workflow tab, or keep the notes in a memory it reads.",
          memory: name
        ),
      fixes: []
    }

  # The project's memory, read once and only when a step keeps its notes there by default.
  defp lazy_project_memory(saves, knowledge, ctx) do
    defaulted? =
      is_nil(blank(knowledge["writes"])) and
        Enum.any?(saves, &is_nil(blank(get_in(&1, ["settings", "memory_id"]))))

    case defaulted? do
      true ->
        id = project_memory(ctx)
        fn -> id end

      false ->
        fn -> nil end
    end
  end

  defp project_memory(%{id: workflow_id, site_id: site_id}) when is_binary(workflow_id) do
    with {:ok, %{project_id: project_id}} <-
           Workflow
           |> Ash.Query.filter(id == ^workflow_id)
           |> Ash.Query.select([:id, :project_id])
           |> Ash.read_one(tenant: site_id, authorize?: false),
         {:ok, %{id: id}} <-
           KnowledgeMemory
           |> Ash.Query.filter(origin == :project and project_id == ^project_id)
           |> Ash.Query.select([:id])
           |> Ash.read_one(tenant: site_id, authorize?: false) do
      id
    else
      _none -> nil
    end
  end

  defp project_memory(_ctx), do: nil

  defp memory_name(id, memories, site_id) do
    case Map.get(memories, id) || Map.get(memories(id, site_id), id) do
      %{name: name} -> name
      nil -> gettext("a memory that is gone")
    end
  end

  defp memories([], _site_id), do: %{}

  defp memories(ids, site_id) do
    KnowledgeMemory
    |> Ash.Query.filter(id in ^List.wrap(ids))
    |> Ash.Query.select([:id, :name, :system])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.id, &1})
  end

  defp blank(value) when value in [nil, ""], do: nil
  defp blank(value) when is_binary(value), do: value
  defp blank(_value), do: nil
end
