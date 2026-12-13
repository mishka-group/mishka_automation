# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubMadeGroups do
  @moduledoc """
  The MCPs an admin made on a site (`MishkaAutomation.HubMcp`, #188, ADR 0022), as tool groups of
  the hub on `"hub:groups"`, after the groups in code: each live row of the asked site becomes a
  plain map that builds into a `MishkaAutomation.Hub.Group`, so the door, the catalogue, the call
  log and the OAuth scope serve it as they serve `content`.

    * `holds: :picked` with its `tools`, `reads_only`, `rules` and `access` as the row says,
      `mcp_id` its id;
    * `open_to`: `:staff` for an MCP of staff, `:site_user` for one of its people or everyone;
    * `mode`: `:full` for 50 tools or fewer, else `:search` (`MishkaAutomation.HubMcp.mode/1`).

  Asked with no site (`site_id: nil`) it adds nothing. Asked with `only` (one key or address), it
  reads nothing when a group before it already answers that word, so a request on `/mcp/content`
  reads no more than before; otherwise it reads the site's one row of that key, by its unique
  index. With no `only` it reads the site's live rows in one query. A paused MCP is not added.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :made_groups]` (`event/0`) after each read, with the
      measurement `:count` (the MCPs added) and the metadata `:site_id` and `:only`.
  """

  use MishkaInstaller.Event.Hook, event: "hub:groups", initial: %{priority: 90}

  require Ash.Query
  require Logger

  alias MishkaAutomation.HubMcp

  @event [:mishka_cms, :automation_hub, :made_groups]
  @fields [:id, :key, :name, :summary, :tools, :reads_only, :access, :rules]

  @doc "The telemetry event of each read, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @impl true
  def call(%{groups: groups, site_id: site_id} = data)
      when is_list(groups) and is_binary(site_id) do
    only = Map.get(data, :only)

    case answered?(groups, only) do
      true -> {:reply, data}
      false -> {:reply, %{data | groups: groups ++ made(site_id, only)}}
    end
  end

  def call(data), do: {:reply, data}

  @doc "The group map of a `MishkaAutomation.HubMcp` row."
  @spec group(HubMcp.t()) :: map()
  def group(%HubMcp{} = mcp) do
    tools = Enum.uniq(mcp.tools)

    %{
      key: mcp.key,
      label: mcp.name,
      summary: mcp.summary,
      holds: :picked,
      tools: tools,
      mode: HubMcp.mode(tools),
      reads_only: mcp.reads_only,
      rules: mcp.rules,
      access: mcp.access,
      open_to: if(mcp.access == :staff, do: :staff, else: :site_user),
      mcp_id: mcp.id
    }
  end

  defp answered?(_groups, nil), do: false

  defp answered?(groups, only),
    do: Enum.any?(groups, &(is_map(&1) and (&1[:key] == only or &1[:path] == only)))

  defp made(site_id, only) do
    rows =
      HubMcp
      |> Ash.Query.for_read(:live, %{}, authorize?: false, tenant: site_id)
      |> Ash.Query.select(@fields)
      |> only(only)
      |> Ash.read()
      |> case do
        {:ok, rows} ->
          rows

        {:error, error} ->
          Logger.warning(
            "[MishkaAutomation.Hub] the MCPs of the site #{site_id} were not read: #{Exception.message(error)}"
          )

          []
      end

    :telemetry.execute(@event, %{count: length(rows)}, %{site_id: site_id, only: only})
    Enum.map(rows, &group/1)
  end

  defp only(query, nil), do: Ash.Query.sort(query, name: :asc, id: :asc)
  defp only(query, key) when is_binary(key), do: Ash.Query.filter(query, key == ^key)
end
