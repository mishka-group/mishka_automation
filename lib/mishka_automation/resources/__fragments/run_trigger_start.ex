# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunTriggerStart do
  @moduledoc """
  A run started by a trigger says so (`MishkaAutomation.Resources.Changes.PutTriggerStart`): its
  `started_by_kind` is the trigger type's and its `started_by_label` the trigger's title.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  changes do
    change MishkaAutomation.Resources.Changes.PutTriggerStart, on: [:create]
  end
end
