# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.KnowledgeMemoryCards do
  @moduledoc """
  The read of Knowledge's Memories cards (`MishkaAutomation.KnowledgeMemory :cards`): the Site
  memory first, then the projects' memories, the made ones and the person's own, each by name;
  each with its notes (or, for a linked system's, its pages) counted and, for a project's, its project's name, its people counted and
  the first three of them by name, in the same read (one query for the memories with their
  counts, one for the projects with theirs, one for the people).
  """

  use Ash.Resource.Preparation

  @people 3

  @impl true
  def prepare(query, _opts, _context) do
    members =
      MishkaAutomation.ProjectMember
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.Query.limit(@people)
      |> Ash.Query.load(:user_text)

    query
    |> Ash.Query.load([
      :notes_count,
      :pages_count,
      :owner_text,
      project: [:name, :slug, :member_count, members: members]
    ])
    |> Ash.Query.sort(shelf: :asc, name: :asc)
  end
end
