# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Components, as: C

  defp find(html, selector), do: html |> LazyHTML.from_fragment() |> LazyHTML.query(selector)
  defp attr_of(html, selector, name), do: html |> find(selector) |> LazyHTML.attribute(name)
  defp text(html, selector), do: html |> find(selector) |> LazyHTML.text() |> String.trim()

  test "the styles carry the page's nonce and stop every loop for reduced motion" do
    html = render_component(&C.design_styles/1, nonce: "n0nce")

    assert attr_of(html, "style", "nonce") == ["n0nce"]
    assert html =~ "@keyframes mk-stripes"
    assert html =~ "prefers-reduced-motion"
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
    assert attr_of(html, "[data-testid=level]", "title") == ["Asks before outside actions"]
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

  test "filter chips say which filters are on" do
    html =
      render_component(&C.filter_chips/1,
        options: [%{value: "fail", label: "Failing", count: 9, on: true}],
        event: "toggle"
      )

    assert attr_of(html, "[data-testid=filters-fail]", "aria-pressed") == ["true"]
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

    assert attr_of(html, "[data-testid=step-bar]", "aria-label") == ["2 of 4 steps done"]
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

    assert C.run_segments(%{steps_total: 3, steps_done: 1, shown_state: :run}) ==
             [:done, :run, :todo]

    assert C.run_segments(%{steps_total: 3, steps_done: 2, shown_state: :ok}) ==
             [:done, :done, :done]

    assert C.run_segments(%{steps_total: 3, steps_done: 1, shown_state: :stopped}) ==
             [:done, :todo, :todo]

    assert C.run_segments(%{steps_total: 0}) == []
  end

  test "the lane draws a stop per step with its state, pressable only with an event" do
    steps = [
      %{id: "fetch", name: "Fetch", state: :done},
      %{id: "ask", name: "Ask", state: :wait},
      %{id: "post", name: "Post", state: :todo}
    ]

    assigns = %{steps: steps}

    html =
      rendered_to_string(~H"""
      <C.lane steps={@steps} selected="ask" event="pick" />
      """)

    assert attr_of(html, "[data-testid=lane-step-ask]", "data-state") == ["wait"]
    assert attr_of(html, "[data-testid=lane-step-ask] button", "aria-pressed") == ["true"]
    assert attr_of(html, "[data-testid=lane-step-post] button", "phx-value-step") == ["post"]
    assert text(html, "[data-testid=lane-step-ask]") =~ "Waits"

    still =
      rendered_to_string(~H"""
      <C.lane steps={@steps} orientation={:vertical} />
      """)

    assert attr_of(still, "[data-testid=lane]", "data-orientation") == ["vertical"]
    assert attr_of(still, "[data-testid=lane-step-fetch] button", "disabled") == [""]
  end
end
