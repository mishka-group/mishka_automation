# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ValuesTest do
  @moduledoc """
  What a step may read and what it hands on, as the builder shows them (#155): the values of the
  steps before it, its chip "Uses from earlier steps", which names the paths the Publish check
  judges, and its chip "Gives to later steps", read from its type's output.
  """
  use MishkaAutomation.Test.Case, async: false

  setup :automation_site

  alias MishkaAutomationWeb.Builder.{Audit, Document, Values}
  alias MishkaCmsBuilder.Graph

  @draft %{
    "meta" => %{"name" => "Price watch"},
    "triggers" => [
      %{"type" => "manual"},
      %{"type" => "webhook", "key" => "side", "group" => "side"}
    ],
    "groups" => [
      %{"key" => "collect", "name" => "Collect", "x" => 40, "y" => 40},
      %{"key" => "tell", "name" => "Tell", "x" => 400, "y" => 40},
      %{"key" => "side", "name" => "Side", "x" => 40, "y" => 400}
    ],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "collect",
        "type" => "http",
        "name" => "Fetch the price",
        "settings" => %{"url" => "https://example.com"}
      },
      %{
        "id" => "first_note",
        "group" => "tell",
        "type" => "flow.log",
        "name" => "First note",
        "settings" => %{"level" => "info", "message" => "Price {{ steps.fetch.output.body }}"}
      },
      %{
        "id" => "second_note",
        "group" => "tell",
        "type" => "flow.log",
        "name" => "Second note",
        "settings" => %{
          "level" => "info",
          "message" => "{{steps.first_note.output}} for {{input.sku}}"
        }
      },
      %{
        "id" => "aside",
        "group" => "side",
        "type" => "flow.log",
        "name" => "Aside",
        "settings" => %{"level" => "info", "message" => "Side"}
      }
    ],
    "pipes" => [%{"from" => "collect", "to" => "tell"}]
  }

  defp graph(draft) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    graph
  end

  test "a step is offered the trigger's input and what the steps before it give, never a step after it or on another branch" do
    graph = graph(@draft)
    paths = graph |> Values.earlier("second_note") |> Enum.map(& &1.path)

    assert "input" in paths
    assert "run.number" in paths
    assert "steps.fetch.output.status" in paths
    assert "steps.fetch.output.body" in paths
    assert Enum.any?(paths, &String.starts_with?(&1, "steps.first_note.output"))
    refute Enum.any?(paths, &String.starts_with?(&1, "steps.second_note"))
    refute Enum.any?(paths, &String.starts_with?(&1, "steps.aside"))

    first = graph |> Values.earlier("first_note") |> Enum.map(& &1.path)
    refute Enum.any?(first, &String.starts_with?(&1, "steps.first_note"))
    refute Enum.any?(first, &String.starts_with?(&1, "steps.second_note"))

    assert %{from: "Fetch the price", kind: "number"} =
             graph |> Values.earlier("first_note") |> Enum.find(&(&1.path =~ ".status"))
  end

  test "each input the workflow declares is offered by its name, before the whole of it" do
    inputs = [
      %{"name" => "title", "label" => "Title", "type" => "string"},
      %{"name" => "count", "type" => "integer", "help" => "How many"},
      %{"name" => "tags", "type" => "list"},
      %{"name" => ""}
    ]

    values =
      @draft
      |> Map.put("inputs", %{"fields" => inputs})
      |> graph()
      |> Values.earlier("first_note")

    assert [
             %{path: "input.title", kind: "text", doc: "Title"},
             %{path: "input.count", kind: "number", doc: "How many"},
             %{path: "input.tags", kind: "[…]"},
             %{path: "input"},
             %{path: "run.number"} | _steps
           ] = values

    assert Values.words(hd(values)) == "input.title"
  end

  test "Gives to later steps names each field of the step type's output under the step's id" do
    node = Graph.get(graph(@draft), "fetch")

    assert ["steps.fetch.output.status", "steps.fetch.output.headers", "steps.fetch.output.body"] ==
             node |> Values.gives() |> Enum.map(& &1.path)
  end

  describe "what a step's own settings name" do
    @fields [
      %{"name" => "price", "kind" => "number", "needed" => true, "help" => "In euros"},
      %{"name" => "in_stock", "kind" => "yes_no"},
      %{"name" => ""}
    ]

    defp given(type, settings) do
      draft =
        put_in(@draft, ["steps", Access.at(0)], %{
          "id" => "ask",
          "group" => "collect",
          "type" => type,
          "name" => "Ask",
          "settings" => settings
        })

      for %{path: "steps.ask." <> path} = value <-
            draft |> graph() |> Values.earlier("first_note"),
          into: %{},
          do: {path, value}
    end

    test "is offered beside its type's: Extract's fields and an agent's, first" do
      for type <- ["ai.extract", "ai.agent"] do
        given = given(type, %{"prompt" => "Read it", "fields" => @fields})
        assert %{kind: "number", doc: "In euros", from: "Ask"} = given["output.price"]
        assert %{kind: "true | false", doc: nil} = given["output.in_stock"]
        assert %{kind: "text", from: "Ask"} = given["output.model"]
        refute given["output."]
      end
    end

    test "is offered for Classify, Compare models, Generate, a question and a transform" do
      assert %{"output.label" => _, "output.why" => _} = given("ai.classify", %{"labels" => []})
      assert %{"output.winner.text" => %{kind: "text"}} = given("ai.compare", %{})
      assert %{"output.text" => _} = given("ai.generate", %{"prompt" => "Write"})

      form = %{"fields" => [%{"name" => "amount", "label" => "How much", "type" => "integer"}]}
      assert %{"output.amount" => %{kind: "number"}} = given("question", %{"form" => form})

      assert %{"output.count" => _} =
               given("data.transform", %{"set" => %{"count" => %{"length" => "input.items"}}})
    end

    test "is its whole output while its settings name nothing and its type says nothing" do
      assert %{"output" => %{kind: "any"}} = given("data.transform", %{"set" => %{}})
      assert %{"output" => %{kind: "any"}} = given("cms.tool_call", %{"tool" => "blog.posts"})
    end
  end

  test "Uses from earlier steps names each placeholder once, with the step it reads from" do
    graph = graph(@draft)

    assert [
             %{path: "steps.first_note.output", from: "First note"},
             %{path: "input.sku", from: nil}
           ] = Values.uses(graph, Graph.get(graph, "second_note"))
  end

  test "a placeholder reading a step its start's line never passes is the Publish check's finding, and the chip's path",
       %{admin: admin} do
    draft =
      update_in(@draft["steps"], fn steps ->
        Enum.map(steps, fn
          %{"id" => "aside"} = step ->
            put_in(step, ["settings", "message"], "Late {{steps.first_note.output}}")

          step ->
            step
        end)
      end)

    graph = graph(draft)

    found =
      graph
      |> Graph.dump()
      |> Audit.findings(%{actor: admin})
      |> Enum.filter(&(unmarked(&1.rule) == "line_read"))

    assert [%{node: "aside", message: message}] = found
    assert unmarked(message) =~ "Aside reads First note"

    assert [%{path: "steps.first_note.output", from: "First note"}] =
             Values.uses(graph, Graph.get(graph, "aside"))
  end
end
