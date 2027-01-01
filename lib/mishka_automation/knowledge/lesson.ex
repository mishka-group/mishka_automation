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

  Each says what it is about: the workflow and the step whose answer was judged, and the step whose
  card was answered. When the judged step was a coding agent's on a repository, it says which, so the person who
  approves it may pick "This repository" (`MishkaAutomation.Knowledge.NoteScope`).

  `suggest/3` keeps the one an agent proposes of a run (`MishkaAutomation.Checks.Agent`, #420).

  Queries: none for an answer that keeps no lesson; else the run with its workflow and version,
  the step it judged, the memory, the repository of its coding task, then the note's own add and its request.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query
  require Logger

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{CodingTask, KnowledgeMemory, KnowledgeNote, Run}
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Knowledge.{StepMemories, Systems}
  alias MishkaAutomation.Learning.Judged
  alias MishkaAutomationWeb.Run.Words

  @least 10
  @title 80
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

      learn(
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
        },
        card.site_id,
        actor
      )
    end
  end

  @doc """
  Keeps a night's proposal: `text`, made of the answers of `card_ids` on the cards of the step
  `ask_id`, about the step `step_id` of the workflow of `run_id`, the run of the newest of them.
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
         {:ok, note} <- learn(suggested(run, step_id, memory, text, why), site(run), actor) do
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

  defp suggested(run, step_id, memory, text, why),
    do: %{
      memory_id: memory.id,
      workflow_id: run.workflow_id,
      title: title(text),
      text: text,
      source:
        plain("default", gettext_noop("An agent proposed it from run {$number}: {$why}"),
          number: Words.number(run),
          why: why |> String.split() |> Enum.join(" ")
        ),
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
    with {:ok, note} <-
           learn(
             %{
               memory_id: memory.id,
               workflow_id: run.workflow_id,
               title: title(asked.text),
               text: asked.text,
               source: from(length(asked.card_ids)),
               added_in_run_id: run.id,
               from_card_ids: asked.card_ids,
               about_workflow_id: run.workflow_id,
               about_step_id: asked.step_id,
               about_ask_id: asked.ask_id,
               about_repository: repository(run.id, asked.step_id, asked.site_id)
             },
             asked.site_id,
             nil
           ),
         :ok <- taken_in(waiting, asked.site_id),
         do: {:ok, note}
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
    |> Ash.Query.filter(run_id == ^run_id and step_id == ^step_id and not is_nil(repository))
    |> Ash.Query.select([:repository])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.find_value(& &1.repository)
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

  defp title(text) do
    line = text |> String.split() |> Enum.join(" ")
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
