# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Lessons do
  @moduledoc """
  The approved lessons of a coding task (#422): what people said of earlier work, which its agent is told with the
  task, whatever agent it is and whether a runner started it or a person.

  Which ones, in which order and how many is `MishkaAutomation.Learning.LessonReach`'s, as for an AI step. Beside
  the lessons of its step, its workflow, its project and the site, a task on a repository is given those of that
  repository in that project, and no other task is.

    * `for_step/2` reads them when a Coding agent step makes its task, and again when a later round asks anew, for a
      step whose "Read approved lessons" is on. Each is kept as read by the run (`MishkaAutomation.KnowledgeRead`).
      The site switches it off for every step with "Add notes and lessons" in Settings, Step pipeline.
    * `by_hand/3` reads those of a task a person makes: of its project, its repository and the site, and only the
      ones this person may read.
    * `for_agent/1` is what `tasks.context` says of them.

  The task keeps which versions it was made with (`lessons` of `MishkaAutomation.CodingTask`: the note, its version and
  how far it reached), never their words: a version's words do not change. A lesson that was retired or taken
  back since, or reaches the task no more, is not sent any more.

  A lesson is information for its agent, never an order: `tasks.context` says so beside them, and each stands in a
  field of its own.
  """

  require Ash.Query

  import Ash.Expr, only: [expr: 1]

  alias MishkaAutomation.{CodingTask, Events, KnowledgeNoteVersion}
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Hooks.AddNotesAndLessons
  alias MishkaAutomation.Learning.{LessonReach, Lessons}
  alias MishkaAutomation.Settings.Pipeline

  @reaches Map.new(LessonReach.reaches(), &{Atom.to_string(&1), &1})
  @said %{
    step: "this step of its workflow",
    workflow: "this workflow",
    repository: "this repository",
    project: "this project",
    site: "the whole site"
  }

  @typedoc "Which version of a lesson a task keeps, and how far that lesson reached then."
  @type row :: %{note_id: String.t(), version: pos_integer(), reach: atom()}

  @doc """
  What a task keeps of the lessons it is made with.

      iex> rows([%{note_id: "n", version: 1, reach: :site, title: "Short", text: "Be short.", from: nil}])
      [%{note_id: "n", version: 1, reach: :site}]
  """
  @spec rows([LessonReach.lesson()]) :: [row()]
  def rows(lessons), do: Enum.map(lessons, &Map.take(&1, [:note_id, :version, :reach]))

  @doc "The versions `task` keeps. No query."
  @spec of(CodingTask.t()) :: [row()]
  def of(%{lessons: lessons}) do
    for %{"note_id" => id, "version" => version, "reach" => reach} <- lessons,
        do: %{note_id: id, version: version, reach: @reaches[reach]}
  end

  @doc """
  The lessons of the task a step makes or asks anew, `task` its project and its `repository_key`, `context` the step's:
  what was read and what the limit left out. Two queries, one for none, none when the site switched it off.
  """
  @spec for_step(
          %{
            :project_id => String.t(),
            :repository_key => String.t() | nil,
            optional(atom()) => term()
          },
          map()
        ) :: LessonReach.found() | nil
  def for_step(task, %{site_id: site_id} = context) do
    if Pipeline.on?(Events.step_before_run(), AddNotesAndLessons, site_id) do
      found =
        %{
          site_id: site_id,
          project_id: task.project_id,
          workflow_id: context[:trial] || Origin.from(context.origin).workflow_id,
          step_id: context.step_id,
          repository: task.repository_key
        }
        |> LessonReach.in_reach(authorize?: false)

      LessonReach.keep_reads(found.read, %{
        site_id: site_id,
        run_id: context.run_id,
        step_id: context.step_id,
        by_id: context[:actor] && context.actor.id
      })

      found
    end
  end

  @doc """
  The lessons of a task `actor` makes at `place` (its site, project and `repository_key`), `[]` for one whose role opens
  no lessons. `context` is that of the call, which says where it comes from. One query.
  """
  @spec by_hand(LessonReach.place(), map() | nil, map()) :: [row()]
  def by_hand(place, actor, context) do
    case Lessons.may_read?(actor, context) do
      true ->
        place
        |> LessonReach.in_reach(actor: actor, context: context)
        |> Map.fetch!(:read)
        |> rows()

      false ->
        []
    end
  end

  @doc """
  The lessons of `task` as its agent reads them, `[]` for none: the `id` of each, its `version`, its `reach` and what
  it `says`. One query, none for a task without lessons.
  """
  @spec for_agent(CodingTask.t()) :: [map()]
  def for_agent(task) do
    for {row, lesson} <- read(task),
        lesson.state == :fresh and reaches?(lesson, task),
        do: %{
          id: row.note_id,
          version: row.version,
          reach: @said[lesson.scope],
          says: lesson.text
        }
  end

  @doc """
  The lessons of `task` for its page, each with the words of the version it was given and whether its agent still
  gets it (`sent?`). Those whose note is gone are left out. One query, none for a task without lessons.
  """
  @spec shown(CodingTask.t(), map() | nil) :: [map()]
  def shown(task, actor) do
    case Lessons.may_read?(actor) do
      true ->
        for {row, lesson} <- read(task, actor: actor),
            do:
              Map.merge(row, %{
                text: lesson.text,
                sent?: lesson.state == :fresh and reaches?(lesson, task)
              })

      false ->
        []
    end
  end

  defp read(task, opts \\ [authorize?: false])
  defp read(%{lessons: []}, _opts), do: []

  defp read(%{site_id: site_id} = task, opts) do
    kept = of(task)
    ids = Enum.map(kept, & &1.note_id)
    numbers = kept |> Enum.map(& &1.version) |> Enum.uniq()

    read =
      KnowledgeNoteVersion
      |> Ash.Query.filter(note_id in ^ids and number in ^numbers and note.kind == :lesson)
      |> Ash.Query.select([:id, :note_id, :number, :text])
      |> Ash.Query.calculate(:state, :atom, expr(note.state))
      |> Ash.Query.calculate(:scope, :atom, expr(note.scope))
      |> Ash.Query.calculate(:project_id, :uuid, expr(note.project_id))
      |> Ash.Query.calculate(:repository, :string, expr(note.about_repository))
      |> Ash.Query.calculate(:step_id, :string, expr(note.step_id))
      |> Ash.read!([tenant: site_id] ++ opts)
      |> Map.new(&{{&1.note_id, &1.number}, Map.put(&1.calculations, :text, &1.text)})

    for row <- kept, lesson = read[{row.note_id, row.version}], do: {row, lesson}
  end

  # Approved for another place since, it may be another task's.
  defp reaches?(%{scope: :site}, _task), do: true
  defp reaches?(%{project_id: other}, %{project_id: id}) when other != id, do: false

  defp reaches?(%{scope: :repository, repository: key}, task),
    do: is_binary(key) and key == task.repository_key

  defp reaches?(%{scope: :step} = lesson, task), do: lesson.step_id == task.step_id
  defp reaches?(_workflow_or_project, _task), do: true
end
