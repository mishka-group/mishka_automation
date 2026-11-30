# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.UIAdapter do
  @moduledoc """
  The mishka_gervaz UI adapter of the Automation admin pages: `ui_adapter MishkaAutomationWeb.UIAdapter`
  in the `presentation` of every Automation table and form.

  Gervaz separates two things: a **template** decides where things go (each Automation page has
  its own, under `MishkaAutomationWeb.Templates`), and an **adapter** decides how each piece looks.
  This is the adapter.

  ## Why it overrides so little

  It falls back to `MishkaCmsCoreWeb.UIAdapters.Admin`, which falls back to gervaz's Tailwind
  adapter. Both already draw the Automation design's palette, fonts and shapes (the warm greys, the
  indigo gradient, Space Grotesk), because the CMS admin and this design are one design system. So
  an override is added only where the stock piece is wrong for this design, and each one is named
  below. Every override is a piece of gervaz that stops improving on its own.

    * `icon/1` and `button/1`: the design has its own 86 icons (`MishkaAutomationWeb.Design.Icons`).
      The stock pieces draw heroicons only, and any other name as an empty box. A design icon name
      is drawn here; a `hero-*` name still goes to the stock piece.

  Pages that are not gervaz tables or forms (the Run board, the Builder, Overview) are drawn with
  `MishkaAutomationWeb.Components`, which uses the same icons and vocabulary.
  """

  use MishkaGervaz.Behaviours.UIAdapter, fallback: MishkaCmsCoreWeb.UIAdapters.Admin

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Design.Icons

  def icon(%{name: name} = assigns) when is_binary(name) do
    if Icons.path(name) do
      assigns = assign_new(assigns, :class, fn -> nil end)

      ~H"""
      <Components.glyph name={@name} class={@class} />
      """
    else
      super(assigns)
    end
  end

  def icon(assigns), do: super(assigns)

  def button(%{icon: icon} = assigns) when is_binary(icon) do
    if Icons.path(icon) do
      design_button(assigns)
    else
      super(assigns)
    end
  end

  def button(assigns), do: super(assigns)

  # The stock button with its icon swapped for the design's. Its classes come from the stock piece's
  # own variant rule when none are given, so the button keeps its size and colour.
  defp design_button(assigns) do
    assigns =
      assigns
      |> assign_new(:label, fn -> nil end)
      |> assign_new(:type, fn -> "button" end)
      |> assign_new(:rest, fn -> %{} end)
      |> assign_new(:class, fn -> nil end)

    ~H"""
    <button
      type={@type}
      class={
        @class ||
          "inline-flex items-center gap-2 rounded-[10px] border border-[#ecebe6] bg-white px-[13px] py-2 text-xs font-bold text-[#3a382f]"
      }
      title={@label}
      {@rest}
    >
      <Components.glyph name={@icon} size={16} />
      <span :if={@label not in [nil, ""]} class="lbl">{@label}</span>
    </button>
    """
  end
end
