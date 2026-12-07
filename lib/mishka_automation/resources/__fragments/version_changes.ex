# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.VersionChanges do
  @moduledoc """
  What One workflow's Versions tab (#56) says about a `MishkaAutomation.Version`: `changes`, what
  it changed against the version before it (`MishkaAutomation.Resources.Calculations.VersionChanges`),
  and `published_by_text`, who published it as the reader may see them, a master's included.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  calculations do
    calculate :changes,
              {:array, :map},
              MishkaAutomation.Resources.Calculations.VersionChanges do
      public? true

      description "What changed against the version before: `%{kind: :steps_added | :steps_removed | :steps_changed | :trigger_changed | :pipes_changed | :settings_changed | :about_changed, count: n}`."
    end

    calculate :published_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :published_by} do
      public? true
      description "Who published it as the reader may see them, a master's included."
    end
  end
end
