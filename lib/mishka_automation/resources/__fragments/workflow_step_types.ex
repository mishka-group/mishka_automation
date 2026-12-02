# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowStepTypes do
  @moduledoc """
  What a `MishkaAutomation.Workflow` has to do with its step types (#63): a new version that holds
  a step type turned off on its site is refused (`MishkaAutomation.Resources.Changes.StepTypesOn`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  changes do
    change MishkaAutomation.Resources.Changes.StepTypesOn, on: [:update]
  end
end
