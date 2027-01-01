# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.DraftTest do
  @moduledoc """
  "Look at it" on a card draws a draft as it will look (#295) and never what a hostile page put in it:
  no script, no event, no style that covers the admin, no picture loaded, no link into the site.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text
  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Decisions.Draft

  doctest Draft

  test "headings, lists, tables and web links stay; a link opens in a tab of its own" do
    html =
      Draft.html(
        ~s(<div class="x"><h2>Tea</h2><ul><li>Hot</li></ul><a href="https://tea.test/a">Read</a></div>)
      )

    assert html =~ "<h2>Tea</h2><ul><li>Hot</li></ul>"

    assert html =~
             ~s(href="https://tea.test/a" target="_blank" rel="noopener noreferrer nofollow")

    refute html =~ "class"
  end

  test "what runs, covers the page, loads or leads into the site is taken out" do
    hostile = """
    <p onclick="x()" style="position:fixed;inset:0" class="fixed inset-0" id="mishka-flash" phx-click="answer">Hi</p>
    <script>alert('run')</script><style>body{display:none}</style>
    <iframe src="https://evil.test"></iframe><svg onload="x()"><text>drawn</text></svg>
    <form action="/admin"><input name="q"><button>Approve</button></form>
    <img src="https://evil.test/seen.png" onerror="x()"><img src="/admin/x" alt="A teapot">
    <a href="javascript:alert(1)">one</a> <a href="/admin/dashboard/users">two</a>
    <a href=" jaVa&#x09;script:alert(1)">three</a> <a href="//evil.test">four</a>
    <a href="data:text/html,x">five</a>
    """

    html = Draft.html(hostile)
    page = LazyHTML.from_fragment(html)

    for gone <-
          ~w(onclick onerror onload style class id= phx- <script <iframe <svg <form <input <button
             <img display:none drawn href),
        do: refute(html =~ gone, gone)

    words = page |> LazyHTML.text() |> unmarked()

    refute words =~ "alert('run')"

    for kept <- ["Hi", "Approve", "one", "two", "three", "four", "five"],
        do: assert(words =~ kept)

    assert words =~ "Picture: https://evil.test/seen.png"
    assert words =~ "Picture: A teapot"

    # The text keeps the address of a link that is not drawn, so it is said.
    for address <- ["javascript:alert(1)", "/admin/dashboard/users", "//evil.test"],
        do: assert(words =~ "(#{address})")
  end

  test "its opening keeps the words of a picture, a link and a paragraph apart" do
    text =
      ~s(<h2>Tea</h2><img src="https://tea.test/pot.png"><a href="/admin">bad</a>) <>
        ~s(<a href="https://tea.test">web</a><p>Hot and b<b>old</b></p><ul><li>One</li><li>Two</li></ul>)

    assert text |> Draft.opening() |> unmarked() ==
             "Tea Picture: https://tea.test/pot.png bad (/admin)web (https://tea.test) Hot and bold One Two"
  end

  test "its HTML can be read as written, escaped; a text with none is drawn line by line" do
    text = "<p>Tea</p><script>alert(1)</script>"
    drawn = render_component(&Draft.draft/1, text: text)
    assert drawn =~ "<p>Tea</p>"
    refute drawn =~ "<script>"

    source =
      drawn
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=drawer-look-source] pre")
      |> LazyHTML.text()

    assert source == text

    plain = render_component(&Draft.draft/1, text: "One & two\n1 < 2")
    assert plain =~ "One &amp; two\n1 &lt; 2"
    refute plain =~ "drawer-look-source"
  end

  test "words from outside have no live link, and their address is still said" do
    text = ~s(<p>Read <a href="https://tea.test/a">this</a>.</p>)
    drawn = &render_component(fn assigns -> Draft.draft(assigns) end, text: text, links?: &1)

    assert drawn.(true) =~ ~s(href="https://tea.test/a")
    assert drawn.(false) |> LazyHTML.from_fragment() |> LazyHTML.query("a") |> Enum.empty?()
    assert drawn.(false) |> LazyHTML.from_fragment() |> LazyHTML.text() =~ "(https://tea.test/a)"
  end

  test "a text the cleaning leaves nothing of is shown as written" do
    assert Draft.html("<script>alert(1)</script>") == nil
    drawn = render_component(&Draft.draft/1, text: "<script>alert(1)</script>")
    assert drawn =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
  end
end
