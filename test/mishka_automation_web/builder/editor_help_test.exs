# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.EditorHelpTest.Dotted do
  @moduledoc false
  use MishkaAutomation.ScriptLanguage,
    key: "test.dotted",
    label: "Dotted",
    summary: "Writes paths as they are.",
    editor: "text",
    isolation: :in_vm,
    permissions: ~w(admin:dashboard:automation:script_dotted admin:api:automation:script_dotted)

  @impl true
  def check(_code), do: :ok
end

defmodule MishkaAutomationWeb.Builder.EditorHelpTest.Arrows do
  @moduledoc false
  use MishkaAutomation.ScriptLanguage,
    key: "test.arrows",
    label: "Arrows",
    summary: "Writes paths with arrows.",
    editor: "text",
    isolation: :in_vm,
    permissions: ~w(admin:dashboard:automation:script_arrows admin:api:automation:script_arrows)

  @impl true
  def check(_code), do: :ok

  @impl true
  def path(path), do: String.replace(path, ".", "->")
end

defmodule MishkaAutomationWeb.Builder.EditorHelpTest.Languages do
  @moduledoc false
  alias MishkaAutomationWeb.Builder.EditorHelpTest.{Arrows, Dotted}

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [Dotted, Arrows]}}
end

defmodule MishkaAutomationWeb.Builder.EditorHelpTest do
  @moduledoc """
  The help of the builder's code boxes (#449): a Lua step's box, a Done when and a loop offer the
  values of "+ Value from a step" and the place's own names, written the language's way, never a
  value of a setting, at most 300 of them.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest

  alias MishkaAutomation.ScriptLanguage.Lua
  alias MishkaAutomation.ScriptLanguages
  alias MishkaAutomationWeb.Builder.{Document, EditorHelp, Values}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.States.EditorSessionState

  # A setting's value, which no help may carry.
  @value "never-in-the-help"

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "first", "name" => "First", "x" => 40, "y" => 40},
      %{
        "key" => "each",
        "name" => "Each",
        "x" => 420,
        "y" => 40,
        "mode" => "for_each",
        "rules" => %{
          "items" => "steps.fetch.output.body",
          "join" => "script",
          "join_options" => %{"expression" => "ok > 0"}
        }
      },
      %{"key" => "last", "name" => "Last", "x" => 800, "y" => 40}
    ],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "first",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{
          "url" => "https://example.com/" <> @value
        }
      },
      %{
        "id" => "inner",
        "group" => "each",
        "type" => "script.lua",
        "name" => "Inner",
        "settings" => %{"code" => "return 1"}
      },
      %{
        "id" => "tail",
        "group" => "last",
        "type" => "script.lua",
        "name" => "Tail",
        "settings" => %{"code" => "return 2"}
      }
    ],
    "pipes" => [
      %{"from" => "first", "to" => "each"},
      %{"from" => "each", "to" => "last"},
      %{
        "from" => "last",
        "to" => "last",
        "kind" => "script_loop",
        "script" => "round < 1",
        "label" => "Redo",
        "tone" => "loop",
        "max_visits" => 2
      }
    ],
    "metadata" => %{"placed" => true}
  }

  defp graph(draft \\ @draft) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    graph
  end

  defp labels(help), do: Enum.map(help.entries, & &1.label)

  defp written(graph, id),
    do: graph |> Values.earlier(id) |> Enum.map(&("input()." <> Lua.path(&1.path)))

  defp script_help(graph, id),
    do: :script |> EditorHelp.place(graph, id) |> EditorHelp.entries(nil, nil)

  describe "what a box offers" do
    test "a script step's values are those of Values.earlier, item only in a For each, round only in a loop" do
      graph = graph()

      inner = labels(script_help(graph, "inner"))
      assert Enum.sort(written(graph, "inner") -- inner) == []
      assert "input().item" in inner
      assert "input().index" in inner
      refute "input().round" in inner

      tail = labels(script_help(graph, "tail"))
      assert Enum.sort(written(graph, "tail") -- tail) == []
      refute "input().item" in tail
      assert "input().round" in tail
      assert "log" in tail

      for label <- tail, String.starts_with?(label, "input()."), label != "input().round" do
        assert label in written(graph, "tail")
      end
    end

    test "each entry says its kind, a line with an example and the step it comes from" do
      %{entries: entries, cut?: false} = script_help(graph(), "tail")

      for entry <- entries do
        assert %{detail: detail, info: info, section: %{name: name, rank: rank}} = entry
        assert is_binary(detail) and is_binary(info) and is_binary(name) and is_integer(rank)
      end

      assert %{detail: "number", info: info, section: %{name: "Fetch", rank: 1}} =
               Enum.find(entries, &(&1.label == "input().steps.fetch.output.status"))

      assert info =~ "input().steps.fetch.output.status > 10"
    end

    test "a loop reads the steps up to its group by name, a Done when only its counts" do
      graph = graph()
      loop = :loop |> EditorHelp.place(graph, "last") |> EditorHelp.entries(nil, nil)

      assert "steps.fetch.output.status" in labels(loop)
      assert "steps.tail.output.result" in labels(loop)
      assert "round" in labels(loop)
      refute Enum.any?(labels(loop), &String.starts_with?(&1, "steps.inner"))
      refute "item" in labels(loop)

      done = :expression |> EditorHelp.place(graph, "each") |> EditorHelp.entries(nil, nil)
      assert labels(done) == ~w(total needed ok refused failed open)
    end

    test "past 300 names the nearest steps are kept and it says so" do
      many =
        for n <- 1..110 do
          %{
            "id" => "h#{n}",
            "group" => "first",
            "type" => "http",
            "name" => "H#{n}",
            "settings" => %{"url" => "https://example.com"}
          }
        end

      last = %{"id" => "tail", "group" => "last", "type" => "script.lua", "name" => "Tail"}

      draft = %{
        @draft
        | "groups" => [hd(@draft["groups"]), List.last(@draft["groups"])],
          "steps" => many ++ [last],
          "pipes" => [%{"from" => "first", "to" => "last"}]
      }

      help = script_help(graph(draft), "tail")

      assert %{cut?: true} = help
      assert length(help.entries) == EditorHelp.cap()
      assert "input().steps.h110.output.status" in labels(help)
      refute Enum.any?(labels(help), &String.starts_with?(&1, "input().steps.h1."))
      assert "input().input" in labels(help)

      box =
        render_component(&UIAdapter.textarea/1,
          id: "code",
          name: "form[code]",
          value: "return 1",
          extra: %{code: "lua", completions: :script},
          state: %{defaults: %{completions: %{script: help}}}
        )

      assert box =~ ~s(data-testid="code-help-cut")
    end

    test "the Add a loop window offers the values of the group picked to leave" do
      graph = graph()
      places = Map.new(~w(first last), &{&1, EditorHelp.place(:loop, graph, &1)})

      offered = fn from ->
        box =
          render_component(&UIAdapter.textarea/1,
            id: "script",
            name: "form[script]",
            value: "",
            extra: %{code: "lua", completions: :loop},
            state: %{defaults: %{help: %{loop: {:from, places}}, from: from}}
          )

        box
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-completions]")
        |> LazyHTML.attribute("data-completions")
        |> hd()
      end

      refute offered.("first") =~ "steps.tail."
      assert offered.("last") =~ "steps.tail."
    end
  end

  describe "a value's path in a language" do
    test "Lua counts a list from 1 and brackets a name it cannot write" do
      assert Lua.path("steps.fetch.output.items.0.name") ==
               "steps.fetch.output.items[1].name"

      assert Lua.path("steps.end.output.a-b") == ~s(steps["end"].output["a-b"])
    end

    test "a plugin's language writes its own way, and without path/1 the path stands" do
      plug_in(
        :script_languages,
        MishkaAutomationWeb.Builder.EditorHelpTest.Languages
      )

      assert ScriptLanguages.path("test.dotted", "steps.a.output.0") == "steps.a.output.0"
      assert ScriptLanguages.path("test.arrows", "steps.a.output.0") == "steps->a->output->0"

      loop = EditorHelp.place(:loop, graph(), "last")

      assert "steps->fetch->output->status" in labels(
               EditorHelp.entries(loop, "test.arrows", nil)
             )

      assert "steps.fetch.output.status" in labels(EditorHelp.entries(loop, "test.dotted", nil))
    end
  end

  describe "on the page" do
    setup :serve_localhost!

    setup %{site: site} do
      admin = create_admin("help@example.com")
      project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

      workflow =
        create_workflow!(%{name: "Help", project_id: project.id, draft: @draft},
          actor: admin,
          tenant: site.id
        )

      on_exit(fn ->
        for token <- EditorSessionState.tokens(),
            match?({:ok, _session}, DocumentSession.fetch(token)),
            do: DocumentSession.close(token)
      end)

      %{workflow: workflow}
    end

    defp offered(view, scope) do
      [json] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#{scope} [phx-hook=PbCodeEditor][data-language=lua]")
        |> LazyHTML.attribute("data-completions")

      {JSON.decode!(json) |> Enum.map(& &1["label"]), json}
    end

    test "the Lua step, the Done when and the loop boxes are fed from the draft, with no setting's value",
         %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "tail"))
      {labels, json} = offered(view, "#step-setup-tail-form")
      assert "input().steps.fetch.output.status" in labels
      refute json =~ @value

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
      {labels, _json} = offered(view, "[data-testid=group-setup]")
      assert labels == ~w(total needed ok refused failed open)

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      {:ok, session} = DocumentSession.fetch(hd(EditorSessionState.tokens()))
      loop = Enum.find(session.document.edges, &(&1.from == "last" and &1.to == "last"))
      view |> element("#pb-graph") |> render_hook("select", %{"type" => "edge", "id" => loop.id})

      {labels, json} = offered(view, "[data-testid=pipe-setup]")
      assert "steps.tail.output.result" in labels
      assert "round" in labels
      refute json =~ @value
    end
  end
end
