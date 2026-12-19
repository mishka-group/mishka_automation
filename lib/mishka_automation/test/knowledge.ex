# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Knowledge do
  @moduledoc """
  Knowledge's rows for a test of Automation, or of an extension that plugs into Knowledge: a
  memory, a note and a person who reads them. Each row goes through its resource's own action
  (`MishkaAutomation.Dev.Generator`), so its policies, the scope's ids and the
  `"knowledge:note:before_save"` plugins all run.

      import MishkaAutomation.Test.Knowledge

      reader = reader(site, project: project, role: :editor)
      memory = memory!(site, kind: :project, project_id: project.id, actor: admin)
      note = note!(memory, title: "Refunds", text: "Refunds within 14 days.", actor: reader)

  A row made with an `:actor` is made as that person makes it, their permissions checked; one with
  none is made as a seed makes it, unchecked (a note then needs an actor only for a personal one).
  """

  import MishkaCmsCore.Test.Factory, only: [create_user_with_permissions!: 2]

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

  defp call(opts, site_id) do
    opts
    |> Keyword.put_new(:tenant, site_id)
    |> Keyword.put_new(:authorize?, Keyword.has_key?(opts, :actor))
  end
end
