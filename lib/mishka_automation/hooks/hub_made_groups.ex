# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubMadeGroups do
  @moduledoc """
  The MCPs an admin made on a site (`MishkaAutomation.HubMcp`, #188, ADR 0022), as tool groups of
  the hub on `"hub:groups"`, after the groups in code: each live row of the asked site becomes a
  plain map that builds into a `MishkaAutomation.Hub.Group`, so the door, the catalogue, the call
  log and the OAuth scope serve it as they serve `content`.

    * `holds: :sections` when it holds whole extensions, tool groups or outside servers (`apps`,
      `tool_groups`, `servers`, ADR 0035), else `:picked`, with its `tools`, `excludes`, `master_tools`, `reads_only` and
      `access` as the row says, `mcp_id` its id, and its `rules` from the rules kept in memory
      (`MishkaAutomation.Hub.Rules.Kept.of_row/1`, no query);
    * `open_to`: `:staff` for an MCP of staff, `:site_user` for one of its people or everyone,
      `:anyone` for one open to anyone (#188 stage 7), with its two limits;
    * `mode` and `list`: its `list_mode`; on `:auto`, a picked MCP is `:full` for 50 tools or
      fewer, else `:search` (`MishkaAutomation.HubMcp.mode/1`), one of sections `:full`, and the
      site's budget decides the rest
      (`MishkaAutomation.Hub.Protocol.Full.as_listed/3`).

  Asked with no site (`site_id: nil`) it adds nothing. Asked with `only` (one key or address), it
  reads nothing when a group before it already answers that word, so a request on `/mcp/content`
  reads no more than before; otherwise it reads the site's one row of that key, by its unique
  index. With no `only` it reads the site's live rows in one query. A paused MCP is not added.

  An MCP open to anyone is answered from the site's open index in the settings memory
  (`MishkaAutomation.Resources.Changes.HubOpenIndex`) when `only` names it: a stranger's call
  reads no row of it.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :made_groups]` (`event/0`) after each read, with the
      measurement `:count` (the MCPs added) and the metadata `:site_id` and `:only`.
  """

  use MishkaInstaller.Event.Hook, event: "hub:groups", initial: %{priority: 90}

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.HubMcp
  alias MishkaAutomation.Resources.Changes.HubOpenIndex
  alias MishkaCmsCore.Settings

  @event [:mishka_cms, :automation_hub, :made_groups]
  @fields [
    :id,
    :key,
    :name,
    :summary,
    :tools,
    :apps,
    :tool_groups,
    :servers,
    :excludes,
    :master_tools,
    :reads_only,
    :access,
    :calls_a_minute,
    :calls_a_minute_each,
    :list_mode
  ]

  @doc "The telemetry event of each read, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @impl true
  def call(%{groups: groups, site_id: site_id} = data)
      when is_list(groups) and is_binary(site_id) do
    only = Map.get(data, :only)

    case {answered?(groups, only), indexed(site_id, only)} do
      {true, _indexed} -> {:reply, data}
      {false, %{} = open} -> {:reply, %{data | groups: groups ++ [open]}}
      {false, nil} -> {:reply, %{data | groups: groups ++ made(site_id, only)}}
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
      holds: holds(mcp),
      tools: tools,
      apps: mcp.apps,
      tool_groups: mcp.tool_groups,
      servers: mcp.servers,
      excludes: mcp.excludes,
      master_tools: mcp.master_tools,
      mode: mode(mcp.list_mode, mcp),
      list: mcp.list_mode,
      reads_only: mcp.reads_only or mcp.access == :open,
      rules: Kept.of_row({:mcp, mcp.id}),
      access: mcp.access,
      open_to: open_to(mcp.access),
      mcp_id: mcp.id,
      calls_a_minute: mcp.calls_a_minute,
      calls_a_minute_each: mcp.calls_a_minute_each
    }
  end

  defp holds(mcp), do: (HubMcp.sections?(mcp) && :sections) || :picked

  # On Auto a picked MCP is listed by its count; one of whole sections, whose size moves as
  # extensions grow, is offered in full and the budget decides (`Full.as_listed/3`).
  defp mode(:auto, mcp), do: (HubMcp.sections?(mcp) && :full) || HubMcp.mode(Enum.uniq(mcp.tools))
  defp mode(list_mode, _mcp), do: list_mode

  defp open_to(:staff), do: :staff
  defp open_to(:open), do: :anyone
  defp open_to(_people_or_everyone), do: :site_user

  # An open MCP of the asked key, from the site's open index: no query.
  defp indexed(_site_id, nil), do: nil

  defp indexed(site_id, only) do
    case Settings.get_own(HubOpenIndex.key(), nil, site_id) do
      %{^only => %{"id" => id, "tools" => tools} = entry} when is_list(tools) ->
        tools = Enum.uniq(tools)

        %{
          key: only,
          label: entry["name"] || only,
          summary: entry["summary"],
          holds: :picked,
          tools: tools,
          mode: HubMcp.mode(tools),
          reads_only: true,
          rules: Kept.of_row({:mcp, id}),
          access: :open,
          open_to: :anyone,
          mcp_id: id,
          calls_a_minute: entry["calls_a_minute"],
          calls_a_minute_each: entry["calls_a_minute_each"]
        }

      _none ->
        nil
    end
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
            "[MishkaAutomation.Hub] the MCPs of the site #{site_id} were not read: #{Raised.kinds(error)}"
          )

          []
      end

    :telemetry.execute(@event, %{count: length(rows)}, %{site_id: site_id, only: only})
    Enum.map(rows, &group/1)
  end

  defp only(query, nil), do: Ash.Query.sort(query, name: :asc, id: :asc)
  defp only(query, key) when is_binary(key), do: Ash.Query.filter(query, key == ^key)
end
