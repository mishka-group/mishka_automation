# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Undo do
  @moduledoc """
  The Undo of a page's toasts (`MishkaGervaz.Toast`): `forget/2` takes away the toasts whose Undo no
  longer fits, such as the one of "is off" once the thing was turned on by its own button.
  """

  alias MishkaGervaz.Toast

  @doc """
  Takes away each toast on the page whose `:undo` term `stale?` answers true for; a toast with no
  Undo stays.
  """
  @spec forget(Phoenix.LiveView.Socket.t(), (term() -> as_boolean(term()))) ::
          Phoenix.LiveView.Socket.t()
  def forget(socket, stale?) when is_function(stale?, 1) do
    socket.assigns
    |> Map.get(:gervaz_toasts, [])
    |> Enum.filter(&(not is_nil(&1.undo) and stale?.(&1.undo)))
    |> Enum.reduce(socket, &Toast.dismiss(&2, &1.id))
  end
end
