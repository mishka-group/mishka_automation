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

  test "an address of a range no public server has is never reached" do
    for address <-
          ~w(192.0.2.1 198.51.100.1 203.0.113.1 192.88.99.1 168.63.129.16 2001:db8::1 2001::1 100::1) do
      {:ok, ip} = address |> String.to_charlist() |> :inet.parse_address()
      assert Net.private?(ip), address
    end
  end

  describe "an address as it is written" do
    test "inside this network is refused before a run, with the sentence the run gives" do
      for url <- [
            "http://localhost:8767",
            "http://shop.localhost/x",
            "http://localhost:8767/orders/{{input.id}}?q={{input.q}}",
            "http://127.0.0.1/x",
            "http://0x7f.1/x",
            "http://10.0.0.5",
            "http://192.168.1.20:8080/x",
            "http://169.254.169.254/latest",
            "http://[::1]:4000/x",
            "http://[fe80::1]/x"
          ] do
        assert {:error, sentence} = Net.fixed_address(url), url
        assert sentence =~ "The address points inside this network"
        asked = String.replace(url, ~r/{{.*?}}/, "1")
        assert Net.request(%{method: "GET", url: asked}) == {:refused, sentence}, url
      end

      assert {:error, _sentence} = Net.fixed_address(" https://LocalHost./x ")
    end

    test "that only a run can judge is left to it, no name looked up" do
      for url <- [
            "https://shop.example.com/x",
            "https://intranet/x",
            "https://localhost.example.com",
            "http://93.184.215.14/x",
            "http://{{input.host}}/x",
            "http://10.0.0.{{input.n}}/x",
            "http://localhost{{input.rest}}/x",
            "{{input.url}}",
            "/orders",
            nil
          ],
          do: assert(Net.fixed_address(url) == :ok, inspect(url))
    end
  end
end
