# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AnswerFix do
  @moduledoc """
  "Ask the assistant to fix it" (#358, ADR 0079): from the card of a changed answer (#345,
  `MishkaAutomation.AnswerChange`) a person asks for a draft that reads the new answer.

      {:ok, workflow_id} = AnswerFix.ask(card, person)

  The press keeps one message in the talk about the workflow, in the person's name, as "Describe it"
  does (`MishkaAutomation.Resources.Changes.KeepWish`), and the builder's Assistant tab of that person
  sends it once (`MishkaAutomation.Drafter`). It says which step, which fields are gone, and the fields
  the new answer has with their kinds. **No value of the answer is in it.** A field's name is a word of
  the outside service, so one that does not look like a name is left out. Of a long answer the new ones
  come first, and the rest are named as far as they fit.

  The message is `about` the step and names the run whose card asked (`"fixes"`), and that is what makes
  the answer to it a fix (`of/1`):

    * its try replays what the run was answered (`replay/2`): the changed answer, and those of the other
      steps the sandbox would only write down. Nobody outside is asked;
    * it changes only how the answer is read (`MishkaAutomation.Builder.AnswerFix.Reads`). A change of what
      a step sends, where to, with which connection or who is asked is refused, kept on the answer as
      `"apart"` and shown there: it takes a message of its own.

  It never publishes, and the good answers the step remembers stay as they are: both are the
  person's.

  `offer/2` costs one read for a card that is no such card, and at most six for one that is.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [unmark: 1]

  require Ash.Query

  alias MishkaAutomation.{AnswerChange, AssistantMessage, Drafter, Plugins, Run}
  alias MishkaAutomation.Builder.Subject
  alias MishkaAutomation.Engine.{ChangedAnswers, Data}
  alias MishkaAutomation.Evals.AnswerShape
  alias MishkaAutomation.Evals.Check.AnswerShape, as: Rule
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Builder.WorkflowKind

  # The letters of one list in the message.
  @most 1_500
  # A name, or names joined as a shape writes them: `items[].price`, `rates.*`.
  @name ~r/\A[\p{L}\p{N}_\-.\[\]*]{1,80}\z/u

  @typedoc "What a message is about when it asks for a fix: the step, its name, and the run that asked."
  @type about :: %{String.t() => String.t()}

  @doc """
  Whether `person` can ask for a fix from the open `card`: `:ok`, `{:error, sentence}` when the site's
  assistant cannot answer now, or `:none` for another card, a person who may not change the workflow and
  a site where nobody drafts.
  """
  @spec offer(map(), map()) :: :ok | :none | {:error, String.t()}
  def offer(card, person) do
    with %{} = change <- change(card),
         {:ok, subject} <- subject(change, person) do
      Drafter.ready(subject.site_id)
    else
      _another_card_or_not_theirs -> :none
    end
  end

  @doc """
  Keeps what `person` asks from `card` and answers the workflow whose builder sends it. Pressed twice it
  keeps one message. The error is a sentence.
  """
  @spec ask(map(), map()) :: {:ok, String.t()} | {:error, String.t()}
  def ask(card, person) do
    with {:card, %{} = change} <- {:card, change(card)},
         {:ok, subject} <- subject(change, person),
         :ok <- Drafter.ready(subject.site_id),
         :ok <- kept(subject, change, person) do
      {:ok, subject.id}
    else
      {:card, nil} -> {:error, gettext("This card does not wait any more.")}
      :none -> {:error, gettext("Nothing on this site drafts a workflow.")}
      {:error, sentence} -> {:error, sentence}
    end
  end

  # The change the run of the card asks about, while it is open.
  defp change(%{state: :open, purpose: :review, decision: %{"review" => "checks"}} = card) do
    AnswerChange
    |> Ash.Query.filter(run_id == ^card.run_id and open and not said_no)
    |> Ash.read!(tenant: card.site_id, authorize?: false)
    |> Enum.find(&(&1.step["id"] == card.step_id))
  end

  defp change(_another), do: nil

  defp subject(%{workflow_id: id}, person), do: Subject.open(WorkflowKind.key(), id, person)

  defp kept(subject, %{step: %{"id" => step}, run_id: run_id} = change, person) do
    case newest(subject) do
      %{role: :person, person_id: id, about: %{"step" => ^step, "fixes" => ^run_id}}
      when id == person.id ->
        :ok

      %{state: :working} ->
        {:error,
         gettext("The assistant still works on the message before. Wait for it, or stop it.")}

      _nothing_waits ->
        say(subject, change, person)
    end
  end

  defp newest(subject) do
    AssistantMessage
    |> Ash.Query.for_read(:of_document, %{document_kind: subject.kind, document_id: subject.id})
    |> Ash.Query.limit(1)
    |> Ash.read!(tenant: subject.site_id, authorize?: false, page: false)
    |> List.first()
  end

  defp say(subject, %{step: step, run_id: run_id} = change, person) do
    name = change.step_name || step["id"]
    about = %{"step" => step["id"], "name" => name, "fixes" => run_id}

    with {:ok, answer} <- answered(change),
         {:ok, text} <- step |> wish(name, answer) |> AssistantMessage.words(),
         {:ok, _message} <- AssistantMessage.said(subject, person.id, %{text: text, about: about}) do
      :ok
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _refused} -> {:error, gettext("This could not be asked. Try it again.")}
    end
  end

  # What the outside service answered the run that asked.
  defp answered(%{run_id: run_id, site_id: site_id, step: %{"id" => id}}) do
    with %{} = run <- run(run_id, site_id),
         %{^id => %{"output" => output}} <- steps(run) do
      {:ok, AnswerShape.answer(output)}
    else
      _gone -> {:error, gettext("The answer that changed is not kept any more.")}
    end
  end

  defp wish(step, name, answer) do
    shape = ChangedAnswers.shape(step)
    %{differences: found, new: new} = AnswerShape.differences(shape, answer)
    %{"paths" => paths} = AnswerShape.remember(nil, answer, SiteClock.page_today())
    new_first = Enum.sort_by(paths, &(&1["path"] not in new))

    gettext(
      ~s(The answer of "{$step}" changed, and the workflow still reads the old one.\n\nWhat is different:\n{$changed}\n\nThe fields it has now, the new ones first:\n{$fields}\n\nChange the steps that read it, so that they read the new answer. Change nothing else: the check of "{$step}" stays as it is, because I remember the new answer myself. Then try the draft in the sandbox and tell me what each step did.),
      step: name,
      changed: found |> Enum.map(&{&1.path, Rule.said(&1)}) |> listed(),
      fields: new_first |> Enum.map(&{&1["path"], Rule.kinds(&1["kinds"])}) |> listed()
    )
    |> unmark()
  end

  defp listed(fields) do
    fields
    |> Enum.filter(fn {path, _said} -> path =~ @name end)
    |> Enum.map(fn {path, said} -> "- #{path}: #{said}" end)
    |> Enum.scan({"", 0}, fn line, {_before, letters} -> {line, letters + String.length(line)} end)
    |> Enum.take_while(fn {_line, letters} -> letters <= @most end)
    |> Enum.map_join("\n", fn {line, _letters} -> line end)
  end

  @doc "The fix the answer `message` of the assistant is asked for, or nil for any other answer."
  @spec of(%{optional(atom()) => term()} | nil) :: about() | nil
  def of(%{about: %{"fixes" => run_id, "step" => step} = about})
      when is_binary(run_id) and is_binary(step),
      do: about

  def of(_another), do: nil

  @doc """
  What a try of a fix starts with, from the run whose card asked: its `input`, and as `stand_ins` the
  changed answer and what the run's other steps got from outside, so the draft is tried on the very
  case that stopped it. A step the sandbox runs itself runs, since the fix may have changed it. Nothing
  is replayed of a run of another workflow, nor for a step that is not in `draft` any more.
  """
  @spec replay(about(), map()) :: %{input: map(), stand_ins: map()} | nil
  def replay(%{"fixes" => run_id, "step" => step}, %{id: id, site_id: site_id, draft: draft}) do
    case run(run_id, site_id) do
      %{workflow_id: ^id} = run ->
        %{input: run.input || %{}, stand_ins: run |> steps() |> given(step, draft)}

      _gone_or_another ->
        nil
    end
  end

  defp given(did, changed, draft) do
    for %{"id" => id} = step <- draft["steps"] || [],
        %{"outcome" => outcome, "output" => output} <- [did[id]],
        id == changed or written_down?(step),
        not match?(%{"recorded" => true}, output),
        into: %{},
        do: {id, %{"outcome" => outcome, "output" => output || %{}}}
  end

  # What the sandbox does not do itself: a step that changes something, and one that asks a model.
  defp written_down?(%{"type" => type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        %{effect: effect, kind: kind} = Plugins.values(module)
        effect != :none or kind in [:ai, :agent]

      :error ->
        false
    end
  end

  defp run(id, site_id) do
    Run
    |> Ash.get(id, action: :engine_read, tenant: site_id, authorize?: false)
    |> case do
      {:ok, run} -> run
      {:error, _gone} -> nil
    end
  end

  defp steps(%{data: %{"steps" => %{} = steps}, site_id: site_id}),
    do: Data.resolve(steps, tenant: site_id, authorize?: false)

  defp steps(_not_begun), do: %{}
end
