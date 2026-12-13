# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.TimeLeftTest do
  @moduledoc """
  The time left that counts down in the browser (`MishkaAutomationWeb.Decisions.Parts.time_left/1`,
  #76): it is the core's countdown, so the core's `Countdown` hook ticks it with no import of the
  host's; its first words are `left/2`'s, and the words the hook ticks in are `left/2`'s own.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomationWeb.Decisions.Parts

  defp draw(assigns) do
    html = render_component(&Parts.time_left/1, assigns)
    LazyHTML.from_fragment(html)
  end

  defp attribute(html, name) do
    case html |> LazyHTML.query("#t") |> LazyHTML.attribute(name) do
      [value] -> value
      [] -> nil
    end
  end

  test "is the core's countdown, drawn in left/2's words with left/2's templates to tick in" do
    until = DateTime.add(DateTime.utc_now(), 630)
    html = draw(id: "t", until: until)

    assert html |> LazyHTML.text() |> String.trim() == Parts.left(until)
    assert unmarked(html |> LazyHTML.text() |> String.trim()) == "10 min"
    assert unmarked(attribute(html, "phx-hook")) == "Countdown"
    assert unmarked(attribute(html, "phx-update")) == "ignore"
    assert {:ok, ends, 0} = DateTime.from_iso8601(attribute(html, "datetime"))
    assert DateTime.diff(until, ends, :millisecond) == 0
    assert unmarked(attribute(html, "data-seconds")) == "%{s} s"
    assert unmarked(attribute(html, "data-minutes")) == "%{m} min"
    assert unmarked(attribute(html, "data-hours")) == "%{h} h %{m} min"
    assert attribute(html, "data-days") == nil
    assert html |> LazyHTML.query("script") |> Enum.empty?()
  end

  test "keeps left/2's whole days until less than three days are left" do
    far = DateTime.add(DateTime.utc_now(), 4 * 86_400 + 60)
    html = draw(id: "t", until: far)

    assert unmarked(html |> LazyHTML.text() |> String.trim()) == "4 days"
    assert unmarked(attribute(html, "data-within")) == "259200"

    near = draw(id: "t", until: DateTime.add(DateTime.utc_now(), 50 * 3600 + 30 * 60 + 30))
    assert unmarked(near |> LazyHTML.text() |> String.trim()) == "50 h 30 min"
  end

  test "sits in its sentence, and carries data-warning only under warn" do
    soon = DateTime.add(DateTime.utc_now(), 630)
    later = DateTime.add(DateTime.utc_now(), 7200)
    html = draw(id: "t", until: soon, text: "Soonest: %{left} left", warn: 3600)

    assert unmarked(html |> LazyHTML.text() |> String.trim()) == "Soonest: 10 min left"
    assert unmarked(html |> LazyHTML.query("#t") |> LazyHTML.text()) == "10 min"
    assert unmarked(attribute(html, "data-warn")) == "3600"
    assert html |> LazyHTML.query("#t[data-warning]") |> Enum.count() == 1

    assert draw(id: "t", until: later, warn: 3600)
           |> LazyHTML.query("#t[data-warning]")
           |> Enum.empty?()
  end

  test "left/2 counts whole units down, as the browser ticks them" do
    now = ~U[2026-12-07 10:00:00Z]
    at = &DateTime.add(now, &1)

    assert Enum.map(
             [0, 59, 60, 119, 3599, 3600, 86_400 + 61, 259_199],
             &unmarked(Parts.left(at.(&1), now))
           ) ==
             ["0 s", "59 s", "1 min", "1 min", "59 min", "1 h 0 min", "24 h 1 min", "71 h 59 min"]

    assert unmarked(Parts.left(at.(259_200), now)) == "3 days"
  end
end
