# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.NextGervaz do
  @moduledoc """
  What the forms and pages take from mishka_gervaz 0.0.17 where it is installed. With an older one
  each of these is nothing, so the same code compiles with both:

    * `movable_rows/0`: the rows of a nested list go up and down a place (the labels of
      `ai.classify`, the fields of `ai.extract` and those of a Coding agent step, #289);
    * `only_opens/0`: a choice that only opens other fields of a form that makes something new is no
      change, so nobody is asked "Discard your changes?" after it alone;
    * `late_picks/1`: in a filter bar a page draws itself, a pick stays when the next change was sent
      before the pick was drawn.
  """

  # TODO: drop this module once mix.exs asks for mishka_gervaz 0.0.17 (#289): `movable true` where
  # `movable_rows()` stands, `marks_dirty false` where `only_opens()` stands, and `LatePicks.mark`.

  use Phoenix.Component

  @doc "`movable true` in a `field` of a form."
  defmacro movable_rows do
    if moves?(), do: quote(do: movable(true))
  end

  @doc "`marks_dirty false` in a `field` of a form."
  defmacro only_opens do
    if opens?(), do: quote(do: marks_dirty(false))
  end

  @doc "Whether the installed mishka_gervaz moves the rows of a nested list."
  @spec moves?() :: boolean()
  def moves?, do: takes?(:movable)

  @doc "Whether the installed mishka_gervaz knows a choice that is no change."
  @spec opens?() :: boolean()
  def opens?, do: takes?(:marks_dirty)

  defp takes?(option), do: Map.has_key?(struct(MishkaGervaz.Form.Entities.Field), option)

  @late_picks? match?({:module, _module}, Code.ensure_compiled(MishkaGervaz.LatePicks))

  @doc "Whether the installed mishka_gervaz keeps a pick that a later change did not know of."
  @spec keeps_late_picks?() :: boolean()
  def keeps_late_picks?, do: @late_picks?

  attr(:state, :map, required: true, doc: "The table's state, which counts its picks.")

  @doc "The count of picks a filter bar was drawn with, to put into its `<form>`."
  if @late_picks? do
    def late_picks(assigns), do: ~H"<MishkaGervaz.LatePicks.mark picks={@state.picks} />"
  else
    def late_picks(assigns), do: ~H""
  end
end
