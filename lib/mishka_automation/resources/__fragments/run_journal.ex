# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunJournal do
  @moduledoc """
  What a `MishkaAutomation.Run`'s own actions add to its journal outside the engine's jobs: a run a
  person stops says so (`MishkaAutomation.Resources.Changes.JournalCancelled`). The engine writes
  every other line (`MishkaAutomation.Engine.Lines`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  changes do
    change MishkaAutomation.Resources.Changes.JournalCancelled,
      on: [:update],
      where: [action_is([:cancel, :master_cancel])]
  end
end
