# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KeepAnswer do
  @moduledoc """
  Keeps how a card was answered (#30) on its wait's `:answer`: the kind of answer (`approved`,
  `rejected` or `answered`), the kind of reason of a refusal, where it was answered (`admin`
  unless the answer says), how long the run waited, and one sentence of what the run does next, read from the card
  (`MishkaAutomation.Decisions.Card.then_text/3`: the run went on or stopped, took its path for a
  rejection, or the group counted it; a refusal kept as a lesson, `"lesson"` on the answer, says
  so).
  The answer itself stays the map the step is handed.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Decisions.Card

  @reasons %{
    "wrong" => :wrong,
    "not_now" => :not_now,
    "should_not" => :should_not,
    "other" => :other
  }

  @impl true
  def change(changeset, _opts, _context) do
    answer = Ash.Changeset.get_argument(changeset, :answer) || %{}
    kind = kind(answer)
    waited = DateTime.diff(DateTime.utc_now(), changeset.data.inserted_at, :second)

    Ash.Changeset.force_change_attributes(changeset, %{
      answer_kind: kind,
      reason_kind: reason(kind, answer),
      answered_where: :admin,
      waited_seconds: max(waited, 0),
      then_text: then_text(changeset.data, kind, answer)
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
  defp reason(_kind, _answer), do: nil

  defp then_text(%{purpose: :level, decision: decision}, :approved, _answer),
    do: plain("default", gettext_noop("Raised to level {$n}"), n: (decision || %{})["to"])

  defp then_text(%{purpose: :alert}, _kind, _answer), do: gettext("The alert's card is closed")

  defp then_text(%{purpose: :hub}, :approved, _answer),
    do: gettext("The agent's call runs when it looks again")

  defp then_text(%{purpose: :hub}, _kind, _answer), do: gettext("The agent's call is refused")

  defp then_text(%{purpose: :share}, :approved, _answer),
    do: gettext("Shared. Runs can read the note from now on")

  defp then_text(%{purpose: :share}, _kind, _answer),
    do: gettext("Kept narrow. The note stays where it is")

  defp then_text(%{purpose: :cap}, :answered, _answer),
    do: gettext("The cap was raised and model calls go on")

  defp then_text(%{purpose: :cap}, _kind, _answer), do: gettext("The cap stays as it is")

  defp then_text(%{purpose: :level}, :rejected, _answer),
    do: gettext("Refused. The level stays and the reason is in the ledger")

  defp then_text(%{decision: decision}, kind, answer) when kind in [:approved, :rejected],
    do: Card.then_text(decision, kind, answer["lesson"] == true)

  defp then_text(_wait, :answered, _answer), do: gettext("The run went on with the answer")
  defp then_text(_wait, :changes, _answer), do: gettext("Went back with the words")
end
