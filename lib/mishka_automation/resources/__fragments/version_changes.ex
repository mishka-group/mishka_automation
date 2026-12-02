# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.VersionChanges do
  @moduledoc """
  What One workflow's Versions tab (#56) says about a `MishkaAutomation.Version`: `changes`, what
  it changed against the version before it (`MishkaAutomation.Resources.Calculations.VersionChanges`),
  and `published_by` read with the version.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  calculations do
    calculate :changes,
              {:array, :map},
              MishkaAutomation.Resources.Calculations.VersionChanges do
      public? true

      description "What changed against the version before: `%{kind: :steps_added | :steps_removed | :steps_changed | :trigger_changed | :pipes_changed, count: n}`."
    end
  end
end
