# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.StepNotes do
  @moduledoc """
  What a step that asks a model takes from Knowledge before it asks and leaves in it after (#314),
  for the two hooks of a site's step pipeline: "Add notes and lessons"
  (`MishkaAutomation.Hooks.AddNotesAndLessons`) and "Write memory" (`MishkaAutomation.Hooks.WriteMemory`).
  Any step type whose settings hold `notes` and `keep` has them; it holds no model and no prompt.

  ## Before (`read/1`)

  As the run's own reader (`MishkaAutomation.Knowledge.RunReaders`: the run's person, the site's and
  the project's memories, no personal note):

    * the **lessons** in the step's reach: notes of the kind `lesson` that a person approved
      (`fresh`), of the step, its workflow, its project or the site, the newest first, twenty at most:
      one read. Every step reads them unless its settings say `notes.lessons: false`: a person let
      them reach it (ADR 0067);
    * with `notes.on`, the **notes** `MishkaAutomation.Knowledge.Search` finds for `notes.about` (its `{{path}}`s filled
      from the run), or, when it is empty, for the first 500 letters of the step's own filled
      `prompt`, in the memories the step and its workflow name
      (`MishkaAutomation.Knowledge.StepMemories.reads/2`), `notes.limit` at most.

  A note that waits for a person is in neither. Both are answered as data, for the step's settings
  (`notes.given`): the step type puts them in its request and says there that they are data. What
  was read is kept as the run's reads (`MishkaAutomation.KnowledgeRead`): the search keeps its own,
  one more insert keeps the lessons.

  No note is not a failure: the step runs and its log says so. A search refused or failed is: the
  step stops with the search's sentence and its retry rule applies, because an answer written without
  the rules it was to follow looks right and is wrong.

  A step a person's answer woke goes on from what it read before (an agent and its first turn), so
  nothing is read for it again; one that is tried again, or woke with its model not asked yet, is.

  ## After (`keep/1`)

  For a step with `keep.on` that went well (none of its type's failures,
  `MishkaAutomation.StepType.fell_short?/2`), one effect of Keep a note
  (`MishkaAutomation.StepType.KnowledgeSave.asked/4`): what the answer says
  (`MishkaAutomation.StepType.note_text/2`) as a note of the `run`, or of the `workflow` when
  `keep.scope` says so, in the memory the workflow writes, else its project's. It is kept once a step
  and visit, as the run's person, and waits for a person while its memory says so. It is an
  article, never a lesson, and no wider scope is offered.

  A note that cannot be kept (the person may not keep notes there) is said in the step's log and the
  answer goes on: it was paid for. A sandbox run keeps nothing and its log says what it would keep.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  import Ash.Expr, only: [expr: 1]
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Knowledge.{Reader, RunReaders, Search, StepMemories}
  alias MishkaAutomation.{KnowledgeNoteVersion, KnowledgeRead, Plugins, StepType}
  alias MishkaAutomation.StepType.{Helpers, KnowledgeSave}

  @lessons 20
  @asked 500
  @usual 5
  @most 10
  @title 80

  @typedoc "What a step is given: its lessons and its notes, each `title`, `text`, `from`, `note_id`, `version`."
  @type given :: %{String.t() => [%{String.t() => term()}]}

  @doc """
  What the step of a `"automation:step:before_run"` call (`MishkaAutomation.Engine.Hooks`) reads:
  `{:ok, given, line}` with the line of its log, `{:error, sentence}`, or `:none` for a step that asks
  for nothing. No query for `:none`.
  """
  @spec read(map()) :: {:ok, given(), map()} | {:error, String.t()} | :none
  def read(%{context: %{resume: %{} = resume}})
      when is_map_key(resume, "answer") or is_map_key(resume, "timeout"),
      do: :none

  def read(%{step: %{"settings" => %{"notes" => %{"on" => true} = notes}}} = data) do
    with {:ok, made} <- made(data),
         lessons = if(notes["lessons"] == false, do: [], else: lessons(data, made.reader)),
         {:ok, found} <- found(notes, data, made, Enum.map(lessons, & &1["note_id"])) do
      {:ok, %{"lessons" => lessons, "notes" => found}, said(length(found), length(lessons))}
    else
      {:refused, _why, sentence} -> {:error, sentence}
      {:error, sentence} -> {:error, sentence}
    end
  end

  def read(%{step: step, context: %{run_id: run_id, actor: %{id: _id}}} = data)
      when is_binary(run_id) do
    with true <- reads_lessons?(step),
         {:ok, made} <- made(data),
         [_lesson | _more] = lessons <- lessons(data, made.reader) do
      {:ok, %{"lessons" => lessons, "notes" => []}, said(0, length(lessons))}
    else
      _nothing_to_read -> :none
    end
  end

  def read(_data), do: :none

  @doc "Whether a note the step of `settings` was given (`notes.given`) holds words from outside the site."
  @spec from_outside?(struct() | map() | nil) :: boolean()
  def from_outside?(%{notes: %{given: %{notes: [_one | _more] = notes}}}),
    do: Enum.any?(notes, &(&1.from_outside == true))

  def from_outside?(_given_none), do: false

  @doc "How many lessons a step reads at most, the newest."
  @spec most_lessons() :: pos_integer()
  def most_lessons, do: @lessons

  @doc """
  Whether `step` of a definition reads the approved lessons in its reach: its type's settings hold
  `notes`, and its own don't turn the lessons off. No query.
  """
  @spec reads_lessons?(map()) :: boolean()
  def reads_lessons?(%{"type" => type} = step) do
    with false <- match?(%{"settings" => %{"notes" => %{"lessons" => false}}}, step),
         {:ok, module} <- Plugins.fetch(:step_types, type),
         settings when is_atom(settings) and not is_nil(settings) <-
           Plugins.values(module).settings do
      is_map_key(settings.__struct__(), :notes)
    else
      _no_lessons -> false
    end
  end

  def reads_lessons?(_step), do: false

  # The person is lent as to the step itself, so what is read here and in the step shares one reader.
  defp made(%{context: %{run_id: run_id, actor: actor} = context}),
    do: Actor.lend(run_id, actor, fn -> RunReaders.for_step(context) end)

  # A lesson it has already takes no place of a note.
  defp found(notes, %{step: step, input: input}, made, lessons) do
    notes["about"]
    |> about(step["settings"]["prompt"], input)
    |> Search.outcome(made.reader,
      limit: limit(notes["limit"]),
      passage: Search.whole_piece(),
      without: lessons,
      memories: StepMemories.reads(notes["memory_ids"], made.knowledge.reads)
    )
    |> case do
      {:ok, found} -> {:ok, Enum.map(found.hits, &hit/1)}
      refused -> refused
    end
  end

  defp about(about, prompt, input) when about in [nil, ""], do: asked(prompt, input)
  defp about(about, _prompt, input), do: asked(about, input)

  defp asked(text, input), do: text |> Helpers.written(input) |> String.slice(0, @asked)

  defp limit(limit) when is_integer(limit), do: limit |> max(1) |> min(@most)
  defp limit(_unset), do: @usual

  defp hit(hit),
    do: %{
      "title" => hit.title,
      "text" => hit.cite.passage,
      "from" => hit.cite.address || kept_for(hit.scope),
      "note_id" => hit.note_id,
      "version" => hit.cite.version,
      "from_outside" => hit.from_outside
    }

  # A page has its address; a note is told by who it is for.
  defp kept_for(:site), do: gettext("a note for the whole site")
  defp kept_for(:project), do: gettext("a note for its project")
  defp kept_for(:workflow), do: gettext("a note for this workflow")
  defp kept_for(_run_or_step), do: gettext("a note of this run")

  # A lesson a trial put in its settings comes first (`MishkaAutomation.Learning.Trial`).
  defp lessons(%{step: step}, reader) do
    tried = get_in(step, ["settings", "notes", "given", "lessons"]) || []
    Enum.take(tried ++ lessons(reader), @lessons)
  end

  defp lessons(%Reader{memory_ids: []}), do: []

  defp lessons(%Reader{} = reader) do
    active_lessons()
    |> Ash.Query.filter(note.memory_id in ^reader.memory_ids)
    |> reaching(reader.workflow_id, reader.project_id, [reader.step_id])
    |> Ash.Query.select([:id, :note_id, :number, :text])
    |> Ash.Query.calculate(:title, :string, expr(note.title))
    |> Ash.Query.calculate(:from, :string, expr(note.source))
    |> Ash.Query.calculate(:scope, :atom, expr(note.scope))
    |> Ash.Query.sort(note_id: :desc)
    |> Ash.Query.limit(@lessons)
    |> Ash.read!(actor: reader.actor, tenant: reader.site_id)
    |> logged(reader)
    |> Enum.map(&lesson/1)
  end

  @doc """
  The newest lessons the step `step_id` of `workflow` is given, `{note_id, version}` each, by the ids
  of `step_ids`: what a result of it was made with. As the system reads them, with no text. One read.
  """
  @spec lessons_in_reach(map(), [String.t()]) :: %{String.t() => [{String.t(), pos_integer()}]}
  def lessons_in_reach(_workflow, []), do: %{}

  def lessons_in_reach(workflow, step_ids) do
    lessons =
      active_lessons()
      |> reaching(workflow.id, workflow.project_id, step_ids)
      |> Ash.Query.select([:note_id, :number])
      |> Ash.Query.calculate(:step_id, :string, expr(note.step_id))
      |> Ash.Query.sort(note_id: :desc)
      |> Ash.Query.limit(@lessons * (length(step_ids) + 1))
      |> Ash.read!(authorize?: false, tenant: workflow.site_id)

    Map.new(step_ids, fn id ->
      {id,
       lessons
       |> Enum.filter(&(&1.calculations.step_id in [nil, id]))
       |> Enum.take(@lessons)
       |> Enum.map(&{&1.note_id, &1.number})}
    end)
  end

  # The version is read, not the note, so the text comes with it in one read.
  defp active_lessons,
    do:
      Ash.Query.filter(
        KnowledgeNoteVersion,
        number == note.version_number and note.kind == :lesson and note.state == :fresh
      )

  defp reaching(query, workflow_id, project_id, step_ids) do
    workflow = List.wrap(workflow_id)

    Ash.Query.filter(
      query,
      note.scope == :site or
        (note.scope == :workflow and note.workflow_id in ^workflow) or
        (note.scope == :project and note.project_id in ^List.wrap(project_id)) or
        (note.scope == :step and is_nil(note.run_id) and note.workflow_id in ^workflow and
           note.step_id in ^step_ids)
    )
  end

  defp lesson(version),
    do: %{
      "title" => version.calculations.title,
      "text" => version.text,
      "from" => version.calculations.from,
      "note_id" => version.note_id,
      "version" => version.number
    }

  defp logged([], _reader), do: []
  defp logged(lessons, %Reader{run_id: nil}), do: lessons

  defp logged(lessons, reader) do
    %Ash.BulkResult{status: :success} =
      lessons
      |> Enum.map(
        &%{
          run_id: reader.run_id,
          step_id: reader.step_id,
          note_id: &1.note_id,
          version_number: &1.number,
          title: &1.calculations.title,
          scope: &1.calculations.scope,
          by_id: reader.actor.id
        }
      )
      |> Ash.bulk_create(KnowledgeRead, :keep,
        tenant: reader.site_id,
        authorize?: false,
        return_errors?: true
      )

    lessons
  end

  defp said(0, 0), do: line(gettext("No note was found."))

  defp said(notes, lessons),
    do:
      line(
        plain(
          "default",
          gettext_noop("Read before it asks. Notes: {$notes}. Lessons: {$lessons}."),
          notes: notes,
          lessons: lessons
        )
      )

  defp line(sentence, level \\ "info"), do: %{level: level, message: sentence}

  @doc """
  What the step of a `"automation:step:after_run"` call leaves in Knowledge: `{:ok, effect, lines}`,
  the effect the engine writes with the step's settle and what its log says of it (that the note
  waits for a person, when its memory makes it), `{:said, line}` for its log when nothing is kept, or
  `:none` for a step that asks for nothing, or did not go well. No query for `:none`.
  """
  @spec keep(map()) :: {:ok, map(), [map()]} | {:said, map()} | :none
  def keep(%{step: %{"settings" => %{"keep" => %{"on" => true} = keep}} = step} = data) do
    case StepType.fell_short?(step["type"], data.outcome) do
      true -> :none
      false -> data |> text() |> kept(keep, data)
    end
  end

  def keep(_data), do: :none

  defp text(%{step: %{"type" => type}, output: output}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> StepType.note_text(module, output)
      :error -> nil
    end
  end

  defp kept(nil, _keep, _data),
    do: {:said, line(gettext("Its answer was not kept: it has no text."), "warn")}

  defp kept(_text, _keep, %{context: %{sandbox: true}}),
    do: {:said, line(gettext("In a real run its answer is kept as a note."))}

  defp kept(text, keep, %{step: step, context: context} = data) do
    with {:ok, made} <- made(data),
         {:ok, note, effect} <-
           %{"title" => title(step, text), "text" => text, "scope" => scope(keep["scope"])}
           |> Map.merge(%{"kind" => "article", "tags" => [], "source" => nil})
           |> KnowledgeSave.asked(nil, made, context) do
      {:ok, Map.put(effect, :kind, Plugins.key(KnowledgeSave)), waits(note)}
    else
      {:error, sentence} ->
        {:said,
         line(
           plain("default", gettext_noop("Its answer was not kept: {$why}"), why: sentence),
           "warn"
         )}
    end
  end

  defp waits(%{"waits" => true}),
    do: [
      line(
        gettext(
          "Its answer is kept as a note that waits for a person: until somebody shares it, search does not find it."
        )
      )
    ]

  defp waits(_found_at_once), do: []

  defp scope("workflow"), do: "workflow"
  defp scope(_run), do: "run"

  # The step's own name, then how its answer starts.
  defp title(step, text) do
    starts = text |> String.split("\n", trim: true) |> List.first("") |> String.trim()

    [String.slice(step["name"] || step["id"], 0, @title), String.slice(starts, 0, @title)]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(": ")
  end
end
