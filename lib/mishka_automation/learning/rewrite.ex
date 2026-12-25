# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Rewrite do
  @moduledoc """
  "Make it part of the prompt" (#339): an active lesson becomes the last line of the instructions of the
  step it came from, in the draft of its workflow.

  The instructions are a step's standing words, sent first and as written
  (`MishkaAutomation.AI.StepType.CallFields`), so nothing a lesson says is read as a placeholder. Only the
  draft changes: its examples are asked and a person publishes it, as after any other change
  (`MishkaAutomation.Evals.Publish`).

    * `offer/2` is what the page shows before anybody saves: the instructions with the lesson in them.
    * `save/3` writes what the person made of them into that step of the draft, as the person, unless
      the draft changed since the offer.

  `MishkaAutomation.Learning.Wording` lets a model work the lesson in instead of adding it as a line.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Evals.Provide
  alias MishkaAutomation.{KnowledgeNote, Scope, Workflow}
  alias MishkaAutomation.Workflow.States

  @key "instructions"
  @most 20_000

  @typedoc "What a person is asked to save; `stamp` is the draft it was made from (`draft_revision`), `before` the instructions and `prompt` the prompt the step has there."
  @type offer :: %{
          workflow_id: String.t(),
          workflow: String.t(),
          step_id: String.t(),
          step: String.t(),
          stamp: non_neg_integer(),
          lesson: String.t(),
          before: String.t(),
          prompt: String.t(),
          instructions: String.t()
        }

  @doc "How long instructions may be, in letters."
  @spec most() :: pos_integer()
  def most, do: @most

  @doc """
  The instructions of the step the active lesson `id` came from, with the lesson as their last line. `:none`
  when the lesson has no such step or `actor` may not change its workflow; a sentence when the step is gone from the
  draft, or says it already. Two reads.
  """
  @spec offer(String.t(), map()) :: {:ok, offer()} | {:error, String.t()} | :none
  def offer(id, %{site_id: site_id} = actor) do
    with %{current_version: %{text: text}} = lesson <- lesson(id, actor),
         %Workflow{} = workflow <- workflow(lesson.about_workflow_id, actor),
         true <-
           Ash.can?({workflow, :save_draft, %{draft: workflow.draft}}, actor, tenant: site_id),
         {:ok, step} <- step(workflow, lesson.about_step_id),
         {:ok, instructions} <- with_lesson(step, text) do
      {:ok,
       %{
         workflow_id: workflow.id,
         workflow: workflow.name,
         step_id: step["id"],
         step: step["name"] || step["id"],
         stamp: workflow.draft_revision,
         lesson: text,
         before: instructions(step),
         prompt: prompt(step),
         instructions: instructions
       }}
    else
      {:error, sentence} -> {:error, sentence}
      _none -> :none
    end
  end

  defp lesson(id, actor) do
    KnowledgeNote
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: actor.site_id)
    |> Ash.Query.filter(
      id == ^id and kind == :lesson and state == :fresh and not is_nil(about_workflow_id) and
        not is_nil(about_step_id)
    )
    |> Ash.Query.load(current_version: [:text])
    |> Ash.read_one!()
  end

  defp workflow(id, actor) do
    Workflow
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: actor.site_id)
    |> Ash.Query.filter(id == ^id and state != :archived)
    |> Ash.read_one!()
  end

  defp step(%{draft: %{"steps" => steps}}, id) when is_list(steps) do
    types = Provide.step_types()

    case Enum.find(steps, &(&1["id"] == id and &1["type"] in types)) do
      nil -> gone()
      step -> {:ok, step}
    end
  end

  defp step(_no_steps, _id), do: gone()

  defp gone,
    do: {:error, gettext("The step it came from is no longer in the draft of its workflow.")}

  defp with_lesson(step, lesson) do
    now = instructions(step)
    said = plain_words(now <> "\n" <> prompt(step))

    case String.contains?(said, plain_words(lesson)) do
      true -> {:error, gettext("The draft of its step says it already.")}
      false -> {:ok, String.trim_leading(now <> "\n" <> String.trim(lesson))}
    end
  end

  defp instructions(step), do: String.trim_trailing(to_string(step["settings"][@key]))

  defp prompt(step), do: to_string(step["settings"]["prompt"])

  defp plain_words(text), do: text |> String.downcase() |> String.split() |> Enum.join(" ")

  @doc """
  Writes `instructions` into the step of an `offer/2` in the draft of its workflow, as `actor`. Refused
  with a sentence when the draft changed since, or when `actor` may not.
  """
  @spec save(map(), String.t(), map()) :: {:ok, Workflow.t()} | {:error, String.t()}
  def save(%{workflow_id: id, step_id: step_id, stamp: stamp}, instructions, actor) do
    with %Workflow{draft_revision: ^stamp} = workflow <- workflow(id, actor),
         {:ok, _step} <- step(workflow, step_id),
         draft = put(workflow.draft, step_id, instructions),
         {:ok, saved} <-
           Scope.update(workflow, :save_draft, %{draft: draft, stamp: stamp}, actor) do
      {:ok, saved}
    else
      %Workflow{} -> {:error, moved()}
      nil -> {:error, gettext("Its workflow is gone, or it is not one you may change.")}
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, error} -> {:error, States.message(error)}
    end
  end

  defp moved,
    do:
      gettext(
        "Somebody changed the draft meanwhile, so nothing was saved. Close this and open it again."
      )

  defp put(draft, step_id, instructions) do
    Map.update!(draft, "steps", fn steps ->
      Enum.map(steps, fn
        %{"id" => ^step_id} = step ->
          Map.update(
            step,
            "settings",
            %{@key => instructions},
            &Map.put(&1 || %{}, @key, instructions)
          )

        step ->
          step
      end)
    end)
  end
end
