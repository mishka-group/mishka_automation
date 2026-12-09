# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.MapZoom do
  @moduledoc """
  The zoom of the Control room's live map below 1420px, where the map keeps its desktop shape
  inside a box the reader moves and zooms (`MishkaAutomationWeb.Control.Parts.live_map/1`, the
  core's `PanZoom` hook).

  A zoom is `"fit"`, the map as wide as its box (the box's width over the map's, which the hook
  measures and the page keeps as `fit`), or a number up to the largest of `steps/0`. `+` goes to
  the next step over the zoom shown, `-` to the one under it and back to `"fit"` once it would be
  no bigger than the fit, and a pinch keeps the zoom the fingers lifted at.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @steps [0.25, 0.35, 0.5, 0.65, 0.8, 1.0, 1.25, 1.5, 2.0]

  @typedoc "A zoom: the map fitted to its box, or a number up to the largest step."
  @type t() :: String.t() | float()

  @doc "The zooms past the fit, smallest first."
  @spec steps() :: [float()]
  def steps, do: @steps

  @doc """
  The zoom after a press: `"in"`, `"out"` or `"fit"`, from `zoom` with the box's `fit` (nil before
  the hook measured it, read as 1).

  ## Examples

      iex> MishkaAutomationWeb.Control.MapZoom.press("fit", "in", 0.34)
      0.35

      iex> MishkaAutomationWeb.Control.MapZoom.press(0.35, "out", 0.34)
      "fit"

      iex> MishkaAutomationWeb.Control.MapZoom.press(2.0, "in", 0.34)
      2.0
  """
  @spec press(t(), String.t(), float() | nil) :: t()
  def press(_zoom, "fit", _fit), do: "fit"

  def press(zoom, "in", fit) do
    now = shown(zoom, fit)
    Enum.find(@steps, List.last(@steps), &(&1 > now + 0.001))
  end

  def press(zoom, "out", fit) do
    now = shown(zoom, fit)
    least = shown("fit", fit) + 0.001

    case @steps |> Enum.filter(&(&1 < now - 0.001)) |> List.last() do
      step when is_float(step) and step > least -> step
      _fit_or_smaller -> "fit"
    end
  end

  def press(zoom, _other, _fit), do: zoom

  @doc """
  The zoom a pinch lifted at: `value` itself, kept to at most the largest step, or `"fit"` when it
  is no bigger than the box's `fit`. It is not rounded to a step, so the map stays where the
  fingers left it.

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
    zoom = value |> min(List.last(@steps)) |> Kernel.*(1.0) |> Float.round(3)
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
