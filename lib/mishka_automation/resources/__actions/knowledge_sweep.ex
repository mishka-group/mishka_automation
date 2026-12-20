# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.KnowledgeSweep do
  @moduledoc """
  The `:sweep` action of `MishkaAutomation.KnowledgeItem`: for the action's site, marks stale and
  queues the items of its linked memories whose records are new, changed or gone
  (`MishkaAutomation.Knowledge.Follow.sweep/1`), and answers how many. It is also the scheduled
  action's list of tenants: every site with a memory of a linked system, one job each.
  """

  use Ash.Resource.Actions.Implementation

  @behaviour AshOban.ListTenants

  alias MishkaAutomation.Knowledge.Follow

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context), do: {:ok, Follow.sweep(input.tenant || context.tenant)}

  @impl AshOban.ListTenants
  def list_tenants(_opts), do: Map.keys(Follow.listened_all())
end
