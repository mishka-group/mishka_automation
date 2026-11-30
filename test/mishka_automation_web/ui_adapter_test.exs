# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.UIAdapterTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Design.Icons
  alias MishkaAutomationWeb.UIAdapter

  defp paths(html),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.query("path") |> LazyHTML.attribute("d")

  test "a design icon name is drawn with the design's path" do
    assert paths(render_component(&UIAdapter.icon/1, name: "bolt")) == [Icons.path("bolt")]
  end

  test "a heroicon name still goes to the stock piece" do
    html = render_component(&UIAdapter.icon/1, name: "hero-x-mark")
    assert html =~ "hero-x-mark"
  end

  test "a button with a design icon keeps its label, its click and the design's icon" do
    html =
      render_component(&UIAdapter.button/1,
        icon: "play",
        label: "Run it",
        rest: %{"phx-click": "run"}
      )

    doc = LazyHTML.from_fragment(html)
    assert LazyHTML.attribute(LazyHTML.query(doc, "button"), "phx-click") == ["run"]
    assert paths(html) == [Icons.path("play")]
    assert LazyHTML.text(LazyHTML.query(doc, ".lbl")) == "Run it"
  end

  test "every other piece is the stock one" do
    html = render_component(&UIAdapter.empty_state/1, message: "No workflow matches")
    assert html =~ "No workflow matches"
  end
end
