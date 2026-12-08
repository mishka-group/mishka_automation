# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KeepAnswer do
  @moduledoc """
  Keeps how a card was answered (#30) on its wait's `:answer`: the kind of answer (`approved`,
  `rejected` or `answered`), the kind of reason of a refusal, where it was answered (`admin`
  unless the answer says), how long the run waited, and one sentence of what the run does next (a
  refusal kept as a lesson, `"lesson"` on the answer, says so).
  The answer itself stays the map the step is handed.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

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
    do: gettext("Raised to level %{n}", n: (decision || %{})["to"])

  defp then_text(%{purpose: :level}, :rejected, _answer),
    do: gettext("Refused. The level stays and the reason is in the ledger")

  defp then_text(_wait, kind, answer), do: then_text(kind, answer)

  defp then_text(:approved, _answer), do: gettext("The run went on")

  defp then_text(:rejected, %{"lesson" => true}),
    do: gettext("Stopped. The reason became a lesson to review")

  defp then_text(:rejected, _answer), do: gettext("Stopped. The reason was kept")
  defp then_text(:answered, _answer), do: gettext("The run went on with the answer")
  defp then_text(:changes, _answer), do: gettext("Went back with the words")
end
