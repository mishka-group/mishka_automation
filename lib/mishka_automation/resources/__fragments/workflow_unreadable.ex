# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Resources.Fragments.WorkflowUnreadable do
  @moduledoc """
  The mark of a `MishkaAutomation.Workflow` whose live version no longer builds, so nothing starts
  (`MishkaAutomation.Workflow.Unreadable`): since when, and the sentence a person reads. Each of its two
  actions writes once, whichever server is first; the engine alone runs them.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  actions do
    update :cannot_read do
      description "The engine: a start found that its live version no longer builds."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [max_length: 500]
      change filter(expr(is_nil(unreadable_since)))
      change set_attribute(:unreadable_since, &DateTime.utc_now/0)
      change set_attribute(:unreadable_why, arg(:why))
    end

    update :reads_again do
      description "The engine: a start built its live version again."
      require_atomic? false
      accept []
      change filter(expr(not is_nil(unreadable_since)))
      change set_attribute(:unreadable_since, nil)
      change set_attribute(:unreadable_why, nil)
    end
  end

  attributes do
    attribute :unreadable_since, :utc_datetime_usec do
      public? true

      description "Since when its live version starts nothing, as it no longer builds; nil while it does."
    end

    attribute :unreadable_why, :string do
      public? true
      constraints max_length: 500
      description "Why its live version no longer builds, in a sentence."
    end
  end
end
