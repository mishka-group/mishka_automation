# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.LessonReach do
  @moduledoc """
  The approved lessons that reach one place, as whoever works there reads them (#422): the one read behind an
  AI step (`MishkaAutomation.Knowledge.StepNotes`), a coding task (`MishkaAutomation.Coding.Tasks.Lessons`),
  the fingerprint of a result (`MishkaAutomation.AI.Evals.Fingerprint`) and whoever asks what is read now.

  ## Which

  A lesson is a note of the kind `lesson` that a person approved (`fresh`). It reaches the step it was said of, its
  workflow, a repository (the coding tasks of its project on it), its project or the whole site. A place names
  what it is in, and a part it does not name is no reach of it: a step that works on no repository reads no
  repository's lesson.

  ## In which order, and how many

    1. The narrowest reach first: step, workflow, repository, project, site. In one reach the one approved last.
    2. The plugins of `"automation:lessons:pick"` (`MishkaAutomation.Events.lessons_pick/0`) may drop and reorder
       them. What one adds or rewrites is ignored, and one that raises changes nothing.
    3. Twenty at most, and no more letters than the site's limit "Letters of lessons a step reads"
       (`MishkaAutomation.Settings.SiteLimits.lesson_letters/1`). One that does not fit is left out, and a shorter
       one after it is still read.

  ## Queries

  One read, of the hundred nearest at most, whatever is asked; none for no place.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Ash.Sort

  import Ash.Expr, only: [expr: 1]

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.{Events, KnowledgeNoteVersion, KnowledgeRead}
  alias MishkaAutomation.Settings.SiteLimits

  @most 20
  @looked_at 100
  @reaches [:step, :workflow, :repository, :project, :site]
  @named 3

  @typedoc "Where somebody works: its site, and what of it there is. `repository` is its key among those of every code host (`MishkaAutomation.Coding.Repositories.key/3`); `memory_ids` keeps it to those memories."
  @type place :: %{
          required(:site_id) => String.t(),
          optional(:project_id) => String.t() | nil,
          optional(:workflow_id) => String.t() | nil,
          optional(:step_id) => String.t() | nil,
          optional(:repository) => String.t() | nil,
          optional(:memory_ids) => [String.t()] | nil
        }

  @typedoc "A lesson as it is read; `version` is nil for one a trial has with no note behind it."
  @type lesson :: %{
          note_id: String.t() | nil,
          version: pos_integer() | nil,
          reach: atom(),
          title: String.t() | nil,
          text: String.t(),
          from: String.t() | nil
        }

  @typedoc "What is read of a place, in its order, what was left out, and the two limits."
  @type found :: %{
          read: [lesson()],
          left: [lesson()],
          limit: %{lessons: pos_integer(), letters: pos_integer()}
        }

  @doc "How many lessons are read at most."
  @spec most() :: pos_integer()
  def most, do: @most

  @doc """
  The lessons of `place` and the ones the limit left out (see the moduledoc). One query.

    * `actor`: what this person may read, with the `context` of their call; or `authorize?: false`, as the
      system reads;
    * `first`: lessons nobody approved yet that a trial reads before the others, in the same limit.
  """
  @spec in_reach(place(), keyword()) :: found()
  def in_reach(place, opts \\ []), do: [place] |> in_reach_of(opts) |> hd()

  @doc """
  `in_reach/2` of each of `places`, in their order: places of one workflow, which differ in their step and their
  repository alone. One query for them all.
  """
  @spec in_reach_of([place()], keyword()) :: [found()]
  def in_reach_of([], _opts), do: []

  def in_reach_of([%{site_id: site_id} | _more] = places, opts) do
    limit = %{lessons: @most, letters: SiteLimits.lesson_letters(site_id)}
    first = opts[:first] || []
    found = read(places, opts)

    for place <- places do
      found
      |> Enum.filter(&reaches?(&1, place))
      |> Enum.map(&Map.drop(&1, [:step_id, :repository]))
      |> Enum.reject(&Enum.any?(first, fn tried -> tried.note_id == &1.note_id end))
      |> picked(place, limit)
      |> then(&cut(first ++ &1, limit))
    end
  end

  defp read([%{memory_ids: []} | _none], _opts), do: []

  # The version is read, not the note, so the words come with it in one read.
  defp read([place | _more] = places, opts) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(
      number == note.version_number and note.kind == :lesson and note.state == :fresh
    )
    |> Ash.Query.filter(^reaching(places))
    |> in_memories(place[:memory_ids])
    |> Ash.Query.select([:id, :note_id, :number, :text])
    |> Ash.Query.calculate(:title, :string, expr(note.title))
    |> Ash.Query.calculate(:from, :string, expr(note.source))
    |> Ash.Query.calculate(:scope, :atom, expr(note.scope))
    |> Ash.Query.calculate(:step_id, :string, expr(note.step_id))
    |> Ash.Query.calculate(:repository, :string, expr(note.about_repository))
    |> Ash.Query.sort([
      {Ash.Sort.expr_sort(^nearest(), :integer), :asc},
      {Ash.Sort.expr_sort(note.active_since, :utc_datetime_usec), :desc_nils_last},
      {:note_id, :desc}
    ])
    |> Ash.Query.limit(@looked_at * length(places))
    |> Ash.read!([tenant: place.site_id] ++ reader(opts))
    |> Enum.map(&lesson/1)
  end

  # A call that names neither reads as nobody, so a forgotten person never reads as the system.
  defp reader(opts) do
    case opts[:authorize?] do
      false -> [authorize?: false]
      _asked -> [actor: opts[:actor], context: opts[:context] || %{}]
    end
  end

  defp in_memories(query, nil), do: query
  defp in_memories(query, ids), do: Ash.Query.filter(query, note.memory_id in ^ids)

  defp reaching([place | _more] = places) do
    work = of_work(List.wrap(place[:workflow_id]), named(places, :step_id))
    project = of_project(List.wrap(place[:project_id]), named(places, :repository))
    expr(note.scope == :site or ^work or ^project)
  end

  defp of_work(workflow, steps) do
    expr(
      (note.scope == :workflow and note.workflow_id in ^workflow) or
        (note.scope == :step and is_nil(note.run_id) and note.workflow_id in ^workflow and
           note.step_id in ^steps)
    )
  end

  defp of_project(project, repositories) do
    expr(
      note.project_id in ^project and
        (note.scope == :project or
           (note.scope == :repository and note.about_repository in ^repositories))
    )
  end

  defp named(places, part),
    do: for(place <- places, name = place[part], name != "", uniq: true, do: name)

  defp nearest do
    expr(
      cond do
        note.scope == :step -> 0
        note.scope == :workflow -> 1
        note.scope == :repository -> 2
        note.scope == :project -> 3
        true -> 4
      end
    )
  end

  # The read answers the steps and the repositories of every place.
  defp reaches?(%{reach: :step} = lesson, place), do: lesson.step_id == place[:step_id]

  defp reaches?(%{reach: :repository} = lesson, place),
    do: lesson.repository == place[:repository]

  defp reaches?(_lesson, _place), do: true

  defp lesson(%{calculations: about} = version),
    do: %{
      note_id: version.note_id,
      version: version.number,
      reach: about.scope,
      title: about.title,
      text: version.text,
      from: about.from,
      step_id: about.step_id,
      repository: about.repository
    }

  defp picked([], _place, _limit), do: []

  defp picked(lessons, place, limit) do
    told = %{
      site_id: place.site_id,
      place: Map.new([:project_id, :workflow_id, :step_id, :repository], &{&1, place[&1]}),
      lessons: lessons,
      limit: limit
    }

    case Hooks.call(Events.lessons_pick(), told, place.site_id) do
      %{lessons: kept} when is_list(kept) -> ours(kept, lessons)
      _raised_or_cannot_run -> lessons
    end
  end

  # Whatever a plugin answers, a lesson is one that was read, in its own words, and once.
  defp ours(kept, lessons) do
    by_id = Map.new(lessons, &{&1.note_id, &1})

    for(%{note_id: id} <- kept, lesson = by_id[id], do: lesson) |> Enum.uniq_by(& &1.note_id)
  end

  defp cut(lessons, limit) do
    {read, left, _letters} =
      Enum.reduce(lessons, {[], [], limit.letters}, fn lesson, {read, left, letters} ->
        long = String.length(lesson.text)

        case length(read) < limit.lessons and long <= letters do
          true -> {[lesson | read], left, letters - long}
          false -> {read, [lesson | left], letters}
        end
      end)

    %{read: Enum.reverse(read), left: Enum.reverse(left), limit: limit}
  end

  @doc """
  Keeps that the step `step_id` of the run `run_id` of `who` read `lessons`, for "Used by runs" of each
  (`MishkaAutomation.KnowledgeRead`). One insert; none for no lesson and for no run.
  """
  @spec keep_reads([lesson()], map()) :: :ok
  def keep_reads([], _who), do: :ok
  def keep_reads(_lessons, %{run_id: nil}), do: :ok

  def keep_reads(lessons, %{site_id: site_id} = who) do
    %Ash.BulkResult{status: :success} =
      lessons
      |> Enum.map(
        &%{
          run_id: who.run_id,
          step_id: who.step_id,
          note_id: &1.note_id,
          version_number: &1.version,
          title: &1.title,
          scope: &1.reach,
          by_id: who.by_id
        }
      )
      |> Ash.bulk_create(KnowledgeRead, :keep,
        tenant: site_id,
        authorize?: false,
        return_errors?: true
      )

    :ok
  end

  ## Words

  @doc """
  What was left out, for a step's log: how many lessons were read, how many were not, the limit, and the names of
  the first three that were not. Nil when nothing was.
  """
  @spec left_out(found()) :: String.t() | nil
  def left_out(%{left: []}), do: nil

  def left_out(%{read: read, left: left, limit: limit}) do
    said = [read: length(read), left: length(left)]

    [limited(read, limit, said), names(left)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp limited(read, %{lessons: most}, said) when length(read) == most,
    do:
      gettext(
        "{$read :number} lessons read, {$left :number} left out: a step reads {$most} at most.",
        read: said[:read],
        left: said[:left],
        most: most
      )

  defp limited(_read, %{letters: letters}, said),
    do:
      gettext(
        ".input {$read :number}\n.match $read\none {{1 lesson read, {$left :number} left out: the limit is {$letters :number} letters.}}\n* {{{$read} lessons read, {$left :number} left out: the limit is {$letters :number} letters.}}",
        read: said[:read],
        left: said[:left],
        letters: letters
      )

  defp names(left) do
    case for %{title: title} when is_binary(title) <- left, do: title do
      [] ->
        nil

      titles when length(titles) <= @named ->
        gettext("Left out: {$names}.", names: quoted(titles))

      titles ->
        gettext("Left out: {$names} and {$more} more.",
          names: titles |> Enum.take(@named) |> quoted(),
          more: length(titles) - @named
        )
    end
  end

  defp quoted(titles), do: Enum.map_join(titles, ", ", &"\"#{&1}\"")

  @doc "The reaches, the narrowest first: the order lessons are read in."
  @spec reaches() :: [atom()]
  def reaches, do: @reaches
end
