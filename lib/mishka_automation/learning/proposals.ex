# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Proposals do
  @moduledoc """
  The lessons a site is proposed each night (#338): what people said was wrong with the answers of
  one step of a workflow, as one lesson that waits for a person.

  `MishkaAutomation.KnowledgeNote :propose_lessons` looks each hour which sites' night it is
  (`nights/1`, 03:00 in the site's own time zone) and proposes theirs (`site/2`).

  ## What makes a proposal

  The refusals and the drafts sent back of the last 30 days whose reason says the answer was wrong
  ("It is wrong", "It should not do this"), with a reason of ten letters or more, are grouped by
  the step that wrote what was judged (`MishkaAutomation.Learning.Judged`). A group makes a proposal
  when at least two of its answers are new:

    * an answer that a proposal, or a lesson a person already decided, came from is not new;
    * after a proposal of the step was dismissed it takes three new ones for 30 days;
    * while one of the step waits, no other is made;
    * a reason kept by hand ("Keep this as a lesson") that still waits joins the proposal, and its
      own note is archived with that said.

  The answers of a run that is a held-back example are left out, so no lesson learns from what the
  suite is to be judged by.

  ## Its words

  One sentence the lesson writer (`MishkaAutomation.Learning.Writer`) writes from the reasons and from nothing else, in
  a private question (`MishkaAutomation.ask/1`). With no model, with no answer, when its month is used, and when a
  reason looks private (`MishkaAutomation.Knowledge.Enricher.PrivateShapes`), it is the newest reason as
  the person wrote it.

  The note is a lesson as any other (`MishkaAutomation.Knowledge.Lesson`): nobody is its writer, it
  says how many answers it comes from, and no run reads it before a person approves it. Each answer is kept as what it
  rests on (`MishkaAutomation.LessonEvidence`).

      config :mishka_automation, MishkaAutomation.Learning.Proposals,
        hour: 3, days: 30, least: 2, again: 3, timeout: 30_000
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.{EvalCase, KnowledgeNote, Wait}
  alias MishkaAutomation.Evals.Night
  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes
  alias MishkaAutomation.Knowledge.Lesson
  alias MishkaAutomation.Learning.{Judged, Writer}

  @wrong [:wrong, :should_not]
  @most_cards 500
  @most_reasons 10
  @longest 300
  @usual [hour: 3, days: 30, least: 2, again: 3, timeout: 30_000]

  @prompt """
  People refused earlier answers of one step and said why. Write the one lesson the next answer should follow.

  <<<reasons
  {{input.reasons}}
  reasons>>>
  """

  @instructions """
  One sentence that tells whoever writes the next answer what to do, in the language the reasons are written in. Say what the reasons share, and nothing they do not say. Leave out what is true of one answer alone, and every name of a person. Plain text, at most 300 letters.
  """

  @schema [%{name: "lesson", help: "One sentence, at most 300 letters."}]

  @doc "The hour of a site's own time zone its lessons are proposed at."
  @spec hour() :: 0..23
  def hour, do: config(:hour)

  @doc """
  Proposes the lessons of each site whose night is in the hour of `now`: one read for the sites with an
  answer that says something was wrong, then `site/2` of each.
  """
  @spec nights(DateTime.t()) :: :ok
  def nights(now) do
    now
    |> said_wrong()
    |> Ash.Query.for_read(:cards, %{}, authorize?: false)
    |> Ash.Query.distinct(:site_id)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.site_id)
    |> Enum.filter(&(Night.hour(&1, now) == hour()))
    |> Enum.each(&site(&1, now))
  end

  @doc """
  Proposes the lessons of `site_id` as it is at `now`, and answers the notes it made. Asked again it
  makes none twice. Four reads, whatever the site holds, and for each proposal one read, one question and one note.
  """
  @spec site(String.t(), DateTime.t()) :: [map()]
  def site(site_id, now) do
    cards = cards(site_id, now)
    steps = Judged.steps(cards)
    notes = notes(site_id, cards)

    cards
    |> Enum.filter(&is_map_key(steps, &1.id))
    |> Enum.group_by(&{&1.run.workflow_id, steps[&1.id]})
    |> Enum.sort()
    |> Enum.flat_map(fn {{_workflow_id, step_id} = about, group} ->
      group |> fresh(Map.get(notes, about, []), now) |> proposed(step_id)
    end)
  end

  defp said_wrong(now) do
    since = DateTime.add(now, -config(:days), :day)

    Ash.Query.filter(
      Wait,
      answer_kind in [:rejected, :changes] and reason_kind in ^@wrong and
        answered_at > ^since and not is_nil(run_id) and not run.sandbox
    )
  end

  # The newest first, those with a reason a lesson is kept from, of no held-back example.
  defp cards(site_id, now) do
    cards =
      now
      |> said_wrong()
      |> Ash.Query.load(run: [:id, :workflow_id])
      |> Ash.Query.sort(answered_at: :desc, id: :desc)
      |> Ash.Query.limit(@most_cards)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.filter(&(Card.lesson?(&1) and Lesson.reason(&1.answer) != nil))

    held = held(site_id, cards)
    Enum.reject(cards, &(&1.run_id in held))
  end

  defp held(_site_id, []), do: []

  defp held(site_id, cards) do
    runs = cards |> Enum.map(& &1.run_id) |> Enum.uniq()

    EvalCase
    |> Ash.Query.filter(held and from_run_id in ^runs)
    |> Ash.Query.select([:id, :from_run_id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.from_run_id)
  end

  defp notes(_site_id, []), do: %{}

  defp notes(site_id, cards) do
    workflows = cards |> Enum.map(& &1.run.workflow_id) |> Enum.uniq()

    KnowledgeNote
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.filter(kind == :lesson and about_workflow_id in ^workflows)
    |> Ash.Query.load(
      share_requests:
        Ash.Query.select(MishkaAutomation.KnowledgeShareRequest, [
          :id,
          :note_id,
          :state,
          :decided_at
        ])
    )
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.group_by(&{&1.about_workflow_id, &1.about_step_id})
  end

  # The answers of a step a proposal may be made of, with the waiting notes it takes in; none when
  # there are too few, or while one of the step waits.
  defp fresh(cards, notes, now) do
    {proposals, kept} = Enum.split_with(notes, &(&1.from_card_id == nil))
    {waiting, decided} = Enum.split_with(kept, &waits?/1)
    decided = Enum.map(decided, & &1.from_card_id) ++ Enum.flat_map(proposals, & &1.from_card_ids)
    new = Enum.reject(cards, &(&1.id in decided))

    case Enum.any?(proposals, &waits?/1) or length(new) < least(proposals, now) do
      true ->
        :none

      false ->
        {new, Enum.filter(waiting, fn note -> Enum.any?(new, &(&1.id == note.from_card_id)) end)}
    end
  end

  defp waits?(note),
    do: note.state == :needs_approval and Enum.any?(note.share_requests, &(&1.state == :open))

  defp least(proposals, now) do
    since = DateTime.add(now, -config(:days), :day)

    case Enum.any?(proposals, &dismissed_since?(&1, since)) do
      true -> config(:again)
      false -> config(:least)
    end
  end

  defp dismissed_since?(%{state: :needs_approval} = note, since),
    do:
      Enum.any?(
        note.share_requests,
        &(&1.state == :kept_narrow and DateTime.after?(&1.decided_at, since))
      )

  defp dismissed_since?(_note, _since), do: false

  defp proposed(:none, _step_id), do: []

  defp proposed({[newest | _older] = cards, waiting}, step_id) do
    {text, model, cost} = cards |> Enum.map(&Lesson.reason(&1.answer)) |> words(newest.site_id)

    %{
      site_id: newest.site_id,
      run_id: newest.run_id,
      cards: cards,
      step_id: step_id,
      ask_id: newest.step_id,
      text: text,
      model: model,
      cost: cost
    }
    |> Lesson.propose(waiting)
    |> case do
      {:ok, note} -> [note]
      :none -> []
    end
  end

  # The newest reason stands wherever the model did not say something better: the words, the model that wrote
  # them and what it cost.
  defp words([newest | _older] = reasons, site_id) do
    said = reasons |> Enum.take(@most_reasons) |> Enum.map_join("\n", &("- " <> one_line(&1)))

    with [] <- PrivateShapes.shapes(said),
         nil <- site_id |> Writer.line() |> Writer.held(),
         {:ok, %{answer: %{"lesson" => lesson}, model: model, usage: usage}}
         when is_binary(lesson) <- asked(said, site_id),
         lesson = one_line(lesson),
         true <- lesson != "" and String.length(lesson) <= @longest,
         [] <- PrivateShapes.shapes(lesson) do
      {lesson, model, Writer.cost(usage)}
    else
      _no_answer -> {newest, nil, nil}
    end
  end

  defp asked(reasons, site_id) do
    MishkaAutomation.ask(%{
      site_id: site_id,
      private: true,
      by_itself: true,
      job: Writer.job(),
      name: gettext("A lesson from what people refused"),
      instructions: @instructions,
      prompt: @prompt,
      values: %{reasons: reasons},
      schema: @schema,
      timeout_ms: config(:timeout)
    })
  end

  defp one_line(text), do: text |> String.split() |> Enum.join(" ")

  defp config(key),
    do:
      @usual
      |> Keyword.merge(Application.get_env(:mishka_automation, __MODULE__, []))
      |> Keyword.fetch!(key)
end
