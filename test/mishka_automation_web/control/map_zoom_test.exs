# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.MapZoomTest do
  @moduledoc """
  The live map's zoom below 1420px: its examples, and the steps "+" and "-" walk from any fit.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Control.MapZoom

  doctest MishkaAutomationWeb.Control.MapZoom

  test "+ multiplies the zoom shown by one step, up to the largest zoom" do
    for fit <- [0.05, 0.3, 0.6, 1.0, nil] do
      shown = MapZoom.shown("fit", fit)
      zoom = MapZoom.press("fit", "in", fit)

      assert zoom > shown
      assert zoom == min(MapZoom.max(), Float.round(shown * MapZoom.factor(), 2))
      assert MapZoom.press(MapZoom.max(), "in", fit) == MapZoom.max()
    end
  end

  test "a few + presses from the fit of a phone reach readable text" do
    zooms = Enum.scan(1..4, "fit", fn _press, zoom -> MapZoom.press(zoom, "in", 0.3) end)

    assert zooms == [0.45, 0.68, 1.02, 1.53]
  end

  test "- divides by one step and lands on the fit once it would be no bigger than it" do
    for fit <- [0.3, 0.6, 0.834, 1.0], zoom <- [0.45, 0.68, 1.02, 1.53, 2.0], zoom > fit do
      case MapZoom.press(zoom, "out", fit) do
        "fit" -> assert Float.round(zoom / MapZoom.factor(), 2) <= fit + 0.01
        smaller -> assert smaller < zoom and smaller > fit
      end
    end
  end
end
