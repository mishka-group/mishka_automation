# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NoteScope do
  @moduledoc """
  Who a note is for inside its memory (`MishkaAutomation.KnowledgeNote`'s `scope`), and the ids
  each scope names. Pure: `MishkaAutomation.Resources.Changes.KnowledgeNoteSave` asks it, and
  fills what a scope's ids imply (a run's workflow, a workflow's project) from the rows.

  | Scope | Names | Read by, inside the memory |
  |---|---|---|
  | `:site` | nothing | everyone who reads the memory |
  | `:project` | `project_id` | the project's people |
  | `:repository` | `project_id`, and the repository the lesson is about (`about_repository`) | the project's people |
  | `:workflow` | `workflow_id` | the people of the workflow's project |
  | `:run` | `run_id` | the people of the run's project |
  | `:step` | `run_id`, `step_id` | the people of the run's project |
  | `:personal` | its owner, the writer | its owner alone |

  A note of `:repository` is a lesson that came from work on that repository: a coding task of its
  project on it is given it (`MishkaAutomation.Learning.LessonReach`), and nothing else reads it.

  The memory narrows it: a personal memory holds only personal notes, and a project's memory
  only notes of its own project (a note of the site there is read by the project's people).
  """

  @scopes [:site, :project, :repository, :workflow, :run, :step, :personal]
  @ids [:project_id, :workflow_id, :run_id, :step_id]

  @doc "Every scope, widest first."
  @spec scopes() :: [atom()]
  def scopes, do: @scopes

  @doc """
  The ids a note of `scope` must be given.

      iex> MishkaAutomation.Knowledge.NoteScope.needs(:step)
      [:run_id, :step_id]
      iex> MishkaAutomation.Knowledge.NoteScope.needs(:site)
      []
  """
  @spec needs(atom()) :: [atom()]
  def needs(:project), do: [:project_id]
  def needs(:repository), do: [:project_id, :about_repository]
  def needs(:workflow), do: [:workflow_id]
  def needs(:run), do: [:run_id]
  def needs(:step), do: [:run_id, :step_id]
  def needs(scope) when scope in [:site, :personal], do: []

  @doc """
  The ids a note of `scope` keeps; the others are cleared, so a note never carries an id its
  scope does not read by. A project id comes with every scope under a project.

      iex> MishkaAutomation.Knowledge.NoteScope.keeps(:run)
      [:project_id, :workflow_id, :run_id]
      iex> MishkaAutomation.Knowledge.NoteScope.keeps(:personal)
      []
  """
  @spec keeps(atom()) :: [atom()]
  def keeps(scope) when scope in [:project, :repository], do: [:project_id]
  def keeps(:workflow), do: [:project_id, :workflow_id]
  def keeps(:run), do: [:project_id, :workflow_id, :run_id]
  def keeps(:step), do: @ids
  def keeps(scope) when scope in [:site, :personal], do: []

  @doc "Every id a scope may name."
  @spec ids() :: [atom()]
  def ids, do: @ids

  @doc """
  Whether a note of `scope` may live in a memory of `kind`: a personal memory holds only
  personal notes; a shared or a project's memory holds any, a personal one read by its owner
  alone.

      iex> MishkaAutomation.Knowledge.NoteScope.fits?(:personal, :shared)
      true
      iex> MishkaAutomation.Knowledge.NoteScope.fits?(:project, :personal)
      false
  """
  @spec fits?(atom(), atom()) :: boolean()
  def fits?(scope, :personal), do: scope == :personal
  def fits?(_scope, _kind), do: true

  @doc """
  The number of the version an edit writes: one after the note's current one.

      iex> MishkaAutomation.Knowledge.NoteScope.next_version(nil)
      1
      iex> MishkaAutomation.Knowledge.NoteScope.next_version(3)
      4
  """
  @spec next_version(pos_integer() | nil) :: pos_integer()
  def next_version(nil), do: 1
  def next_version(number), do: number + 1
end
