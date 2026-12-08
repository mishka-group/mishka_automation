# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CountConnections do
  @moduledoc """
  Keeps the number beside "Connections" in the Settings page's side menu (#31) in memory: after a
  connection is made or removed, its site's connections are counted once, after the commit, and
  put in the core's `MishkaCmsCore.Sidebar.Counts` under `automation.connections`, as
  `MishkaAutomation.Resources.Notifiers.CountCards` does for decisions. A render of the page then
  reads the number with no query (`MishkaAutomationWeb.Settings.Parts.connection_count/1`); only a
  site this node has not counted yet, after a restart, is counted once on its first read.

  An update never changes how many there are, so only `create` and `destroy` count; the engine's
  `:used` update, made on every request a step sends, stays free.

  ## Telemetry

  `[:mishka_cms, :automation_connection, :counted]` after each count, with `:site_id`; measurement
  `:connections`.
  """

  use Ash.Resource.Change

  @key "automation.connections"

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:ok, connection} = result ->
        count(connection.site_id)
        result

      _changeset, result ->
        result
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}

  @doc "The key of the count in `MishkaCmsCore.Sidebar.Counts`."
  @spec key() :: String.t()
  def key, do: @key

  @doc "Counts the connections of `site_id` and keeps the number in memory."
  @spec count(String.t()) :: non_neg_integer()
  def count(site_id) do
    connections = Ash.count!(MishkaAutomation.Connection, tenant: site_id, authorize?: false)
    MishkaCmsCore.Sidebar.Counts.put(@key, connections, :plain, site_id)

    :telemetry.execute(
      [:mishka_cms, :automation_connection, :counted],
      %{connections: connections},
      %{site_id: site_id}
    )

    connections
  end

  @doc """
  Every site's connections, counted in one read for `master` on All sites (`:master_read`); not
  kept, since a create or a remove counts only its own site.
  """
  @spec read_all(struct()) :: non_neg_integer()
  def read_all(master),
    do: Ash.count!(MishkaAutomation.Connection, action: :master_read, actor: master)

  @doc "The kept number of `site_id`, counted once when this node holds none yet."
  @spec read(String.t()) :: non_neg_integer()
  def read(site_id) do
    case MishkaCmsCore.Sidebar.Counts.for_viewer(site_id) do
      %{@key => {number, _tone}} -> number
      _none -> count(site_id)
    end
  end
end
