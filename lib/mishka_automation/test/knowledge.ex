# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Knowledge do
  @moduledoc """
  Knowledge's rows for a test of Automation, or of an extension that plugs into Knowledge: a
  memory, a note, a person who reads them, and the index job run at once (`index!/1`). Each row goes through its resource's own action
  (`MishkaAutomation.Dev.Generator`), so its policies, the scope's ids and the
  `"knowledge:note:before_save"` plugins all run.

      import MishkaAutomation.Test.Knowledge

      reader = reader(site, project: project, role: :editor)
      memory = memory!(site, kind: :project, project_id: project.id, actor: admin)
      note = note!(memory, title: "Refunds", text: "Refunds within 14 days.", actor: reader)
      index!(site)
      [piece] = pieces(note)

  A row made with an `:actor` is made as that person makes it, their permissions checked; one with
  none is made as a seed makes it, unchecked (a note then needs an actor only for a personal one).
  """

  import MishkaCmsCore.Test.Factory, only: [create_user_with_permissions!: 2]
  require Ash.Query

  alias MishkaAutomation.Dev.Generator

  @doc """
  A memory of `site`, made by an admin (`MishkaAutomation.KnowledgeMemory :create`): shared with
  the site unless `kind: :project` and a `project_id` are given. `opts` are the action's input
  and `:actor`, `:authorize?`.
  """
  @spec memory!(map(), keyword()) :: Ash.Resource.Record.t()
  def memory!(site, opts \\ []) do
    opts
    |> call(site.id)
    |> Generator.knowledge_memory()
    |> Generator.generate()
  end

  @doc """
  A note kept in `memory` with its first version (`MishkaAutomation.KnowledgeNote :add`). `opts`
  are the action's input (`text`, `title`, `scope` and its ids…) and `:actor`, `:authorize?`. A
  memory of `nil` with `scope: :personal` keeps it in the actor's notebook.
  """
  @spec note!(map() | nil, keyword()) :: Ash.Resource.Record.t()
  def note!(memory, opts \\ [])

  def note!(nil, opts) do
    actor = Keyword.fetch!(opts, :actor)

    opts
    |> Keyword.put_new(:scope, :personal)
    |> call(actor.site_id)
    |> Generator.knowledge_note()
    |> Generator.generate()
  end

  def note!(memory, opts) do
    opts
    |> Keyword.put(:memory_id, memory.id)
    |> call(memory.site_id)
    |> Generator.knowledge_note()
    |> Generator.generate()
  end

  @doc """
  A person of `site` who reads Knowledge: holding `permissions` (`admin:dashboard:automation:knowledge`
  unless named) and, when a `:project` is given, a `:role` in it (`:viewer` unless named).
  """
  @spec reader(map(), keyword()) :: Ash.Resource.Record.t()
  def reader(site, opts \\ []) do
    user =
      opts
      |> Keyword.get(:permissions, ["admin:dashboard:automation:knowledge"])
      |> create_user_with_permissions!(site_id: site.id)

    case Keyword.get(opts, :project) do
      nil ->
        user

      project ->
        [project_id: project.id, user_id: user.id, role: Keyword.get(opts, :role, :viewer)]
        |> Keyword.merge(tenant: site.id, authorize?: false)
        |> Generator.project_member()
        |> Generator.generate()

        user
    end
  end

  @doc """
  Runs every waiting `:index` job (`MishkaAutomation.Knowledge.Index`) of the test, now: those a
  saved note queued and any stale item's. `site_or_item` names what the test waits for (a site,
  an item or a note) and is not a filter: a test's database holds only its own rows. A job that
  raises fails the test. Answers the jobs' counts (`AshOban.Test.schedule_and_run_triggers/2`).
  """
  @spec index!(map()) :: map()
  def index!(_site_or_item) do
    AshOban.Test.schedule_and_run_triggers({MishkaAutomation.KnowledgeItem, :index},
      queue: :knowledge_index,
      with_safety: false
    )
  end

  @doc "The item of `note`, read as the system: `nil` before its first save that made it fresh."
  @spec item(map()) :: Ash.Resource.Record.t() | nil
  def item(note) do
    MishkaAutomation.KnowledgeItem
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
  end

  @doc "The pieces of `note` (or of an item), in their order, read as the system."
  @spec pieces(map()) :: [Ash.Resource.Record.t()]
  def pieces(%MishkaAutomation.KnowledgeItem{} = item) do
    MishkaAutomation.KnowledgePiece
    |> Ash.Query.filter(item_id == ^item.id)
    |> Ash.Query.sort(place: :asc)
    |> Ash.read!(tenant: item.site_id, authorize?: false)
  end

  def pieces(note) do
    MishkaAutomation.KnowledgePiece
    |> Ash.Query.filter(item.note_id == ^note.id)
    |> Ash.Query.sort(place: :asc)
    |> Ash.read!(tenant: note.site_id, authorize?: false)
  end

  defp call(opts, site_id) do
    opts
    |> Keyword.put_new(:tenant, site_id)
    |> Keyword.put_new(:authorize?, Keyword.has_key?(opts, :actor))
  end
end
