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

  test "- from every step lands on a smaller step or the fit, never under the fit" do
    for fit <- [0.3, 0.6, 0.834, 1.0], step <- MapZoom.steps(), step > fit do
      case MapZoom.press(step, "out", fit) do
        "fit" -> :ok
        smaller -> assert smaller < step and smaller > fit
      end
    end
  end

  test "+ from the fit always shows more than the fit, up to the largest step" do
    for fit <- [0.05, 0.3, 0.6, 1.0, nil] do
      zoom = MapZoom.press("fit", "in", fit)
      assert zoom > MapZoom.shown("fit", fit)
      assert MapZoom.press(List.last(MapZoom.steps()), "in", fit) == List.last(MapZoom.steps())
    end
  end
end
