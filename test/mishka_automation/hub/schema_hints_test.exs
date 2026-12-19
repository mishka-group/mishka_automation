# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SchemaHintsTest do
  @moduledoc """
  What `describe_tool` says of a tool's inputs from what its resource already declares, with no
  query (`MishkaAutomation.Hub.Limits`, `MishkaAutomation.Hub.Hints`): Ash's `match` as a
  `pattern`, defaults, what a save does to a value, rules over fields and one example call; and
  that a guarded_struct field and its Ash attribute never say two different things.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.{Hints, Limits, Tool}
  alias MishkaAutomation.Test.HubPost.{Drifted, Post}

  defp schema(resource, action) do
    {:ok, tool} =
      Tool.builder(%{name: "hub_test:post:#{action}", resource: resource, action: action})

    {tool, Tool.schema(tool)}
  end

  defp inputs(schema), do: schema["properties"]["input"]["properties"]

  describe "the input schema" do
    test "an Ash match is a pattern and a create's literal defaults are said" do
      {_tool, schema} = schema(Post, :create)
      inputs = inputs(schema)

      assert inputs["mode"]["pattern"] == "^(quick|full)$"
      assert inputs["mode"]["default"] == "quick"
      assert inputs["status"]["default"] == "draft"
      refute Map.has_key?(inputs["tags"], "default")
    end

    test "an update says no attribute default, as the update does not apply one" do
      {_tool, schema} = schema(Post, :update)
      refute Map.has_key?(inputs(schema)["status"], "default")
    end

    test "guarded_struct's regex, time and save rules reach the field they belong to" do
      inputs = Post |> schema(:create) |> elem(1) |> inputs()

      assert inputs["code"]["pattern"] == "^[a-z]+$"
      assert inputs["published_at"]["description"] =~ Limits.note(:past_datetime)
      assert inputs["title"]["description"] =~ "spaces squished"
      assert inputs["body"]["description"] =~ "only allowed HTML kept"
      assert inputs["tags"]["description"] =~ "repeats dropped"
      assert inputs["slug"]["description"] =~ "URL-safe"
      refute inputs["status"]["description"]
    end

    test "a regex only PCRE reads is left unsaid rather than said wrong" do
      assert Limits.pattern(~r/^[a-z]+$/) == "^[a-z]+$"

      for regex <- [~r/\Aabc\z/, ~r/abc/i, ~r/[[:alpha:]]+/],
          do: refute(Limits.pattern(regex), inspect(regex))
    end
  end

  describe "rules and an example" do
    test "a rule over two fields and a time rule are said once, named by their field" do
      rules = Hints.rules(Post, :create)

      assert "status: A published post needs published_at." in rules
      assert "starts_at: The start must be ahead." in rules
      refute Enum.any?(rules, &(&1 =~ "at most"))
      assert length(rules) == length(Enum.uniq(rules))
    end

    test "the example call holds each required input with a value the schema takes" do
      {tool, schema} = schema(Post, :create)
      answer = Hints.put(%{}, tool, schema)

      assert %{"input" => %{"title" => title, "slug" => "my-first-post"}} = answer["example"]
      assert is_binary(title) and String.length(title) <= 200
    end

    test "an update's example names the record and one field to change" do
      {tool, schema} = schema(Post, :update)

      assert %{"id" => "<id from a read>", "input" => %{"title" => _title}} =
               Hints.put(%{}, tool, schema)["example"]
    end

    test "a tool with nothing to say answers as before" do
      assert Hints.put(%{"name" => "x"}, %Tool{name: "x", resource: nil}, %{}) == %{"name" => "x"}
    end
  end

  describe "guarded_struct and Ash agree" do
    test "each way the two can disagree is found" do
      found = Drifted |> Limits.drift() |> Map.new(fn {field, what, _said} -> {field, what} end)

      assert found == %{language: :max_len, kind: :enum, count: :min_len, note: :required}
    end

    test "no resource this suite loads says two different things for one field" do
      resources =
        for app <- [:mishka_cms_core, :mishka_cms_builder, :mishka_automation],
            module <- Application.spec(app, :modules) || [],
            not String.starts_with?(inspect(module), "MishkaAutomation.Test."),
            Code.ensure_loaded?(module),
            Ash.Resource.Info.resource?(module),
            do: module

      assert length(resources) > 50

      assert for(resource <- resources, drift <- Limits.drift(resource), do: {resource, drift}) ==
               []
    end
  end
end
