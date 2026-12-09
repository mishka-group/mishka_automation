# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.MapZoom do
  @moduledoc """
  The zoom of the Control room's live map below 1420px, where the map keeps its desktop shape
  inside a box the reader moves and zooms (`MishkaAutomationWeb.Control.Parts.live_map/1`, the
  core's `PanZoom` hook).

  A zoom is `"fit"`, the map as wide as its box (the box's width over the map's, which the hook
  measures and the page keeps as `fit`), or a number up to `max/0`. `+` multiplies the zoom shown
  by `factor/0` and `-` divides it, back to `"fit"` once it would be no bigger than the fit, so a
  few presses take a phone's 30% fit to readable text; a pinch or the wheel keeps the zoom the
  fingers or the wheel stopped at.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @factor 1.5
  @max 2.0

  @typedoc "A zoom: the map fitted to its box, or a number up to `max/0`."
  @type t() :: String.t() | float()

  @doc "The most the map zooms to."
  @spec max() :: float()
  def max, do: @max

  @doc "What one press of + multiplies the zoom by, and one press of - divides it by."
  @spec factor() :: float()
  def factor, do: @factor

  @doc """
  The zoom after a press: `"in"`, `"out"` or `"fit"`, from `zoom` with the box's `fit` (nil before
  the hook measured it, read as 1).

  ## Examples

      iex> MishkaAutomationWeb.Control.MapZoom.press("fit", "in", 0.34)
      0.51

      iex> MishkaAutomationWeb.Control.MapZoom.press(0.51, "out", 0.34)
      "fit"

      iex> MishkaAutomationWeb.Control.MapZoom.press(2.0, "in", 0.34)
      2.0
  """
  @spec press(t(), String.t(), float() | nil) :: t()
  def press(_zoom, "fit", _fit), do: "fit"

  def press(zoom, "in", fit) do
    (shown(zoom, fit) * @factor) |> Float.round(2) |> min(@max)
  end

  def press(zoom, "out", fit) do
    smaller = Float.round(shown(zoom, fit) / @factor, 2)

    if smaller <= shown("fit", fit) + 0.01, do: "fit", else: smaller
  end

  def press(zoom, _other, _fit), do: zoom

  @doc """
  The zoom a pinch or the wheel stopped at: `value` itself, kept to at most `max/0`, or `"fit"`
  when it is no bigger than the box's `fit`. It is not rounded to a step, so the map stays where
  the fingers left it.

  ## Examples

      iex> MishkaAutomationWeb.Control.MapZoom.pinch(1.137, 0.34)
      1.137

      iex> MishkaAutomationWeb.Control.MapZoom.pinch(9, 0.34)
      2.0

      iex> MishkaAutomationWeb.Control.MapZoom.pinch(0.3, 0.34)
      "fit"
  """
  @spec pinch(number(), float() | nil) :: t()
  def pinch(value, fit) when is_number(value) do
    zoom = value |> min(@max) |> Kernel.*(1.0) |> Float.round(3)
    if zoom <= shown("fit", fit) + 0.005, do: "fit", else: zoom
  end

  @doc "The zoom `zoom` draws at, with the box's `fit`."
  @spec shown(t(), float() | nil) :: float()
  def shown("fit", fit), do: fit || 1.0
  def shown(zoom, _fit) when is_float(zoom), do: zoom

  @doc "A fit the hook sent, read as a float from 0.05 to 1, or nil."
  @spec read_fit(term()) :: float() | nil
  def read_fit(fit) when is_number(fit) and fit > 0,
    do: fit |> max(0.05) |> min(1.0) |> Kernel.*(1.0)

  def read_fit(_fit), do: nil

  @doc """
  The words of the zoom shown: its percent, the fit's too once the hook measured it, else "Fit".

  ## Examples

      iex> MishkaAutomationWeb.Control.MapZoom.label("fit", 0.344)
      "34%"

      iex> MishkaAutomationWeb.Control.MapZoom.label(1.25, 0.344)
      "125%"
  """
  @spec label(t(), float() | nil) :: String.t()
  def label("fit", nil), do: gettext("Fit")
  def label(zoom, fit), do: "#{round(shown(zoom, fit) * 100)}%"
end
