# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.FlushOpen do
  @moduledoc """
  `MishkaAutomation.HubCall`'s `:flush_open`, every minute (AshOban): the counts of an open MCP's
  last minute (`MishkaAutomation.Hub.OpenLog`) are written as its one row even when no later call
  came to write them. It reads no row to find the MCPs: the node's sites
  (`MishkaCmsCore.Runtime.States.SiteState`) less those a master closed
  (`MishkaAutomation.Hub.Open.closed?/1`), and each one's open index
  (`MishkaAutomation.Resources.Changes.HubOpenIndex`) are in memory. Answers how many MCPs it
  looked at.

  The counts are the node's own, so in a cluster each node writes the minutes it served.
  """

  use Ash.Resource.Actions.Implementation

  alias MishkaAutomation.Hub.{Open, OpenLog}
  alias MishkaAutomation.Resources.Changes.HubOpenIndex
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings

  @impl true
  def run(_input, _opts, _context) do
    looked =
      for %{id: site_id} <- SiteState.stream(),
          not Open.closed?(site_id),
          {key, %{"id" => id}} <- Settings.get_own(HubOpenIndex.key(), %{}, site_id) || %{} do
        OpenLog.flush_quiet(%{site_id: site_id, group: key, mcp_id: id})
      end

    {:ok, length(looked)}
  end
end
