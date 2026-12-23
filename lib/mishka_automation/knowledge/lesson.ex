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

  Queries: none for an answer that keeps no lesson; else the run with its workflow and version,
  the memory, then the note's own add and its request.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query
  require Logger

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Knowledge.{StepMemories, Systems}
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, Run}
  alias MishkaAutomationWeb.Run.Words

  @least 10
  @title 80

  @doc """
  Keeps the lesson of `answer`, given by `actor` on `card`; `:none` when it holds none, or when it
  could not be kept (logged, never with its words).
  """
  @spec keep(map(), map(), map() | nil) :: {:ok, map() | :there} | :none
  def keep(card, %{"lesson" => true, "note" => reason} = answer, %{id: _id} = actor)
      when is_binary(reason) do
    reason = String.trim(reason)

    case String.length(reason) >= @least and Card.lesson?(card) do
      true -> card |> kept(reason, answer, actor) |> told(card)
      false -> :none
    end
  end

  def keep(_card, _answer, _actor), do: :none

  defp kept(card, reason, answer, actor) do
    with {:ok, run} <- run(card),
         {:ok, memory} <- memory(run) do
      KnowledgeNote
      |> Ash.Changeset.for_create(
        :learn,
        %{
          memory_id: memory.id,
          workflow_id: run.workflow_id,
          title: title(reason),
          text: reason,
          source: source(answer, run),
          added_in_run_id: run.id,
          from_card_id: card.id
        },
        actor: actor,
        tenant: card.site_id,
        authorize?: false
      )
      |> Ash.create()
    end
  end

  defp run(card) do
    Run
    |> Ash.Query.filter(id == ^card.run_id)
    |> Ash.Query.select([:id, :number, :workflow_id])
    |> Ash.Query.load(version: [:definition], workflow: [:project_id, :site_id])
    |> Ash.read_one(tenant: card.site_id, authorize?: false, not_found_error?: true)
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

  defp title(reason) do
    line = reason |> String.split() |> Enum.join(" ")
    cut = String.slice(line, 0, @title)
    words = if cut == line, do: line, else: String.trim_trailing(cut) <> "…"
    plain("default", gettext_noop("Reviewer said: {$words}"), words: words)
  end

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

  defp told({:ok, note}, _card), do: {:ok, note}

  defp told({:error, error}, card) do
    case there?(error) do
      true ->
        {:ok, :there}

      false ->
        Logger.warning("The lesson of the card #{card.id} was not kept: #{why(error)}")
        :none
    end
  end

  defp there?(%{errors: errors}),
    do: Enum.any?(errors, &match?(%InvalidAttribute{field: :from_card_id}, &1))

  defp there?(_error), do: false

  defp why(sentence) when is_binary(sentence), do: sentence
  defp why(%module{}), do: inspect(module)
end
