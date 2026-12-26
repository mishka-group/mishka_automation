# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KeepWish do
  @moduledoc """
  A new workflow started with `describe` (#325): the sentence of what it should do (`wish`) is kept
  as the first message of the talk about it (`MishkaAutomation.AssistantMessage`), in the workflow's
  own transaction, so one is never there without the other. A key or a secret in it is hidden first,
  as in every message (`MishkaAutomation.AssistantMessage.words/1`).

  No model is asked here: the builder's page of the person who wrote it sends the message
  (`MishkaAutomation.Drafter`). A site where nobody can draft refuses the workflow under "How do you
  want to start?" with what is missing, and so does a call of an agent, whose words are not the
  person's: it drafts with `workflows.apply` itself. Any other start does nothing, whatever `wish`
  holds.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{AssistantMessage, Drafter}
  alias MishkaAutomationWeb.Builder.WorkflowKind

  @shortest 10
  @one_line 200

  @doc """
  The sentence `wish` as "What it does, in one sentence" holds it: one line of at most #{@one_line}
  letters, cut after a whole word, a secret in it hidden (`MishkaAutomation.AssistantMessage.words/1`).
  nil when there is nothing to say.
  """
  @spec sentence(term()) :: String.t() | nil
  def sentence(wish) do
    case AssistantMessage.words(wish) do
      {:ok, text} -> text |> String.split() |> Enum.join(" ") |> one_line()
      {:error, _nothing} -> nil
    end
  end

  defp one_line(text) do
    case String.length(text) <= @one_line do
      true -> text
      false -> (text |> String.slice(0, @one_line - 1) |> String.replace(~r/\s+\S*$/u, "")) <> "…"
    end
  end

  @impl true
  def change(changeset, _opts, %{actor: person}) do
    case {Changeset.get_argument(changeset, :start_with), changeset.context} do
      {"describe", %{shared: %{hub: _agent}}} -> worded(changeset, nil)
      {"describe", _a_page} -> changeset |> worded(person) |> drafted()
      _another_start -> changeset
    end
  end

  defp worded(changeset, %{id: person_id}) do
    with {:ok, text} <- changeset |> Changeset.get_argument(:wish) |> AssistantMessage.words(),
         {:long_enough, true} <- {:long_enough, String.length(text) >= @shortest} do
      Changeset.after_action(changeset, &kept(&1, &2, text, person_id))
    else
      {:long_enough, false} ->
        refused(changeset, :wish, gettext("Say it in one or two sentences."))

      {:error, sentence} ->
        refused(changeset, :wish, sentence)
    end
  end

  defp worded(changeset, _nobody),
    do: refused(changeset, :start_with, gettext("Only a person can describe a workflow."))

  defp drafted(changeset) do
    case Drafter.ready(changeset.tenant) do
      :ok -> changeset
      :none -> refused(changeset, :start_with, gettext("Nothing on this site drafts a workflow."))
      {:error, sentence} -> refused(changeset, :start_with, sentence)
    end
  end

  defp refused(changeset, field, message),
    do: Changeset.add_error(changeset, field: field, message: message)

  defp kept(_changeset, workflow, text, person_id) do
    subject = %{kind: WorkflowKind.key(), id: workflow.id, site_id: workflow.site_id}

    with {:ok, _message} <- AssistantMessage.said(subject, person_id, %{text: text}),
         do: {:ok, workflow}
  end
end
