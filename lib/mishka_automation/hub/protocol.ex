# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Protocol do
  @moduledoc """
  How the MCP hub speaks to an agent once `MishkaAutomation.Hub.Auth` knows who it is: one module
  answers a signed-in request of a group, picked by the group's `mode`:

    * `:search`: `MishkaAutomation.Hub.Protocol.AshAi`, Ash AI's MCP server with the fixed tools
      only (ADR 0021);
    * `:full`: `MishkaAutomation.Hub.Protocol.Full`, the same server with the caller's own tools
      added to its list (#185).

  Every call either makes still passes `MishkaAutomation.Hub.Call`. Another library can stand
  behind this behaviour later without touching the door.
  """

  alias MishkaAutomation.Hub.{Caller, Group}

  @doc "Answers `conn`, a request of `caller` on `group`; the answer is sent when it returns."
  @callback handle(Plug.Conn.t(), Caller.t(), Group.t()) :: Plug.Conn.t()

  @doc "The protocol that answers `group`."
  @spec for(Group.t()) :: module()
  def for(%Group{mode: :full}), do: MishkaAutomation.Hub.Protocol.Full
  def for(%Group{}), do: MishkaAutomation.Hub.Protocol.AshAi
end
