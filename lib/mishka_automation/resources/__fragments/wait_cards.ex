# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WaitCards do
  @moduledoc """
  The read the Runs page's "Waiting for a person" tile counts with (#29,
  `MishkaAutomation.Run.List.tiles/2`): one site's waits with its tenant, every site's without one
  for a master on All sites. A site user reads only its own site's either way (the read policies
  of `MishkaAutomation.Resources.Fragments.RunRecordPolicies`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  actions do
    read :cards do
      description "Reads the waits of one site, or of every site for a master: the Runs page's waiting tile."
      multitenancy :allow_global
    end
  end
end
