# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.OnlyWhenTest do
  @moduledoc "The \"Only when\" of an event: one condition, several joined with and, and what it refuses."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Triggers.OnlyWhen

  doctest OnlyWhen

  test "every condition joined with and must hold" do
    text = ~s(status is not "verified" and source is "agent" and post.tag is "a and b is c")

    assert OnlyWhen.holds?(text, %{
             "status" => "failed",
             "source" => "agent",
             "post" => %{"tag" => "a and b is c"}
           })

    refute OnlyWhen.holds?(text, %{
             "status" => "verified",
             "source" => "agent",
             "post" => %{"tag" => "a and b is c"}
           })

    refute OnlyWhen.holds?(text, %{"status" => "failed", "source" => "job"})
  end

  test "contains looks inside a text and in a list, joined with the others too" do
    text = ~s(title contains "sale" and status is not "draft" and tags contains "news")
    post = %{"title" => "Summer sale", "status" => "live", "tags" => ["news", "shop"]}

    assert OnlyWhen.holds?(text, post)
    refute OnlyWhen.holds?(text, %{post | "title" => "Summer"})
    refute OnlyWhen.holds?(text, %{post | "status" => "draft"})
    refute OnlyWhen.holds?(text, %{post | "tags" => ["shop"]})
    refute OnlyWhen.holds?(text, Map.delete(post, "title"))

    assert OnlyWhen.parse(~s(title contains "")) == :error
    assert OnlyWhen.parse(~s(title is contains "sale")) == :error
  end

  test "an empty one always holds, and one that cannot be read never does" do
    assert OnlyWhen.holds?(nil, %{})
    assert OnlyWhen.holds?("  ", %{})
    refute OnlyWhen.holds?(~s(status is "a" or source is "b"), %{"status" => "a"})
    assert OnlyWhen.parse(~s(status is "a" and)) == :error
    assert OnlyWhen.parse(~s(and status is "a")) == :error
  end
end
