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

  test "a window draws its design icon in its head, and keeps the stock ids a page opens it by" do
    html =
      render_component(&UIAdapter.window/1,
        id: "new-thing",
        icon: "flow",
        title: "New thing",
        inner_block: []
      )

    doc = LazyHTML.from_fragment(html)

    assert paths(LazyHTML.to_html(LazyHTML.query(doc, "[data-role=gervaz-panel-tile]"))) == [
             Icons.path("flow")
           ]

    for id <- ~w(new-thing-panel new-thing-body new-thing-close new-thing-title) do
      assert LazyHTML.query(doc, "#" <> id) |> Enum.count() == 1
    end
  end

  test "every other piece is the stock one" do
    html = render_component(&UIAdapter.empty_state/1, message: "No workflow matches")
    assert html =~ "No workflow matches"
  end
end
