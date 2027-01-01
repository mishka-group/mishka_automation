# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.NodesTest do
  @moduledoc """
  The words a pipe's label draws are the words the canvas makes room for: a loop's name with its
  cap, so the router and Tidy up size its pill for "Redo, at most 3 runs", not for "Redo".
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomationWeb.Builder.{Nodes, WorkflowKind}
  alias MishkaCmsBuilder.Graph.Edge
  alias MishkaCmsBuilder.Graph.Layout
  alias MishkaCmsBuilder.Graph.Scene

  @loop %Edge{
    id: "back",
    from: "call",
    to: "pause",
    label: "Redo",
    tone: :loop,
    max_visits: 3,
    data: %{"name" => "Redo"}
  }

  test "a loop's label text is its name and its cap, and a plain pipe's is its label" do
    assert unmarked(Nodes.label_text(@loop)) == "Redo, at most 3 runs"
    assert unmarked(Nodes.label_text(%{@loop | data: %{}, label: nil})) == "At most 3 runs"

    assert unmarked(Nodes.label_text(%Edge{id: "p", from: "a", to: "b", label: "if ok"})) ==
             "if ok"

    assert Nodes.label_text(%Edge{id: "p", from: "a", to: "b"}) == nil
  end

  test "a loop that fails the run at its cap says so, on the canvas and in the Outline, named or not" do
    fails = %{@loop | data: %{"name" => "Redo", "at_cap" => "fail"}}
    assert unmarked(Nodes.label_text(fails)) == "Redo, at most 3 runs, then fails"

    unnamed = %{fails | data: %{"at_cap" => "fail"}, label: nil}
    assert unmarked(Nodes.label_text(unnamed)) == "At most 3 runs, then fails"

    usual = %{@loop | data: %{"name" => "Redo", "at_cap" => "pipe"}}
    assert unmarked(Nodes.label_text(usual)) == "Redo, at most 3 runs"
  end

  test "a pipe's rule text is the rule its words leave out, for a Lua loop and a condition alike" do
    lua = %{@loop | data: %{"name" => "Redo", "kind" => "script_loop", "script" => "round < 3"}}
    assert unmarked(Nodes.rule_text(lua)) == "while: round < 3"

    assert unmarked(Nodes.rule_text(%{lua | data: Map.delete(lua.data, "name"), label: nil})) ==
             "while: round < 3"

    condition = %{"value" => "steps.check.ok", "is" => "eq", "compared_with" => "yes"}

    named = %Edge{
      id: "p",
      from: "a",
      to: "b",
      label: "Healthy",
      data: %{"kind" => "condition", "name" => "Healthy", "condition" => condition}
    }

    assert unmarked(Nodes.rule_text(named)) == ~s(steps.check.ok == "yes")

    unnamed = %{named | label: ~s(steps.check.ok == "yes"), data: Map.delete(named.data, "name")}
    assert Nodes.rule_text(unnamed) == nil, "its words already are the rule"

    assert Nodes.rule_text(%Edge{id: "p", from: "a", to: "b", data: %{"kind" => "always"}}) ==
             nil

    assert Nodes.rule_text(%Edge{id: "p", from: "a", to: "b"}) == nil
  end

  test "the workflow canvas sizes a loop's label by the text it draws" do
    opts = Scene.options(WorkflowKind)

    assert unmarked(Layout.label_text(@loop, opts)) == "Redo, at most 3 runs"
    assert Layout.label_width(Layout.label_text(@loop, opts)) > Layout.label_width(@loop.label)
  end

  test "the drawn label shows the same text" do
    assert unmarked(render_component(&Nodes.pipe_label/1, edge: @loop)) =~ "Redo, at most 3 runs"
  end

  test "a pipe that joins a group says which, and a cut badge keeps the whole words in its title" do
    meet = %Edge{
      id: "m",
      from: "a",
      to: "b",
      label: "Joins Check the request",
      data: %{"kind" => "meet", "target" => "Check the request"}
    }

    html = render_component(&Nodes.pipe_label/1, edge: meet)
    assert unmarked(html) =~ "Joins Check the request"
    refute unmarked(html) =~ "title="

    long = "Check the request and tell the customer"

    cut = %{
      meet
      | label: MishkaAutomation.PipeKind.Meet.badge(%{}, %{target: long}),
        data: %{"kind" => "meet", "target" => long}
    }

    html = render_component(&Nodes.pipe_label/1, edge: cut)
    assert unmarked(html) =~ ~s(title="Joins #{long}")
    assert unmarked(html) =~ "…"
  end

  test "a chosen pipe with no words shows a quiet Otherwise, an unchosen one nothing" do
    plain = %Edge{id: "p", from: "a", to: "b", data: %{"kind" => "always"}}

    assert render_component(&Nodes.pipe_label/1, edge: plain, selected?: true) =~
             ~r/data-testid="pipe-ghost"[^>]*>\s*Otherwise\s*</

    refute render_component(&Nodes.pipe_label/1, edge: plain, selected?: false) =~ "Otherwise"
  end

  test "the plain pipe beside an answer or a condition has its Otherwise unchosen, and says so" do
    edge = fn id, on, data -> %Edge{id: id, from: "a", to: id, on: on, data: data} end
    plain = edge.("p", nil, %{"kind" => "always"})

    for beside <- [
          edge.("one", "log:complaint", %{"kind" => "success"}),
          edge.("two", nil, %{"kind" => "condition"})
        ] do
      siblings = [beside, plain]
      assert Nodes.label_text(plain, siblings) == "Otherwise"
      assert render_component(&Nodes.pipe_label/1, edge: plain, siblings: siblings) =~ "Otherwise"
    end

    assert Nodes.label_text(plain, [plain]) == nil
    assert Nodes.label_text(plain, [edge.("other", nil, %{"kind" => "always"}), plain]) == nil
  end

  test "a step's face on a Layers row leaves its run dot to the row, the card keeps it" do
    node = %MishkaCmsBuilder.Graph.Node{id: "wait", type: "delay", label: "Wait", data: %{}}

    ran = %{shown?: true, run: %{id: "r"}, steps: %{}}

    assert render_component(&Nodes.step/1, node: node, overlay: ran) =~ "automation-step-dot"

    refute render_component(&Nodes.step/1, node: node, overlay: ran, tree?: true) =~
             "automation-step-dot"
  end

  test "a card says how many of its own answers go on, which they are and how to send one away" do
    labels = for key <- ~w(question praise), do: %{"key" => key, "means" => "A #{key}."}
    settings = %{"prompt" => "Hello", "labels" => labels, "unsure" => false}
    sort = %MishkaCmsBuilder.Graph.Node{id: "sort", type: "ai.classify", label: "Sort"}
    sort = %{sort | data: %{"settings" => settings}}

    html = (&Nodes.step/1) |> render_component(node: sort) |> unmarked()
    assert html =~ "Classify · 2 answers go on"
    assert html =~ "runs after each of these answers: question and praise. To send one elsewhere"

    sure = put_in(sort.data["settings"]["unsure"], true)
    assert (&Nodes.step/1) |> render_component(node: sure) |> unmarked() =~ "3 answers go on"

    wait = %{sort | type: "delay", data: %{"settings" => %{"seconds" => 1}}}
    refute (&Nodes.step/1) |> render_component(node: wait) |> unmarked() =~ "runs after each"
  end
end
