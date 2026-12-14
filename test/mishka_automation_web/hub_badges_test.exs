# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubBadgesTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Hub.{Sections, ServerCells}

  @failing %{health: :failing, numbers: %{failed: 56, bars: List.duplicate(0, 24)}}

  test "a failing server's health badge stays on one line, its sentence in the tooltip" do
    html =
      render_component(&ServerCells.row/1,
        navigate: "/x",
        name: "Blog",
        address: "mishka_blog",
        kind: "Inside",
        auth: "As the person",
        tools: 10,
        numbers: @failing.numbers,
        health: :failing,
        health_text: ServerCells.inside_health_text(@failing),
        health_title: ServerCells.inside_health_title(@failing)
      )

    [badge] =
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=hub-server-health]")
      |> Enum.to_list()

    assert badge |> LazyHTML.attribute("class") |> hd() =~ "whitespace-nowrap"
    assert LazyHTML.text(badge) =~ "56 failed · 24 h"
    assert LazyHTML.attribute(badge, "title") == ["56 calls failed in the last 24 hours"]
    assert LazyHTML.attribute(badge, "aria-label") == ["56 calls failed in the last 24 hours"]
  end

  test "an MCP card's token line counts one token as one, never \"1 tokens\"" do
    one =
      MishkaCmsCore.Test.Text.unmarked(Sections.tokens_text(%{mode: :full, tokens: 1, share: 0}))

    assert one =~ "about 1 token,"
    refute one =~ "1 tokens"
    assert one =~ "under 1%"

    assert Sections.tokens_text(%{mode: :search, tokens: 1, share: 0}) =~ "about 1 token,"

    assert Sections.tokens_text(%{mode: :full, tokens: 1200, share: 3})
           |> MishkaCmsCore.Test.Text.unmarked() =~ "about 1,200 tokens,"
  end
end
