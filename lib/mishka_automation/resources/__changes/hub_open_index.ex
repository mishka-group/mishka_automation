# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubOpenIndex do
  @moduledoc """
  Keeps a site's open index (#188 stage 7, ADR 0024): the site's live MCPs open to anyone
  (`MishkaAutomation.HubMcp`, `access: :open`, not paused), by key, in one setting,
  `automation.hub.open_index` (`key/0`), so the door answers a stranger's request from the
  settings memory with no query (`MishkaAutomation.Hooks.HubMadeGroups`).

  The rows stay the source: on every create, edit, pause, resume and removal of an MCP that is
  open, or was before the change, the index is rebuilt from the site's rows (one read) and written
  in the action's own transaction (`MishkaAutomation.Settings.Store.write/4`); once it commits,
  the settings memory reads it again at once (`MishkaAutomation.Settings.Store.written/4`), so a
  Pause closes the address on the very next request. A change of an MCP that is not open writes
  nothing.

  Each entry holds what the door and the catalogue need: `id`, `key`, `name`, `summary`, `tools`,
  `calls_a_minute` and `calls_a_minute_each`. The MCP's rules are read by its `id` from the rules
  kept in memory (`MishkaAutomation.Hub.Rules.Kept.of_row/1`), so a rule changed needs no new
  index.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.HubMcp
  alias MishkaAutomation.Settings.Store

  @key "automation.hub.open_index"
  @fields [:id, :key, :name, :summary, :tools, :calls_a_minute, :calls_a_minute_each]

  @doc "The settings key of a site's open index."
  @spec key() :: String.t()
  def key, do: @key

  @impl true
  def change(changeset, _opts, context) do
    case open?(changeset) do
      true ->
        changeset
        |> Changeset.after_action(fn _changeset, mcp -> written(mcp, context.actor) end)
        |> Changeset.after_transaction(fn _changeset, result -> told(result, context.actor) end)

      false ->
        changeset
    end
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}

  defp open?(changeset) do
    Changeset.get_attribute(changeset, :access) == :open or
      (changeset.action_type != :create and match?(%{access: :open}, changeset.data))
  end

  defp written(mcp, actor) do
    with {:ok, index} <- index(mcp.site_id),
         {:ok, _kept} <- Store.write(actor, mcp.site_id, @key, index) do
      {:ok, mcp}
    end
  end

  defp told({:ok, mcp} = result, actor) do
    Store.written(actor, mcp.site_id, @key, {:ok, nil})
    result
  end

  defp told(result, _actor), do: result

  @doc """
  The open index of `site_id` built from its rows: every live MCP open to anyone, by key. One
  read. A test compares it with what the setting keeps.
  """
  @spec index(String.t()) :: {:ok, %{String.t() => map()}} | {:error, term()}
  def index(site_id) do
    HubMcp
    |> Ash.Query.for_read(:live, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(access == :open)
    |> Ash.Query.select(@fields)
    |> Ash.read()
    |> case do
      {:ok, rows} -> {:ok, Map.new(rows, &entry/1)}
      {:error, error} -> {:error, error}
    end
  end

  defp entry(mcp),
    do:
      {mcp.key,
       %{
         "id" => mcp.id,
         "key" => mcp.key,
         "name" => mcp.name,
         "summary" => mcp.summary,
         "tools" => mcp.tools,
         "calls_a_minute" => mcp.calls_a_minute,
         "calls_a_minute_each" => mcp.calls_a_minute_each
       }}
end
