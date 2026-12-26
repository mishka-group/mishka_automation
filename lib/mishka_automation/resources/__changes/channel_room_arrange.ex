# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelRoomArrange do
  @moduledoc """
  A person arranges a room of a chat (`MishkaAutomation.ChannelRoom`, `:arrange`): `paused` holds it,
  from now, or lets it go on, and then what waited there is told and sent at once.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.{ChannelDelivery, ChannelEvent}

  @impl true
  def change(%{data: %{paused_at: paused_at}} = changeset, _opts, _context) do
    case {Changeset.get_argument(changeset, :paused), paused_at} do
      {true, nil} -> Changeset.force_change_attribute(changeset, :paused_at, DateTime.utc_now())
      {false, %DateTime{}} -> goes_on(changeset)
      _as_it_is -> changeset
    end
  end

  defp goes_on(changeset) do
    changeset
    |> Changeset.force_change_attribute(:paused_at, nil)
    |> Changeset.after_transaction(fn
      _changeset, {:ok, room} ->
        AshOban.schedule(ChannelEvent, :tell)
        AshOban.schedule(ChannelDelivery, :send)
        {:ok, room}

      _changeset, refused ->
        refused
    end)
  end
end
