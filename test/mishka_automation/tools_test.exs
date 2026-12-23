# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ToolsTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation

  doctest MishkaAutomation.Tools

  test "a tool of the CMS is said as a verb and its thing, or by its quoted name" do
    for %{name: name, resource: resource} <- Operation.all(),
        [_app, _thing, action] <- [String.split(name, ":")] do
      case Tools.act(name, resource) do
        {:does, act} -> assert {name, true} == {name, String.starts_with?(act, action <> " a")}
        {:named, said} -> assert {name, true} == {name, said =~ ": "}
      end
    end
  end

  test "an action named after what it lists or answers is no verb" do
    for action <-
          ~w(archived drafts featured history items published related stats status versions) do
      assert {:named, said} = Tools.act("shop:product:" <> action, nil)
      assert said == String.capitalize(action) <> ": product"
    end
  end
end
