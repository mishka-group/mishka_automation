# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.ReadyTest do
  @moduledoc """
  Where an agent that a runner starts is sent for its tools (#24). What a machine lacks is in
  `MishkaAutomationWeb.Coding.DispatchTest`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Dispatch.Ready

  test "the hub is on https" do
    assert Ready.hub_at("https://shop.test") == {:ok, "https://shop.test/mcp/dev"}

    for origin <- [
          "http://shop.test",
          "http://localhost.shop.test",
          "ftp://shop.test",
          "https://",
          ""
        ],
        do: assert({^origin, {:error, _why}} = {origin, Ready.hub_at(origin)})
  end

  test "and on http only on this computer" do
    for host <- ["localhost:4030", "site-a.localhost:4030", "127.0.0.1:4030"],
        do: assert({:ok, "http://" <> _address} = Ready.hub_at("http://" <> host))
  end
end
