# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.RowsMove do
  @moduledoc """
  Lets the rows of a nested list be put in another order, where the installed mishka_gervaz can
  (its 0.0.17, `field ... do movable true end`): the labels of `ai.classify` and the fields of
  `ai.extract` (`MishkaAutomation.AI.Builder.PromptSetup`, #289). With an older one the rows are
  added and removed only.
  """

  # TODO: write `movable true` in `MishkaAutomation.AI.Builder.PromptSetup` and drop this module once mix.exs asks for mishka_gervaz 0.0.17 (#289)

  @doc "`movable true` in a `field` of a form, or nothing where mishka_gervaz has no such option."
  defmacro movable_rows do
    if moves?(), do: quote(do: movable(true))
  end

  @doc "Whether the installed mishka_gervaz moves the rows of a nested list."
  @spec moves?() :: boolean()
  def moves?, do: Map.has_key?(struct(MishkaGervaz.Form.Entities.Field), :movable)
end
