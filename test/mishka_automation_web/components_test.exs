# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ComponentsTest do
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Components, as: C
  alias MishkaAutomationWeb.Settings.Frame

  defp find(html, selector), do: html |> LazyHTML.from_fragment() |> LazyHTML.query(selector)
  defp attr_of(html, selector, name), do: html |> find(selector) |> LazyHTML.attribute(name)
  defp text(html, selector), do: html |> find(selector) |> LazyHTML.text() |> String.trim()

  test "the styles carry the page's nonce and stop every loop for reduced motion" do
    html = render_component(&C.design_styles/1, nonce: "n0nce")

    assert attr_of(html, "style", "nonce") == ["n0nce"]
    assert html =~ "@keyframes mk-stripes"
    assert html =~ "prefers-reduced-motion"
  end

  test "a dark block keeps its ground in the CMS dark theme, whatever element it is" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <C.dark_block id="box" class="rounded-xl p-3" data-testid="box">The step failed</C.dark_block>
      <C.dark_block tag="pre" id="code">select 1</C.dark_block>
      """)

    [box_class] = attr_of(html, "div#box", "class")
    assert box_class =~ "bg-[#17161a]"

    assert box_class =~
             "[[data-theme=dark]_&]:[filter:invert(1)_contrast(1.19)_hue-rotate(180deg)]"

    assert box_class =~ "rounded-xl"
    assert attr_of(html, "div#box", "data-testid") == ["box"]
    assert text(html, "div#box") == "The step failed"

    assert [pre_class] = attr_of(html, "pre#code", "class")
    assert pre_class == C.dark_block_class()
  end

  test "a glyph draws a design icon and nothing for a name the design lacks" do
    assert attr_of(render_component(&C.glyph/1, name: "bolt"), "path", "d") == [
             MishkaAutomationWeb.Design.Icons.path("bolt")
           ]

    assert render_component(&C.glyph/1, name: "nope") |> String.trim() == ""
  end

  test "the page head links every crumb but the last, and shows its pill and actions" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <C.page_head
        title="One workflow"
        crumbs={[%{label: "Workflows", navigate: "/w"}, %{label: "Publish a post"}]}
      >
        <:pill><C.state_pill state={:healthy} /></:pill>
        <:sub>Runs when a post is published.</:sub>
        <:actions><C.action_button variant={:primary} label="Run it" /></:actions>
      </C.page_head>
      """)

    assert attr_of(html, "[data-testid=page-crumbs] a", "href") == ["/w"]
    assert text(html, "h1") == "One workflow"
    assert text(html, "[data-testid=workflow-state]") == "Healthy"
    assert text(html, "p") == "Runs when a post is published."
    assert text(html, "button") == "Run it"
    refute html =~ "max-[640px]:sr-only"
  end

  test "on a phone the head of a page of the menu leaves its name to the top bar" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <C.page_head title="Runs" crumbs={[%{label: "Workflows", navigate: "/w"}, %{label: "Runs"}]} />
      """)

    assert text(html, "h1") == "Runs"

    for quiet <- ["h1", "[data-testid=page-crumbs]"] do
      assert [class] = attr_of(html, quiet, "class")
      assert class =~ "max-[640px]:sr-only"
    end
  end

  test "a state that is happening now pulses, a past fact does not" do
    running = render_component(&C.run_pill/1, state: :run)
    finished = render_component(&C.run_pill/1, state: :ok)

    assert find(running, ".mk-pulse-i") |> Enum.count() == 1
    assert find(finished, "[class*=mk-pulse]") |> Enum.count() == 0
    assert text(finished, "span") =~ "Finished well"
  end

  test "a level shows L and its number, with its rule as the title" do
    html = render_component(&C.level_pill/1, level: 2, show_rule: true)

    assert text(html, "[data-testid=level] > span:first-child") == "L2"

    assert attr_of(html, "[data-testid=level]", "title") == [
             "Asks before outside or permanent steps"
           ]
  end

  test "a button with navigate is a link, without it a button that keeps phx-click" do
    link = render_component(&C.action_button/1, label: "Open", navigate: "/a")
    button = render_component(&C.action_button/1, label: "Pause", "phx-click": "pause")
    icon = render_component(&C.action_button/1, variant: :icon, icon: "x", label: "Close")

    assert attr_of(link, "a", "href") == ["/a"]
    assert attr_of(button, "button", "phx-click") == ["pause"]
    assert attr_of(icon, "button", "aria-label") == ["Close"]
    assert text(icon, "button") == ""
  end

  test "segmented and tabs mark the current option and send its value" do
    options = [%{value: "all", label: "All", count: 12}, %{value: "failed", label: "Failed"}]

    seg =
      render_component(&C.segmented/1,
        options: options,
        value: "failed",
        event: "filter",
        param: "filter",
        label: "Show"
      )

    assert attr_of(seg, "[data-testid=segmented-failed]", "aria-pressed") == ["true"]
    assert attr_of(seg, "[data-testid=segmented-all]", "aria-pressed") == ["false"]
    assert attr_of(seg, "[data-testid=segmented-all]", "phx-value-filter") == ["all"]
    assert text(seg, "[data-testid=segmented-all]") =~ "12"

    tabs = render_component(&C.tabs/1, options: options, value: "all", event: "tab")
    assert attr_of(tabs, "[data-testid=tabs-all]", "aria-selected") == ["true"]
  end

  describe "tabs with arrow keys" do
    @agents [%{value: "a", label: "A"}, %{value: "b", label: "B"}, %{value: "c", label: "C"}]

    test "the arrows move to the next and previous value and wrap at both ends" do
      values = ~w(a b c)

      assert C.arrow_target("ArrowRight", values, "a") == "b"
      assert C.arrow_target("ArrowRight", values, "c") == "a"
      assert C.arrow_target("ArrowLeft", values, "b") == "a"
      assert C.arrow_target("ArrowLeft", values, "a") == "c"
      assert C.arrow_target("Enter", values, "a") == nil
      assert C.arrow_target("Tab", values, "a") == nil
    end

    test "only the shown tab is in the tab order and listens for keys, and it controls the pane" do
      assigns = %{options: @agents}

      html =
        rendered_to_string(~H"""
        <C.tabs id="t" options={@options} value="b" event="pick" keys="key" panel="pane" label="Agents" />
        """)

      assert attr_of(html, "[role=tablist]", "aria-label") == ["Agents"]
      assert attr_of(html, "[aria-selected=true]", "tabindex") == ["0"]
      assert attr_of(html, "[aria-selected=true]", "phx-keydown") == ["key"]
      assert attr_of(html, "[aria-selected=true]", "aria-controls") == ["pane"]
      assert attr_of(html, "[aria-selected=false]", "tabindex") == ["-1", "-1"]
      assert attr_of(html, "[aria-selected=false]", "phx-keydown") == []
      assert attr_of(html, "[phx-mounted]", "id") == []
    end

    test "with focus on, the shown tab is a new element that takes the focus" do
      assigns = %{options: @agents}

      html =
        rendered_to_string(~H"""
        <C.tabs id="t" options={@options} value="b" event="pick" keys="key" focus />
        """)

      assert attr_of(html, "[phx-mounted]", "id") == ["t-b-focus"]
      assert attr_of(html, "[aria-selected=false]", "id") == ["t-a", "t-c"]
    end
  end

  describe "pager" do
    defp shown(entries, width) do
      for {entry, shows} <- entries, shows == :all or shows == width, do: entry
    end

    test "a long list shows the ends and a window around the page, with gaps for the rest" do
      entries = C.pager_entries(5, 83)

      assert shown(entries, :wide) == [1, :gap, 3, 4, 5, 6, 7, :gap, 83]
      assert shown(entries, :narrow) == [1, :gap, 4, 5, 6, :gap, 83]
    end

    test "a phone never loses the gap beside an end, and a short list shows every page" do
      assert shown(C.pager_entries(4, 83), :narrow) == [1, :gap, 3, 4, 5, :gap, 83]
      assert shown(C.pager_entries(1, 83), :narrow) == [1, 2, :gap, 83]
      assert shown(C.pager_entries(83, 83), :narrow) == [1, :gap, 82, 83]
      assert shown(C.pager_entries(1, 7), :wide) == Enum.to_list(1..7)
      assert shown(C.pager_entries(1, 7), :narrow) == [1, 2, :gap, 7]
      assert C.pager_entries(1, 1) == [{1, :all}]
    end

    test "the pager draws the window, not every page, on one line" do
      html = render_component(&C.pager/1, page: 5, pages: 83, testid: "p")

      assert attr_of(html, "[data-testid=p]", "class") |> hd() =~ "flex-nowrap"
      numbers = attr_of(html, "[data-testid=p-button][data-page]", "data-page")
      assert numbers == ~w(1 3 4 5 6 7 83)
      assert attr_of(html, "[data-testid=p-button][aria-current=page]", "data-page") == ["5"]
      assert length(attr_of(html, "[data-testid=p-gap]", "data-shows")) == 2

      [wide_only] = attr_of(html, "[data-testid=p-button][data-page='3']", "class")
      assert wide_only =~ "max-[560px]:hidden"
      assert unmarked(text(html, "[data-testid=p]")) =~ "Previous"
      assert unmarked(text(html, "[data-testid=p]")) =~ "Next"
    end

    test "Previous on the first page is off, unless the page says so itself" do
      html = render_component(&C.pager/1, page: 1, pages: 3, testid: "p")
      assert [_off] = attr_of(html, "[data-testid=p-button][disabled]", "phx-value-page")

      html = render_component(&C.pager/1, page: 1, pages: 3, testid: "p", ends_say: true)
      assert attr_of(html, "[data-testid=p-button][disabled]", "phx-value-page") == []
      assert attr_of(html, "[data-testid=p-button][aria-disabled]", "phx-value-page") == ["0"]
    end
  end

  test "filter chips say which filters are on" do
    html =
      render_component(&C.filter_chips/1,
        options: [%{value: "fail", label: "Failing", count: 9, on: true}],
        event: "toggle"
      )

    assert attr_of(html, "[data-testid=filters-fail]", "aria-pressed") == ["true"]
  end

  test "a count of a thousand has its separator on a tab, a segment, a chip and a tile" do
    options = [%{value: "answered", label: "Answered", count: 2282, on: false}]
    picked = [options: options, value: "answered", event: "tab"]

    drawn = [
      text(render_component(&C.tabs/1, picked), "[data-testid=tabs-answered]"),
      text(
        render_component(&C.segmented/1, picked ++ [label: "Show"]),
        "[data-testid=segmented-answered]"
      ),
      text(
        render_component(&C.filter_chips/1, options: options, event: "toggle"),
        "[data-testid=filters-answered]"
      ),
      text(render_component(&C.stat_tile/1, label: "Answered", value: 2282), "div"),
      text(render_component(&Frame.stat/1, label: "Answered", value: 2282), "div")
    ]

    for words <- drawn, do: assert(words =~ ~r/Answered\s+2,282/)

    assert text(render_component(&C.stat_tile/1, label: "Bots", value: "-"), "div") =~
             ~r/Bots\s+-/
  end

  test "the states of a list say why, and the error never shows a raw error" do
    empty = render_component(&C.list_state/1, status: :empty, text: "Clear the filters.")
    error = render_component(&C.list_state/1, status: :error)
    loading = render_component(&C.list_state/1, status: :loading, rows: 3)

    assert text(empty, "[data-testid=list-empty] > div") == "Nothing here yet"
    assert attr_of(error, "[data-testid=list-error]", "role") == ["alert"]
    assert find(loading, ".mk-skel") |> Enum.count() == 3
  end

  test "the step bar draws one segment per step and says how far the run is" do
    html = render_component(&C.step_bar/1, steps: [:done, :done, :run, :todo])

    assert Enum.map(attr_of(html, "[data-testid=step-bar]", "aria-label"), &unmarked/1) == [
             "2 of 4 steps done"
           ]

    assert find(html, ".mk-stripes") |> Enum.count() == 1
  end

  test "a row that names a big thing is a link to its page" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <C.list_row cols="grid-cols-[1fr_1fr]" navigate="/run/1" new>a</C.list_row>
      """)

    assert attr_of(html, "a[role=row]", "href") == ["/run/1"]
    assert find(html, "a.mk-new") |> Enum.count() == 1
  end

  test "a run's segments: done, the step it is at in its state, then the rest" do
    assert C.run_segments(%{steps_total: 4, steps_done: 1, shown_state: :wait}) ==
             [:done, :wait, :todo, :todo]

    # A group's own steps are done too, and the step it is at is never drawn as done.
    assert C.run_segments(%{steps_total: 3, steps_done: 4, shown_state: :wait}) ==
             [:done, :done, :wait]

    assert C.run_segments(%{steps_total: 3, steps_done: 1, shown_state: :run}) ==
             [:done, :run, :todo]

    assert C.run_segments(%{steps_total: 3, steps_done: 2, shown_state: :ok}) ==
             [:done, :done, :done]

    assert C.run_segments(%{steps_total: 3, steps_done: 1, shown_state: :stopped}) ==
             [:done, :todo, :todo]

    assert C.run_segments(%{steps_total: 3, steps_done: 2, shown_state: :warned}) ==
             [:done, :done, :todo]

    assert C.run_segments(%{steps_total: 3, steps_done: 5, shown_state: :warned}) ==
             [:done, :done, :done]

    assert C.run_segments(%{steps_total: 0}) == []
  end
end
