# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.NetTest do
  @moduledoc "Which addresses a step may never reach (`MishkaAutomation.StepType.Net`)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.StepType.Net

  doctest Net

  test "an IPv6 address that carries an IPv4 one is read as the one it carries" do
    for {address, private?} <- [
          {"::ffff:127.0.0.1", true},
          {"::ffff:8.8.8.8", false},
          {"::7f00:1", true},
          {"64:ff9b::a00:5", true},
          {"64:ff9b::808:808", false},
          {"64:ff9b:1::808:808", true},
          {"2002:c0a8:1::1", true},
          {"2002:808:808::1", false},
          {"2606:2800:21f::1", false},
          {"fec0::1", true}
        ] do
      {:ok, ip} = address |> String.to_charlist() |> :inet.parse_address()
      assert Net.private?(ip) == private?, address
    end
  end
end
