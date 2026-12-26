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
  | `knowledge_waits` | note | Steps | the memory a step keeps its note or its answer in makes a workflow's note wait for a person (`bot_notes_wait`), so search does not find it until somebody shares it; it says where to turn that off, and holds nothing |
  | `knowledge_unread` | warning | Steps | the workflow names the memories its searches read, and a Keep a note step keeps its notes in one they do not read, so a later run's Search knowledge never finds them |

  The person is the editor's (`ctx.actor`) on the editor's site: the memories they may keep notes
  in (`MishkaAutomation.Builder.KnowledgeSetup.writable_choices/1`), and the memories the draft names
  with the site's and the project's own, which a step keeps in by default: two reads. A step that adds notes costs one read of the
  memories the person may read (`readable/1`). A draft with neither reads nothing.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  import Ash.Expr, only: [expr: 1]

  alias MishkaAutomation.Builder.KnowledgeSetup
  alias MishkaAutomation.Knowledge.{StepMemories, Systems}
  alias MishkaAutomation.KnowledgeMemory
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}

  @doc "The Knowledge findings of the workflow `document` for the editor's `ctx`, see the moduledoc."
  @spec findings(map(), map()) :: [map()]
  def findings(document, ctx) do
    draft = Document.to_draft(document)
    steps = List.wrap(draft["steps"])
    saves = Enum.filter(steps, &(&1["type"] == "knowledge.save"))
    answers = Enum.filter(steps, &match?(%{"settings" => %{"keep" => %{"on" => true}}}, &1))
    knowledge = draft["knowledge"] || %{}
    writes = blank(knowledge["writes"])

    kept =
      checked(
        {saves, answers, writes, Document.site_of(ctx), ctx[:actor]},
        steps,
        knowledge,
        ctx
      )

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
          "A run reads what its person may read. You may read none of the memories this step looks in, so it would be given no note."
        ),
      suggestion: gettext("Pick a memory you may read under Add notes, or turn the switch off."),
      fixes: []
    }

  defp checked({[], [], nil, _site_id, _actor}, _steps, _knowledge, _ctx), do: []

  defp checked({saves, answers, _writes, site_id, actor}, steps, knowledge, ctx)
       when is_binary(site_id) and is_map(actor),
       do:
         found({saves, answers}, steps, knowledge, %{
           site_id: site_id,
           actor: actor,
           id: ctx[:id]
         })

  defp checked(_no_person, _steps, _knowledge, _ctx), do: []

  defp found({saves, answers}, steps, knowledge, ctx) do
    writes = blank(knowledge["writes"])
    named = Enum.map(saves, &blank(get_in(&1, ["settings", "memory_id"])))
    may = ctx |> KnowledgeSetup.writable_choices() |> MapSet.new(&elem(&1, 1))
    memories = memories(Enum.reject([writes | named], &is_nil/1), ctx)
    ctx = Map.put(ctx, :may, may)

    workflow_write(writes, may, memories) ++
      Enum.flat_map(saves, &step_write(&1, may, memories)) ++
      unread(saves, steps, knowledge, memories, ctx) ++
      Enum.flat_map(saves ++ answers, &waits(&1, knowledge, memories, ctx))
  end

  # The memory a step keeps its note in: its own, the workflow's, else the site's for a note of the
  # whole site and the project's for any other.
  defp keeps_in(step, knowledge, memories) do
    settings = step["settings"] || %{}
    own = if settings["scope"] == "site", do: :site, else: :project
    named = blank(if(step["type"] == "knowledge.save", do: settings["memory_id"]))

    case StepMemories.writes(named, knowledge["writes"]) do
      nil -> memories |> Map.values() |> Enum.find(&(own?(&1) and &1.origin == own))
      id -> memories[id]
    end
  end

  defp own?(%{origin: :site}), do: true
  defp own?(memory), do: memory.calculations.own

  # A memory that takes no notes is its own error already.
  defp waits(step, knowledge, memories, ctx) do
    with %{bot_notes_wait: true} = memory <- keeps_in(step, knowledge, memories),
         nil <- refused(memory.id, ctx.may, memories) do
      [waits_finding(step, memory.name)]
    else
      _at_once_or_refused -> []
    end
  end

  defp waits_finding(step, name) do
    finding = %{
      key: "knowledge-waits-#{step["id"]}",
      rule: "knowledge_waits",
      level: :note,
      group: gettext("Steps"),
      message: gettext("What it keeps in {$memory} waits for a person first", memory: name),
      detail:
        gettext(
          "Each note a run keeps there becomes a card in Decisions. Until somebody shares it, no search finds it, a later run's neither."
        ),
      suggestion:
        gettext(
          "That is the safe way. To let its notes in at once, edit {$memory} on the Knowledge page and turn off \"A note from a bot waits for a person\".",
          memory: name
        ),
      fixes: []
    }

    case step["type"] do
      "knowledge.save" -> pinned(finding, step["id"])
      _keeps_its_answer -> Map.put(finding, :node, step["id"])
    end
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
        Enum.flat_map(saves, &unread_step(&1, knowledge, reads, memories, ctx))

      false ->
        []
    end
  end

  defp unread_step(step, knowledge, reads, memories, ctx) do
    with %{id: id, name: name} <- keeps_in(step, knowledge, memories),
         true <- id not in reads,
         nil <- refused(id, ctx.may, memories) do
      [unread_finding(step, name)]
    else
      _read_or_refused -> []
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

  # The memories named, with the site's own and the workflow's project's: one read.
  defp memories(ids, %{site_id: site_id, id: workflow_id}) do
    KnowledgeMemory
    |> Ash.Query.select([:id, :name, :system, :origin, :bot_notes_wait])
    |> Ash.Query.calculate(
      :own,
      :boolean,
      expr(origin == :project and exists(project.workflows, id == ^workflow_id))
    )
    |> Ash.Query.filter(
      id in ^ids or origin == :site or
        (origin == :project and exists(project.workflows, id == ^workflow_id))
    )
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.id, &1})
  end

  defp blank(value) when value in [nil, ""], do: nil
  defp blank(value) when is_binary(value), do: value
  defp blank(_value), do: nil
end
