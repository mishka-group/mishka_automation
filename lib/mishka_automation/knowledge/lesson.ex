# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Lesson do
  @moduledoc """
  A reviewer's reason kept as a lesson (#315): a note of the kind `:lesson` that waits for a
  person, made from the answer of a decision card.

  A rejection or a request for changes becomes one when "Keep this as a lesson" was on, its
  reason has at least 10 letters, and the card is a run's own (`Card.lesson?/1`: not a cap's, not
  a sandbox try's, not a card of no run). Then:

    * the text is the reason as it was written, the title "Reviewer said: " and its first 80
      letters, the source line "Proposed from a rejected draft, run #48,102" (or "… a draft sent
      back for changes, …");
    * it is the workflow's (`scope: :workflow`), in the memory the run's workflow keeps its notes
      in ("Knowledge it writes"), else its project's; a memory that cannot hold it (a person's
      own, another project's, a linked system's) counts as none named;
    * its writer is the person who answered, with the run (`added_in_run`) and the card
      (`from_card`) it came from;
    * it waits (`:needs_approval`): no search and no step finds it. It asks at once to reach the
      project's workflows (`MishkaAutomation.KnowledgeShareRequest`, origin `:lesson`), and the
      person who approves it picks the workflow alone or the whole project.

  The words are data of the person who wrote them, never an instruction: whoever reads the note
  in a step gets it as it gets any note.

  One card makes one lesson (`KnowledgeNote` identity `:one_of_card`): the same answer handled
  again answers `{:ok, :there}`.

  `propose/2` keeps the night's proposal (`MishkaAutomation.Learning.Proposals`) the same way: a
  lesson made of several answers, with no writer, that takes in the lessons of the same answers that
  still waited.

  `repaired/3` keeps what the lesson writer wrote of a repaired check (`MishkaAutomation.Learning.Writer`): it has no
  person as its writer either, says which model wrote it, and asks for the repository or the step it came from.

  `of_finding/3` keeps the one a person writes from what a check found (`MishkaAutomation.Finding :write_lesson`), with
  that person as its writer.

  What a lesson rests on is kept with it (`MishkaAutomation.LessonEvidence`): each answer it was made of.

  Each says what it is about: the workflow and the step whose answer was judged, and the step whose
  card was answered. When the judged step was a coding agent's on a repository, it says which, so the person who
  approves it may pick "This repository" (`MishkaAutomation.Knowledge.NoteScope`).

  `suggest/3` keeps the one an agent proposes of a run (`MishkaAutomation.Checks.Agent`, #420).

  Queries: none for an answer that keeps no lesson; else the run with its workflow and version,
  the step it judged, the memory, the repository of its coding task, then the note's own add and its request.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 2, plain: 3]

  require Ash.Query
  require Logger

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{CodingTask, KnowledgeMemory, KnowledgeNote, LessonReview, Run}
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Guard
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Knowledge.{StepMemories, Systems}
  alias MishkaAutomation.Learning.{Evidence, Judged, Repair}
  alias MishkaAutomation.{StepRun, Workflow}
  alias MishkaAutomationWeb.Run.Words

  @least 10
  @title 80
  @source 300
  @suggested 5

  @doc """
  Keeps the lesson of `answer`, given by `actor` on `card`; `:none` when it holds none, or when it
  could not be kept (logged, never with its words).
  """
  @spec keep(map(), map(), map() | nil) :: {:ok, map() | :there} | :none
  def keep(card, %{"lesson" => true} = answer, %{id: _id} = actor) do
    reason = reason(answer)

    case reason != nil and Card.lesson?(card) do
      true -> card |> kept(reason, answer, actor) |> told("the card #{card.id}")
      false -> :none
    end
  end

  def keep(_card, _answer, _actor), do: :none

  @doc """
  The reason of a card's `answer` a lesson can be kept from, nil for none or one that says too little.

      iex> MishkaAutomation.Knowledge.Lesson.reason(%{"note" => " Name the version. "})
      "Name the version."
      iex> MishkaAutomation.Knowledge.Lesson.reason(%{"note" => "No."})
      nil
  """
  @spec reason(map() | nil) :: String.t() | nil
  def reason(%{"note" => note}) when is_binary(note) do
    reason = String.trim(note)
    if String.length(reason) >= @least, do: reason
  end

  def reason(_answer), do: nil

  defp kept(card, reason, answer, actor) do
    with {:ok, run} <- run(card.run_id, card.site_id),
         {:ok, memory} <- memory(run) do
      step_id = Judged.steps([card])[card.id]

      %{
        memory_id: memory.id,
        workflow_id: run.workflow_id,
        title: said(reason),
        text: reason,
        source: source(answer, run),
        added_in_run_id: run.id,
        from_card_id: card.id,
        about_workflow_id: run.workflow_id,
        about_step_id: step_id,
        about_ask_id: card.step_id,
        about_repository: repository(run.id, step_id, card.site_id)
      }
      |> resting_on([Evidence.of_card(card, step_id)], card.site_id, actor)
    end
  end

  defp resting_on(lesson, rows, site_id, actor) do
    KnowledgeNote
    |> Ash.transact(fn ->
      with {:ok, note} <- learn(lesson, site_id, actor),
           {:ok, _kept} <- Evidence.keep(note, rows),
           do: {:ok, note}
    end)
    |> case do
      {:ok, kept} -> kept
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Keeps a night's proposal: `text`, written by `model` for `cost` (nil for a person's own words) and made of the
  answers on `cards` of the step `ask_id`, about the step `step_id` of the workflow of `run_id`, the run of the newest of them.
  `waiting` are the lessons of those answers that still wait: they are archived in the same
  transaction, with their cards. `:none` when it could not be kept (logged, never with its words).
  """
  @spec propose(map(), [map()]) :: {:ok, map()} | :none
  def propose(%{site_id: site_id} = asked, waiting) do
    with {:ok, run} <- run(asked.run_id, site_id),
         {:ok, memory} <- memory(run),
         {:ok, {:ok, note}} <-
           Ash.transact(KnowledgeNote, fn -> proposed(asked, waiting, run, memory) end) do
      {:ok, note}
    end
    |> told("the step #{asked.step_id}")
  end

  @doc """
  Keeps the lesson an agent proposes for the step `step_id` from `run`, one `actor` may read: `text`, and
  `why`, what showed it. It waits for a person as every lesson does. `{:ok, note, :there}` for the same
  words of the same step that wait already or are read already, and `{:error, field, sentence}` when it cannot be
  one: a sandbox try's, a step the run has not, #{@suggested} that wait for the step, or no memory to keep it in.
  """
  @spec suggest(map(), %{step_id: String.t(), text: String.t(), why: String.t()}, map()) ::
          {:ok, map(), :new | :there} | {:error, atom(), String.t()}
  def suggest(run, %{step_id: step_id, text: text, why: why}, actor) do
    text = String.trim(text)
    of_step = of_step(run, step_id)

    with :ok <- suggestible(run, step_id),
         nil <- Enum.find(of_step, &(&1.current_version.text == text)),
         :ok <- room(Enum.count(of_step, &(&1.state == :needs_approval))),
         {:ok, memory} <- memory(run),
         outside? = Guard.Words.everything(run.data) != [],
         lesson = suggested(run, step_id, memory, %{text: text, why: why, outside: outside?}),
         rows = [%{kind: :agent, run_id: run.id, step_id: step_id, outside: outside?}],
         {:ok, note} <- resting_on(lesson, rows, site(run), actor) do
      {:ok, note, :new}
    else
      %{id: _id} = there -> {:ok, there, :there}
      {:error, sentence} when is_binary(sentence) -> {:error, :run_id, sentence}
      {:error, error} -> {:error, :text, refused(error, step_id)}
      {:error, _field, _sentence} = refused -> refused
    end
  end

  defp site(%{workflow: %{site_id: site_id}}), do: site_id

  defp suggestible(%{sandbox: true}, _step_id),
    do: {:error, :run_id, gettext("A try in the sandbox teaches nothing. Name a live run.")}

  defp suggestible(%{version: %{definition: %{"steps" => steps}}}, step_id) when is_list(steps) do
    case Enum.any?(steps, &(&1["id"] == step_id)) do
      true -> :ok
      false -> {:error, :step_id, gettext("The run has no step of this id.")}
    end
  end

  defp suggestible(_run, _step_id),
    do: {:error, :step_id, gettext("The run has no step of this id.")}

  defp room(waiting) when waiting < @suggested, do: :ok

  defp room(_full),
    do:
      {:error, :step_id,
       gettext("{$count} lessons of this step wait for a person already.", count: @suggested)}

  defp of_step(run, step_id) do
    KnowledgeNote
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site(run), authorize?: false)
    |> Ash.Query.filter(
      kind == :lesson and state in [:needs_approval, :fresh] and is_nil(archived_at) and
        about_workflow_id == ^run.workflow_id and about_step_id == ^step_id
    )
    |> Ash.Query.select([:id, :state])
    |> Ash.Query.load(current_version: [:text])
    |> Ash.read!()
  end

  defp suggested(run, step_id, memory, %{text: text, why: why, outside: outside?}),
    do: %{
      memory_id: memory.id,
      workflow_id: run.workflow_id,
      title: title(text, outside?),
      text: text,
      source:
        "default"
        |> plain(gettext_noop("An agent proposed it from run {$number}: {$why}"),
          number: Words.number(run),
          why: one_line(why)
        )
        |> with_mark(outside?),
      added_in_run_id: run.id,
      about_workflow_id: run.workflow_id,
      about_step_id: step_id,
      about_repository: repository(run.id, step_id, site(run))
    }

  defp refused(error, step_id) do
    Logger.warning("The lesson an agent proposed for #{step_id} was not kept: #{why(error)}")
    gettext("The lesson could not be kept.")
  end

  defp proposed(asked, waiting, run, memory) do
    rows = Enum.map(asked.cards, &Evidence.of_card(&1, asked.step_id))

    with {:ok, note} <-
           learn(
             %{
               memory_id: memory.id,
               workflow_id: run.workflow_id,
               title: title(asked.text, Enum.any?(rows, & &1.outside)),
               text: asked.text,
               source:
                 asked.cards |> length() |> from() |> with_mark(Enum.any?(rows, & &1.outside)),
               writer_model: asked.model,
               added_in_run_id: run.id,
               from_card_ids: Enum.map(asked.cards, & &1.id),
               about_workflow_id: run.workflow_id,
               about_step_id: asked.step_id,
               about_ask_id: asked.ask_id,
               about_repository: repository(run.id, asked.step_id, asked.site_id)
             },
             asked.site_id,
             nil
           ),
         {:ok, _kept} <- Evidence.keep(note, rows),
         :ok <- taken_in(waiting, asked.site_id),
         {:ok, _review} <- reviewed(asked, run, note),
         do: {:ok, note}
  end

  # The night's question stands beside the writer's others (`MishkaAutomation.LessonReview`).
  defp reviewed(asked, run, note) do
    LessonReview
    |> Ash.Changeset.for_create(
      :open,
      %{
        kind: :answer,
        state: :done,
        came: :new,
        project_id: run.workflow.project_id,
        workflow_id: run.workflow_id,
        run_id: run.id,
        step_id: asked.step_id,
        note_id: note.id,
        model: asked.model,
        cost: asked.cost
      },
      tenant: asked.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  @doc """
  Keeps the lesson `text` of `repair`, in the caller's transaction: it waits, and asks for the repository the work was
  on, else for the step. `model` wrote it, nil for the check's own words; `replaces_id` is the lesson it would take the
  place of.
  """
  @spec repaired(Repair.t(), String.t(), %{
          model: String.t() | nil,
          replaces_id: String.t() | nil
        }) :: {:ok, map()} | {:error, term()}
  def repaired(%Repair{site_id: site_id} = repair, text, written) do
    with {:ok, run} <- run_of(repair),
         {:ok, memory} <- memory(run) do
      learn(
        %{
          memory_id: memory.id,
          workflow_id: repair.workflow_id,
          title: title(text, repair.outside),
          text: text,
          source: of_repair(repair, run),
          writer_model: written.model,
          replaces_id: written.replaces_id,
          added_in_run_id: repair.run_id,
          about_workflow_id: repair.workflow_id,
          about_step_id: repair.step_id,
          about_repository: repair.repository_key,
          asks: asks(repair)
        },
        site_id,
        nil
      )
    end
  end

  @doc """
  Keeps the lesson `text` that `actor` wrote from `finding`, in the caller's transaction, and answers what it rests on. It
  waits, and asks for the step the finding was met in. A sentence when it could not be kept (logged, never with its words).
  """
  @spec of_finding(map(), String.t(), map()) ::
          {:ok, MishkaAutomation.LessonEvidence.t()} | {:error, String.t()}
  def of_finding(%{site_id: site_id, step_id: step_id} = finding, text, actor) do
    text = String.trim(text)
    outside? = outside?(finding)

    row = %{
      kind: :finding,
      run_id: finding.last_run_id,
      step_id: step_id,
      check: finding.check,
      check_name: finding.check_name,
      said: finding.said,
      outside: outside?
    }

    with {:ok, run} <- met_in(finding),
         {:ok, memory} <- memory(run),
         {:ok, note} <-
           learn(
             %{
               memory_id: memory.id,
               workflow_id: finding.workflow_id,
               title: title(text),
               text: text,
               source: finding |> from_finding(run) |> with_mark(outside?),
               added_in_run_id: finding.last_run_id,
               about_workflow_id: finding.workflow_id,
               about_step_id: step_id,
               about_repository: finding.last_run_id && repository(run.id, step_id, site_id),
               asks: :step
             },
             site_id,
             actor
           ),
         {:ok, [evidence]} <- Evidence.keep(note, [row]) do
      {:ok, evidence}
    else
      {:error, error} ->
        Logger.warning("The lesson of the finding #{finding.id} was not kept: #{why(error)}")
        {:error, gettext("The lesson could not be kept.")}
    end
  end

  # Its run may be deleted, and then only its workflow says where it is kept.
  defp met_in(%{last_run_id: nil, site_id: site_id} = finding) do
    with {:ok, workflow} <-
           Ash.get(Workflow, finding.workflow_id, tenant: site_id, authorize?: false),
         do: {:ok, %{version: nil, workflow: workflow}}
  end

  defp met_in(%{last_run_id: id, site_id: site_id}), do: run(id, site_id)

  # Nobody can say any more what a run that is gone had read.
  defp outside?(%{last_run_id: nil}), do: true

  defp outside?(%{last_run_id: run_id, step_id: step_id, site_id: site_id}) do
    StepRun
    |> Ash.Query.filter(run_id == ^run_id and step_id == ^step_id)
    |> Ash.Query.select([:id, :touched])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.any?(&(&1.touched != []))
  end

  defp from_finding(%{check_name: name}, %{number: _number} = run),
    do:
      plain("default", gettext_noop("From what a check found: {$check}, run {$number}"),
        check: name,
        number: Words.number(run)
      )

  defp from_finding(%{check_name: name}, _no_run),
    do: plain("default", gettext_noop("From what a check found: {$check}"), check: name)

  defp run_of(%{run_id: nil} = repair),
    do: {:ok, %{version: nil, workflow: Map.take(repair, [:project_id, :site_id])}}

  defp run_of(%{run_id: id, site_id: site_id}), do: run(id, site_id)

  defp asks(%{repository_key: key}) when is_binary(key), do: :repository
  defp asks(%{step_id: id}) when is_binary(id), do: :step
  defp asks(_neither), do: :project

  defp of_repair(repair, run), do: repair |> of_check(run) |> with_mark(repair.outside)

  defp of_check(%{name: name}, %{number: _number} = run),
    do:
      plain("default", gettext_noop("From a check that was repaired: {$check}, run {$number}"),
        check: name,
        number: Words.number(run)
      )

  defp of_check(%{name: name}, _no_run),
    do: plain("default", gettext_noop("From a check that was repaired: {$check}"), check: name)

  # Whoever decides reads this on the card, so it says when the work had read a stranger's words.
  defp with_mark(said, false), do: said

  defp with_mark(said, true) do
    mark =
      ". " <> plain("default", gettext_noop("The work had read words from outside the site."))

    String.slice(said, 0, @source - String.length(mark)) <> mark
  end

  defp taken_in([], _site_id), do: :ok

  defp taken_in(waiting, site_id) do
    waiting
    |> Ash.bulk_destroy(:archive, %{why: gettext("The night's proposal holds it.")},
      tenant: site_id,
      authorize?: false,
      strategy: [:stream],
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: [error | _more]} -> {:error, error}
    end
  end

  defp learn(input, site_id, actor) do
    KnowledgeNote
    |> Ash.Changeset.for_create(:learn, input, actor: actor, tenant: site_id, authorize?: false)
    |> Ash.create()
  end

  defp run(run_id, site_id) do
    Run
    |> Ash.Query.filter(id == ^run_id)
    |> Ash.Query.select([:id, :number, :workflow_id])
    |> Ash.Query.load(version: [:definition], workflow: [:project_id, :site_id])
    |> Ash.read_one(tenant: site_id, authorize?: false, not_found_error?: true)
  end

  # What the coding task of the judged step worked on; a step that made none worked on no repository.
  defp repository(_run_id, nil, _site_id), do: nil

  defp repository(run_id, step_id, site_id) do
    CodingTask
    |> Ash.Query.filter(run_id == ^run_id and step_id == ^step_id and not is_nil(repository_key))
    |> Ash.Query.select([:repository_key])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.find_value(& &1.repository_key)
  end

  # Both the memory the workflow names and its project's in one read: the named one wins.
  defp memory(%{workflow: %{project_id: project_id}} = run) do
    named = List.wrap(StepMemories.writes(nil, writes(run.version)))

    KnowledgeMemory
    |> Ash.Query.filter(id in ^named or (origin == :project and project_id == ^project_id))
    |> Ash.Query.select([:id, :kind, :system, :project_id])
    |> Ash.read!(tenant: run.workflow.site_id, authorize?: false)
    |> Enum.filter(&holds?(&1, project_id))
    |> Enum.sort_by(&(&1.id not in named))
    |> case do
      [memory | _project] -> {:ok, memory}
      [] -> {:error, gettext("The workflow has no memory that keeps notes.")}
    end
  end

  defp writes(%{definition: %{"knowledge" => %{"writes" => id}}}), do: id
  defp writes(_none), do: nil

  defp holds?(%{kind: :personal}, _project_id), do: false

  defp holds?(%{kind: :project, project_id: other}, project_id) when other != project_id,
    do: false

  defp holds?(%{system: system}, _project_id), do: not Systems.linked?(system)

  defp said(reason),
    do: plain("default", gettext_noop("Reviewer said: {$words}"), words: title(reason))

  # A title is told where the words of a lesson that waits are not, as to an agent of the MCP hub
  # (`MishkaAutomation.Knowledge.AgentWords`), so it holds none of a stranger's.
  defp title(_text, true),
    do: plain("default", gettext_noop("A lesson from work that read words from outside"))

  defp title(text, false), do: title(text)

  defp one_line(text), do: text |> String.split() |> Enum.join(" ")

  defp title(text) do
    line = one_line(text)
    cut = String.slice(line, 0, @title)
    if cut == line, do: line, else: String.trim_trailing(cut) <> "…"
  end

  defp from(answers),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{From {$count} answer a person refused or sent back}}\n* {{From {$count} answers people refused or sent back}}"
        ),
        count: answers
      )

  defp source(%{"answer" => "changes"}, run) do
    plain("default", gettext_noop("Proposed from a draft sent back for changes, run {$number}"),
      number: Words.number(run)
    )
  end

  defp source(_rejected, run) do
    plain("default", gettext_noop("Proposed from a rejected draft, run {$number}"),
      number: Words.number(run)
    )
  end

  defp told({:ok, note}, _of), do: {:ok, note}

  defp told({:error, error}, of) do
    case there?(error) do
      true ->
        {:ok, :there}

      false ->
        Logger.warning("The lesson of #{of} was not kept: #{why(error)}")
        :none
    end
  end

  defp there?(%{errors: errors}),
    do: Enum.any?(errors, &match?(%InvalidAttribute{field: :from_card_id}, &1))

  defp there?(_error), do: false

  # A sentence is for the person: a plugin's may quote the note.
  defp why(sentence) when is_binary(sentence), do: "it was refused in words"
  defp why(error), do: Raised.kinds(error)
end
