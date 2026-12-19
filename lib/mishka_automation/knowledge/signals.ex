# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Signals do
  @moduledoc """
  What Knowledge's resources hear from the rest of Automation, as Ash signals (hard rule 23):

    * `:project_made`: a `MishkaAutomation.Project` was made, by a site's admin or a master.
      `MishkaAutomation.KnowledgeMemory :for_project` makes its memory, inline, in the
      project's own transaction: a project never exists without its memory.
  """

  use Ash.Signals

  signals do
    signal :project_made do
      description "A project was made; it gets its memory."
      argument :project_id, :uuid, allow_nil?: false
      argument :name, :string, allow_nil?: false
    end
  end
end
