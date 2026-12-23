# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ToolInputsTest do
  @moduledoc """
  What a tool takes as fields of its Try it (#321, `MishkaAutomation.Hub.Page.ToolInputs`): each
  schema's control, the needed ones first and marked, and what is refused before a call.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Hub.{Catalog, Tool}
  alias MishkaAutomation.Hub.Page.ToolInputs

  defp outside(properties, required \\ []) do
    %Tool{
      name: "outside:docs:ask",
      resource: MishkaAutomation.HubServer,
      server_id: Ecto.UUID.generate(),
      input_schema: %{
        "type" => "object",
        "properties" => properties,
        "required" => required
      }
    }
  end

  test "each schema gets its control, the needed ones first" do
    tool =
      outside(
        %{
          "repoName" => %{"anyOf" => [%{"type" => "string"}, %{"type" => "array"}]},
          "question" => %{"type" => "string", "description" => "What to\n ask."},
          "limit" => %{"type" => ["integer", "null"]},
          "deep" => %{"type" => "boolean", "default" => true},
          "lang" => %{"type" => "string", "enum" => ["en", "de"]},
          "where" => %{"type" => "object"},
          "a[b]" => %{"type" => "string"}
        },
        ["repoName", "question"]
      )

    keys = ToolInputs.keys(tool)
    assert Enum.map(keys, & &1[:name]) == ~w(question repoName deep lang limit where)
    assert Enum.map(keys, & &1[:type]) == ~w(text json select select number json)a
    assert Enum.map(keys, & &1[:required]) == [true, true, false, false, false, false]
    assert %{placeholder: "What to ask."} = Map.new(hd(keys))
  end

  test "a hint keeps the words and drops the code: its marks, modules and functions" do
    for {text, hint} <- [
          {"One of `:daily` or `weekly`: how often", "One of daily or weekly: how often"},
          {"The settings, by path (see `MyApp.Settings.Schema`)", "The settings, by path"},
          {"Uploads it takes, one per `allow_upload/3` it calls", "Uploads it takes"},
          {"Its text (at most 20 letters); `text/1` cuts it.", "Its text (at most 20 letters)"},
          {"`MyApp.Thing`", nil},
          {"24/7, or 1/2 of a day. See example.com", "24/7, or 1/2 of a day. See example.com"}
        ],
        do: assert(ToolInputs.said(%{"description" => text}) == hint)
  end

  test "no field of any tool of the site shows a code mark, a module or a function in its hint" do
    hints =
      for tool <- Catalog.site_known(create_site!().id),
          key <- ToolInputs.keys(tool),
          hint = key[:placeholder],
          do: {tool.name, key[:name], hint}

    assert hints != []

    assert Enum.filter(hints, fn {_tool, _field, hint} ->
             hint =~ ~r{`|[A-Z]\w+\.[A-Z]\w+|[a-z_]\w*/\d\b|(^|\s):[a-z]}
           end) == []
  end

  test "a long list of choices is searched" do
    many = for n <- 1..21, do: "choice #{n}"
    [key] = ToolInputs.keys(outside(%{"pick" => %{"enum" => many}}))
    assert key[:mode] == :search
    [key] = ToolInputs.keys(outside(%{"pick" => %{"enum" => tl(many)}}))
    assert key[:mode] == nil
  end

  test "what was typed becomes the schema's kinds; what was left empty is not sent" do
    tool =
      outside(%{
        "repo" => %{"anyOf" => [%{"type" => "string"}, %{"type" => "array"}]},
        "deep" => %{"type" => "boolean"},
        "level" => %{"enum" => [1, 2]},
        "code" => %{"type" => ["string", "array"]},
        "free" => %{},
        "left" => %{"type" => "string"}
      })

    typed = %{
      "repo" => ["a/b", "c/d"],
      "deep" => "false",
      "level" => "2",
      "code" => 42,
      "free" => 7,
      "nobody" => "x"
    }

    assert {:ok, args} = ToolInputs.read(tool, typed)

    assert args == %{
             "repo" => ["a/b", "c/d"],
             "deep" => false,
             "level" => 2,
             "code" => "42",
             "free" => 7
           }
  end

  test "each refused field has its sentence" do
    tool =
      outside(
        %{
          "question" => %{"type" => "string"},
          "limit" => %{"type" => "integer", "minimum" => 1, "maximum" => 9},
          "more" => %{"type" => "integer", "minimum" => 1, "maximum" => 9},
          "count" => %{"type" => "integer"},
          "tags" => %{"type" => "array"},
          "where" => %{"type" => "object"},
          "lang" => %{"enum" => ["en"]}
        },
        ["question"]
      )

    typed = %{
      "limit" => 0,
      "more" => 10,
      "count" => 1.5,
      "tags" => "a, b",
      "where" => "here",
      "lang" => "xx"
    }

    assert {:error, refused} = ToolInputs.read(tool, typed)

    assert Map.new(refused, &{&1.field, &1.message}) == %{
             "question" => "question is required.",
             "limit" => "limit is at least 1.",
             "more" => "more is at most 9.",
             "count" => "count must be a whole number.",
             "tags" => ~s(tags must be a list, such as ["a", "b"].),
             "where" => ~s(where must be an object, such as {"name": "value"}.),
             "lang" => "Pick one of the offered options."
           }
  end

  test "a CMS tool's own arguments go under input, a record's id beside them" do
    tool = Enum.find(Catalog.tools(), &(&1.name == "automation:project:update"))
    assert %Tool{} = tool
    id = Ecto.UUID.generate()
    assert [%{name: "id", needed?: true} | own] = ToolInputs.of(tool)
    assert "name" in Enum.map(own, & &1.name)

    assert ToolInputs.read(tool, %{"id" => id, "name" => "Docs"}) ==
             {:ok, %{"id" => id, "input" => %{"name" => "Docs"}}}
  end

  test "a schema that is no object takes nothing" do
    for schema <- [%{}, %{"type" => "object"}, %{"properties" => []}],
        do: assert(ToolInputs.keys(%{outside(%{}) | input_schema: schema}) == [])
  end
end
