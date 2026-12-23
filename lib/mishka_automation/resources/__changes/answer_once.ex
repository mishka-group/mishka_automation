# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AnswerOnce do
  @moduledoc """
  Holds a card (`MishkaAutomation.Wait`'s `:answer` and `:master_answer`) to one answer: the
  update writes only while the card is still open, so of two people who answer the card they both
  read, the database takes the first and the second changes nothing. The action's own
  `attribute_equals(:state, :open)` sees only the card as it was loaded. No query is added.

  The second one's error is a sentence on `:answer`, not the data layer's stale record.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidArgument
  alias MishkaAutomation.Resources.Changes.Helpers

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.filter(expr(state == :open))
    |> Helpers.told_late(&late/0)
  end

  defp late, do: InvalidArgument.exception(field: :answer, message: late_text())

  @doc "What a person is told when the card they answer was answered or ended before."
  @spec late_text() :: String.t()
  def late_text,
    do: gettext("This card is not waiting any more: it was answered or it ended.")
end
