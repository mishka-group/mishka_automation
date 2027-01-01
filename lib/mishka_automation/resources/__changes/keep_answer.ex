# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KeepAnswer do
  @moduledoc """
  Keeps how a card was answered (#30) on its wait's `:answer`: the kind of answer (`approved`,
  `rejected` or `answered`), the kind of reason of a refusal or of a request for changes that names one, where it was answered
  (`admin`, or `chat` and which one, as `in_chat/1` in the changeset's context says: no caller names it), how long the run waited, and one sentence of what the run does next, read from the card
  (`MishkaAutomation.Decisions.Card.then_text/3`: the run went on or stopped, took its path for a
  rejection, or the group counted it). What a plugin then did with it, such as a lesson kept from
  its reason, is said on it once it is done (`MishkaAutomation.Decisions.Answered`,
  `then_text/2`).
  The answer itself stays the map the step is handed.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.StepType.Recover

  @reasons %{
    "wrong" => :wrong,
    "not_now" => :not_now,
    "should_not" => :should_not,
    "other" => :other
  }

  @doc "The context of an answer that a person gives in a chat of `platform`."
  @spec in_chat(String.t()) :: map()
  def in_chat(platform), do: %{automation_answered_in: platform}

  @impl true
  def change(changeset, _opts, _context) do
    answer = Ash.Changeset.get_argument(changeset, :answer) || %{}
    kind = kind(answer)
    chat = changeset.context[:automation_answered_in]
    waited = DateTime.diff(DateTime.utc_now(), changeset.data.inserted_at, :second)

    Ash.Changeset.force_change_attributes(changeset, %{
      answer_kind: kind,
      reason_kind: reason(kind, answer),
      answered_where: if(chat, do: :chat, else: :admin),
      answered_in: chat,
      waited_seconds: max(waited, 0),
      then_text: line(%{changeset.data | answer: answer}, kind, nil)
    })
  end

  # Only `:answer` keeps an answer, and it is never atomic: an atomic update (`:close`) has none.
  @impl true
  def atomic(changeset, _opts, _context), do: {:ok, changeset}

  defp kind(%{"answer" => "approved"}), do: :approved
  defp kind(%{"answer" => "rejected"}), do: :rejected
  defp kind(%{"answer" => "changes"}), do: :changes
  defp kind(_form), do: :answered

  defp reason(:rejected, answer), do: Map.get(@reasons, answer["reason_kind"], :other)
  defp reason(:changes, %{"reason_kind" => kind}), do: @reasons[kind]
  defp reason(_kind, _answer), do: nil

  @doc """
  What followed the answered `card`, as its line says it without its last period, ending with
  `said`, a plugin's own sentence. After a refusal it stands in the place of "The reason was
  kept".
  """
  @spec then_text(map(), String.t()) :: String.t()
  def then_text(card, said), do: line(card, card.answer_kind, String.trim_trailing(said, "."))

  defp line(%{purpose: purpose, decision: decision}, :rejected, said)
       when purpose not in [:alert, :hub, :share, :cap, :extension, :level],
       do: Card.then_text(decision, :rejected, said)

  defp line(card, kind, nil), do: then_line(card, kind)
  defp line(card, kind, said), do: then_line(card, kind) <> ". " <> said

  @doc "What followed the answer `kind` of `card`, as its line says it, with no plugin's words."
  @spec then_line(map(), atom()) :: String.t()
  def then_line(%{purpose: :level, decision: decision}, :approved),
    do: plain("default", gettext_noop("Raised to level {$n}"), n: (decision || %{})["to"])

  def then_line(%{purpose: :alert}, _kind), do: gettext("The alert's card is closed")

  def then_line(%{purpose: :extension}, :rejected),
    do: gettext("The extension was told no, with the reason")

  def then_line(%{purpose: :extension}, _kind), do: gettext("The extension was told")

  def then_line(%{purpose: :hub, decision: %{"tried_on" => page}}, :approved)
      when is_binary(page),
      do: gettext("The call runs once in the window that asked, while it is open")

  def then_line(%{purpose: :hub, decision: %{"tried_on" => page}}, _kind) when is_binary(page),
    do: gettext("The tried call is refused")

  def then_line(%{purpose: :hub}, :approved),
    do: gettext("The agent's call runs when it looks again")

  def then_line(%{purpose: :hub}, _kind), do: gettext("The agent's call is refused")

  def then_line(%{purpose: :share}, :approved),
    do: gettext("Shared. Runs can read the note from now on")

  def then_line(%{purpose: :share}, _kind),
    do: gettext("Kept narrow. The note stays where it is")

  def then_line(%{purpose: :cap}, :answered),
    do: gettext("The cap was raised and model calls go on")

  def then_line(%{purpose: :cap}, _kind), do: gettext("The cap stays as it is")

  def then_line(%{purpose: :level}, :rejected),
    do: gettext("Refused. The level stays and the reason is in the ledger")

  def then_line(%{decision: decision}, :approved), do: Card.then_text(decision, :approved)

  def then_line(card, :answered) do
    case Recover.answered(card) do
      nil -> gettext("The run went on with the answer")
      way -> Recover.then_line(way)
    end
  end

  def then_line(_wait, :changes), do: gettext("Went back with the words")
end
