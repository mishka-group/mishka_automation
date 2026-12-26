# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PlainWordsTest do
  @moduledoc """
  No page shows a name of the code where a person reads: every registered step type, tool, script
  language and permission of Automation has words here, and so has every rule that ships.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hooks.HubDefaultRules
  alias MishkaAutomation.{PlainWords, Plugins, Tools}

  doctest MishkaAutomation.PlainWords

  # What only code writes: an underscore between letters, a dot or a colon with no space after it, a
  # star, or a word with no capital at its start.
  @code ~r/[a-z0-9]_[a-z0-9]|[a-z0-9]\.[a-z]|[a-z0-9*]:[a-z0-9*]|\*|^\s*$|^[a-z]/

  defp coded(names, words) do
    for name <- names,
        said = unmarked(words.(name)),
        said == name or said =~ @code,
        do: {name, said}
  end

  test "every registered step type has a name in words" do
    keys = for module <- Plugins.all(:step_types), do: Plugins.key(module)

    assert length(keys) > 20
    assert coded(keys, &PlainWords.step_type/1) == []
  end

  test "every tool has a name in words" do
    names = for tool <- Tools.all(), do: tool.name

    assert length(names) > 30
    assert coded(names, &PlainWords.tool/1) == []
    assert coded(names, &PlainWords.rule/1) == []
  end

  test "every permission a tool asks for has words" do
    needs = Tools.all() |> Enum.flat_map(& &1.needs) |> Enum.uniq()

    assert needs != []
    assert coded(needs, &PlainWords.permission/1) == []
  end

  test "every permission of Automation has words of its own, not its parts" do
    languages =
      for module <- Plugins.all(:script_languages), do: Plugins.values(module).permissions

    written =
      for path <- Path.wildcard("lib/**/*.ex"),
          [name] <-
            Regex.scan(~r/admin:(?:dashboard|api):automation(?::[a-z_]+|:\*)*/, File.read!(path)),
          do: name

    names = Enum.uniq(List.flatten(languages) ++ written)

    assert "admin:dashboard:automation:*" in names
    assert coded(names, &PlainWords.permission/1) == []

    assert [] ==
             for(
               name <- names,
               said = unmarked(PlainWords.permission(name)),
               said =~ "Automation," or said == "Automation",
               do: {name, said}
             )
  end

  test "a name nothing installed has is made readable" do
    assert PlainWords.step_type("gone_type") == "Gone type"
    assert PlainWords.tool("blog:comment:create_public_reply") == "Create public reply: comment"
    assert PlainWords.tool("tasks.nothing") == "Tasks: nothing"
    assert unmarked(PlainWords.permission("shop:orders")) == "Shop, orders"
  end

  test "a rule says what its star covers, and one name by its own words" do
    assert PlainWords.rule("http") == PlainWords.step_type("http")

    for {pattern, said} <- %{
          "*" => "Every step type and every tool",
          "*:*:*" => "Every step type and every tool",
          "blog:*" => "Everything in Blog",
          "blog:*:*" => "Everything in Blog",
          "outside:shop:*" => "Every tool of the server shop",
          "blog:post*:read" => "Every name like blog, post…, read",
          "de*.run" => "Every name like de…, run",
          "*:blog_post:read" => "Every name like …, blog post, read"
        } do
      assert unmarked(PlainWords.rule(pattern)) == said
    end
  end

  test "every rule the hub ships has words" do
    patterns = for rule <- HubDefaultRules.rules(), do: rule.tool
    assert coded(patterns, &PlainWords.rule/1) == []
  end
end
