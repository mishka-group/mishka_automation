# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AsShown do
  @moduledoc """
  A yes to an MCP hub card counts only for the record as the card shows it (ADR 0061). Before the
  answer of `MishkaAutomation.Wait`'s `:answer` and `:master_answer` is written, the record is
  looked at once more (`MishkaAutomation.Hub.AskedCard.look_again/1`): when it changed since the card
  was drawn, nothing is answered, the same card says what changed with the values of now, and the
  person reads it again. The look and the new words come before the answer's own transaction, so
  the refusal does not take them back.

  A card that was drawn again by someone else's yes is not the one this person read, and refuses
  the same way. A no, and a card of anything but the hub, is left alone.

  The write itself is held to the record too (`MishkaAutomation.Hub.Seen.run/4`), for what changes
  after the yes. Queries, for a yes to a hub card only: the card, its call, the call's person, and
  the record with its checks as when the card opened.
  """

  use Ash.Resource.Change

  import Ash.Expr

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidArgument
  alias MishkaAutomation.Hub.AskedCard

  @impl true
  def change(%{data: %{purpose: :hub} = card} = changeset, _opts, _context) do
    case Changeset.get_argument(changeset, :answer) do
      %{"answer" => "approved"} ->
        drawn = AskedCard.drawn(card)

        changeset
        |> Changeset.before_transaction(&looked(&1, card))
        |> Changeset.filter(
          expr(fragment("coalesce((? ->> 'drawn')::int, 1)", decision) == ^drawn)
        )

      _no_yes ->
        changeset
    end
  end

  def change(changeset, _opts, _context), do: changeset

  defp looked(%{valid?: false} = changeset, _card), do: changeset

  defp looked(changeset, card) do
    case AskedCard.look_again(card) do
      :as_shown ->
        changeset

      {:changed, sentence} ->
        Changeset.add_error(
          changeset,
          InvalidArgument.exception(field: :answer, message: sentence)
        )
    end
  end
end
