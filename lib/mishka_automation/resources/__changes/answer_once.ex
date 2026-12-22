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
  alias Ash.Error.Changes.{InvalidArgument, StaleRecord}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.filter(expr(state == :open))
    |> Changeset.after_transaction(&told/2)
  end

  defp told(changeset, {:error, error}) do
    case Ash.Error.to_error_class(error) do
      %{errors: [%StaleRecord{} | _]} -> {:error, late(changeset)}
      _other -> {:error, error}
    end
  end

  defp told(_changeset, answered), do: answered

  defp late(changeset),
    do:
      [field: :answer, message: late_text()]
      |> InvalidArgument.exception()
      |> Ash.Error.to_error_class(changeset: changeset)

  @doc "What a person is told when the card they answer was answered or ended before."
  @spec late_text() :: String.t()
  def late_text,
    do: gettext("This card is not waiting any more: it was answered or it ended.")
end
