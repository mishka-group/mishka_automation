# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Audience do
  @moduledoc """
  The one rule of who may answer a decision card (#30, #32), as Ash expressions the database
  evaluates on a `MishkaAutomation.Wait` row.
  """

  import Ash.Expr

  @doc """
  Whether the held permission name `held` covers the required name `required`, both expressions
  of text, as `MishkaCmsCore.Accounts.Checks.AccessPermissions.covers?/2` decides it: a whole
  segment `*` matches one segment, or everything left when it is the last one; anything else
  matches only itself.
  """
  @spec covers(Ash.Expr.t() | String.t(), Ash.Expr.t() | String.t()) :: Ash.Expr.t()
  def covers(held, required) do
    expr(
      fragment(
        "(? = ? OR ? = '*' OR (strpos(?, '*') > 0 AND ? ~ ('^' || regexp_replace(regexp_replace(regexp_replace(?, '([.^$|()\\[\\]{}*+\\?\\\\])', '\\\\\\1', 'g'), '(^|:)\\\\\\*(\\?=:)', '\\1[^:]*', 'g'), '(^|:)\\\\\\*$', '\\1.*') || '$')))",
        ^held,
        ^required,
        ^held,
        ^held,
        ^required,
        ^held
      )
    )
  end
end
