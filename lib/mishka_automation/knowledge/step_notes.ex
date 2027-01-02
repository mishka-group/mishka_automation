# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.StepNotes do
  @moduledoc """
  What a step that asks a model takes from Knowledge before it asks and leaves in it after (#314),
  for the two hooks of a site's step pipeline: "Add notes and lessons"
  (`MishkaAutomation.Hooks.AddNotesAndLessons`) and "Write memory" (`MishkaAutomation.Hooks.WriteMemory`).
  Any step type whose settings hold `notes` and `keep` has them; it holds no model and no prompt. A Coding agent
  step holds neither: its task reads its lessons as it is made (`MishkaAutomation.Coding.Tasks.Lessons`).

  ## Before (`read/1`)

  As the run's own reader (`MishkaAutomation.Knowledge.RunReaders`: the run's person, the site's and
  the project's memories, no personal note):

    * the **lessons** in the step's reach, as `MishkaAutomation.Learning.LessonReach` picks them for every
      reader: those a person approved of the step, its workflow, its project or the site, the narrowest reach
      first, twenty at most and no more letters than the site's limit: one read. Every step reads them unless its
      settings say `notes.lessons: false`: a person let them reach it (ADR 0067). The log names what the limit left
      out;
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

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Knowledge.{RunReaders, Search, StepMemories}
  alias MishkaAutomation.Learning.LessonReach
  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.StepType.{Helpers, KnowledgeSave}

  @nothing %{read: [], left: []}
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
         lessons = if(notes["lessons"] == false, do: @nothing, else: lessons(data, made.reader)),
         {:ok, found} <- found(notes, data, made, Enum.map(lessons.read, & &1.note_id)) do
      {:ok, %{"lessons" => given(lessons), "notes" => found}, said(length(found), lessons)}
    else
      {:refused, _why, sentence} -> {:error, sentence}
      {:error, sentence} -> {:error, sentence}
    end
  end

  def read(%{step: step, context: %{run_id: run_id, actor: %{id: _id}}} = data)
      when is_binary(run_id) do
    with true <- given_lessons?(step),
         {:ok, made} <- made(data),
         lessons when lessons.read != [] or lessons.left != [] <- lessons(data, made.reader) do
      {:ok, %{"lessons" => given(lessons), "notes" => []}, said(0, lessons)}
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

  @doc """
  Whether `step` of a definition reads the approved lessons in its reach: it is given them before it asks
  (`given_lessons?/1`), or its type's settings hold `lessons`, as a Coding agent's do, and its own don't turn them off.
  No query.
  """
  @spec reads_lessons?(map()) :: boolean()
  def reads_lessons?(%{"settings" => %{"lessons" => false}}), do: false
  def reads_lessons?(step), do: given_lessons?(step) or holds?(step, :lessons)

  @doc """
  Whether the step pipeline gives `step` its lessons before it runs: its type's settings hold `notes`, and its own
  don't turn the lessons off. No query.
  """
  @spec given_lessons?(map()) :: boolean()
  def given_lessons?(%{"settings" => %{"notes" => %{"lessons" => false}}}), do: false
  def given_lessons?(step), do: holds?(step, :notes)

  defp holds?(%{"type" => type}, key) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         settings when is_atom(settings) and not is_nil(settings) <-
           Plugins.values(module).settings do
      is_map_key(settings.__struct__(), key)
    else
      _no_settings -> false
    end
  end

  defp holds?(_step, _key), do: false

  # The person is lent as to the step itself, so what is read here and in the step shares one reader.
  defp made(
         %{context: %{run_id: run_id, actor: actor} = context},
         reader \\ &RunReaders.for_step/1
       ),
       do: Actor.lend(run_id, actor, fn -> reader.(context) end)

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
      "from_outside" => hit.from_outside,
      "date" => hit.cite[:dated_on] && Date.to_iso8601(hit.cite.dated_on)
    }

  # A page has its address; a note is told by who it is for.
  defp kept_for(:site), do: gettext("a note for the whole site")
  defp kept_for(:project), do: gettext("a note for its project")
  defp kept_for(:workflow), do: gettext("a note for this workflow")
  defp kept_for(_run_or_step), do: gettext("a note of this run")

  # A lesson a trial put in its settings comes first (`MishkaAutomation.Learning.Trial`).
  defp lessons(%{step: step}, reader) do
    tried = get_in(step, ["settings", "notes", "given", "lessons"]) || []

    found =
      reader
      |> Map.take([:site_id, :project_id, :workflow_id, :step_id, :memory_ids])
      |> LessonReach.in_reach(actor: reader.actor, first: Enum.map(tried, &tried/1))

    tried_ids = Enum.map(tried, & &1["note_id"])

    found.read
    |> Enum.reject(&(&1.note_id in tried_ids))
    |> LessonReach.keep_reads(%{
      site_id: reader.site_id,
      run_id: reader.run_id,
      step_id: reader.step_id,
      by_id: reader.actor.id
    })

    found
  end

  defp tried(lesson),
    do: %{
      note_id: lesson["note_id"],
      version: lesson["version"],
      reach: :workflow,
      title: lesson["title"],
      text: lesson["text"] || "",
      from: lesson["from"]
    }

  defp given(%{read: lessons}) do
    for lesson <- lessons,
        do: %{
          "title" => lesson.title,
          "text" => lesson.text,
          "from" => lesson.from,
          "note_id" => lesson.note_id,
          "version" => lesson.version
        }
  end

  defp said(0, %{read: [], left: []}), do: line(gettext("No note was found."))

  defp said(notes, %{read: lessons} = found) do
    read =
      plain(
        "default",
        gettext_noop("Read before it asks. Notes: {$notes}. Lessons: {$lessons}."),
        notes: notes,
        lessons: length(lessons)
      )

    [read, LessonReach.left_out(found)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
    |> line()
  end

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
    with {:ok, made} <- made(data, &RunReaders.to_keep/1),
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
