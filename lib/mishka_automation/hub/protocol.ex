# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Protocol do
  @moduledoc """
  How the MCP hub speaks to an agent once `MishkaAutomation.Hub.Auth` knows who it is: one module
  answers a signed-in request of a group. Today it is `MishkaAutomation.Hub.Protocol.AshAi`, Ash
  AI's MCP server in search mode (ADR 0021); another protocol (a group's full tool list, #185)
  is one more module, picked by the group's `mode`, and every call it makes still passes
  `MishkaAutomation.Hub.Call`.
  """

  alias MishkaAutomation.Hub.{Caller, Group}

  @doc "Answers `conn`, a request of `caller` on `group`; the answer is sent when it returns."
  @callback handle(Plug.Conn.t(), Caller.t(), Group.t()) :: Plug.Conn.t()

  @doc "The protocol that answers `group`."
  @spec for(Group.t()) :: module()
  def for(%Group{}), do: MishkaAutomation.Hub.Protocol.AshAi
end
