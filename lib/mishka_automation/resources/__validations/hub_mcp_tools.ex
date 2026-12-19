# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMcpTools do
  @moduledoc """
  What a `MishkaAutomation.HubMcp` holds (ADR 0035), each refusal one plain sentence on its field:

    * at least one of `tools`, `apps`, `tool_groups` and `servers` is filled;
    * `tools`: #{200} names at most, each in a tool's name shape (lower-case words joined by `:`
      or `.`, as `MishkaAutomation.Hub.Tool` takes them, 160 letters at most). Whether a name is
      a tool on the site now is not asked: a tool that is gone is simply not offered, so an MCP
      made before an extension is switched on keeps its picks;
    * `apps`: each an application the catalogue knows (`MishkaAutomation.Hub.Catalog.tools/0`'s
      and `MishkaCmsCore.Install.Extensions.installable/0`'s), and each one a site user adds
      switched on for the MCP's site, as their picker shows it; an application switched off
      later stays, and offers nothing while it is off;
    * `tool_groups`: each a tag some tool carries (`MishkaAutomation.Hub.Tool`'s `group`);
    * `servers`: each one it adds an outside server of the MCP's site that is not removed
      (`MishkaAutomation.HubServer`'s `:live`, one read of the added ids); a server removed later
      stays, and offers nothing;
    * `excludes`: each a tool's name or a pattern (`MishkaAutomation.Hub.Rule.tool_shape/2`);
    * what it holds on its site now (`MishkaAutomation.Hub.Catalog.made_names/2`, for the actor)
      is not left empty by its `excludes` or its `reads_only`: an MCP whose picks hold tools never
      saves holding none of them;
    * `master_tools`: only a master turns it on or changes it.

  A site user may not pick a master's tool by name (`MishkaAutomation.Hub.Tool`'s
  `open_to: :master`, `MishkaAutomation.Hub.Catalog.master_only/0`): the picker never offers one
  to them (`MishkaAutomationWeb.Templates.ToolsPick`), and a save sent with one anyway is refused
  with its name, so a forged form saves nothing. Through a section a master's tool joins only
  with `master_tools` (`MishkaAutomation.Hub.Group.holds?/2`), so a section a site user picks
  never brings in what they may not see. A master may pick every tool.

  Everything else is read from the catalogue and the installer's state in memory: no query. An
  MCP that holds servers reads their tools once more for the check of what it holds
  (`MishkaAutomation.Hub.Servers.site_tools/1`).
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Hub.{Catalog, Group, Rule, Servers}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @shape ~r/^[a-z0-9_]+([:.][a-z0-9_]+)+$/
  @longest 160

  @impl true
  def validate(changeset, _opts, context) do
    actor = Map.get(context, :actor)
    master? = is_nil(actor) or AdminSite.master?(actor)
    tools = changeset |> list(:tools) |> Enum.uniq()
    apps = list(changeset, :apps)
    tool_groups = list(changeset, :tool_groups)
    servers = changeset |> list(:servers) |> Enum.uniq()

    with :ok <- something(tools, apps, tool_groups ++ servers),
         :ok <- tools(tools),
         :ok <- apps(apps, changeset, master?),
         :ok <- tool_groups(tool_groups),
         :ok <- servers(servers, changeset),
         :ok <- excludes(list(changeset, :excludes)),
         :ok <- not_emptied(changeset, tools, apps, tool_groups, servers, actor),
         :ok <- master_tools(changeset, master?) do
      masters_only(tools, master?)
    end
  end

  defp list(changeset, field), do: changeset |> Changeset.get_attribute(field) |> List.wrap()

  defp something([], [], []),
    do:
      {:error,
       field: :tools,
       message: gettext("Pick at least one tool, a whole extension, a group or a server.")}

  defp something(_tools, _apps, _tool_groups), do: :ok

  defp tools(tools) do
    most = MishkaAutomation.HubMcp.most_tools()

    cond do
      length(tools) > most ->
        {:error,
         field: :tools, message: gettext("An MCP holds {$most} tools at most.", most: most)}

      not Enum.all?(tools, &tool_name?/1) ->
        {:error, field: :tools, message: gettext("Each tool is named as the Library names it.")}

      true ->
        :ok
    end
  end

  defp apps(apps, changeset, master?) do
    known = known_apps()
    site_id = site_id(changeset)
    added = apps -- List.wrap(changeset.data && Map.get(changeset.data, :apps))

    case Enum.find(apps, &(not MapSet.member?(known, &1))) || off(added, site_id, master?) do
      nil ->
        :ok

      app ->
        {:error,
         field: :apps,
         message: gettext("{$app} is no extension this site has on.", app: to_string(app))}
    end
  end

  # An application a site user adds that is off on the MCP's site: their picker never shows it.
  defp off(_added, _site_id, true), do: nil
  defp off(added, site_id, false), do: Enum.find(added, &(not Catalog.app_on?(&1, site_id)))

  defp known_apps do
    Catalog.tools()
    |> Enum.map(& &1.app)
    |> Enum.concat(Enum.map(Extensions.installable(), & &1.app))
    |> Enum.reject(&is_nil/1)
    |> MapSet.new()
  end

  defp tool_groups(tool_groups) do
    tags = for %{group: tag} <- Catalog.tools(), is_binary(tag), into: MapSet.new(), do: tag

    case Enum.find(tool_groups, &(not MapSet.member?(tags, &1))) do
      nil ->
        :ok

      tag ->
        {:error,
         field: :tool_groups,
         message: gettext("No tool carries the group {$group}.", group: to_string(tag))}
    end
  end

  # Only the servers it adds are read: one a site removed later stays, and offers nothing.
  defp servers(servers, changeset) do
    case servers -- List.wrap(changeset.data && Map.get(changeset.data, :servers)) do
      [] -> :ok
      added -> added |> live_servers(site_id(changeset)) |> all_found(added)
    end
  end

  defp live_servers(added, site_id) when is_binary(site_id) do
    MishkaAutomation.HubServer
    |> Ash.Query.for_read(:live)
    |> Ash.Query.filter(id in ^added)
    |> Ash.Query.select([:id])
    |> Ash.read(authorize?: false, tenant: site_id)
  end

  defp live_servers(_added, _no_site), do: {:ok, []}

  defp all_found({:ok, found}, added) when length(found) == length(added), do: :ok

  defp all_found(_fewer, _added),
    do:
      {:error,
       field: :servers, message: gettext("Pick an outside server this site has, not removed.")}

  defp excludes(excludes) do
    case Enum.find(excludes, &(not exclude?(&1))) do
      nil ->
        :ok

      _bad ->
        {:error,
         field: :excludes,
         message: gettext("Leave out a tool by its name, or by a pattern such as runtime:*.")}
    end
  end

  defp exclude?(text) when is_binary(text),
    do: match?({:ok, :tool, _}, Rule.tool_shape(:tool, text))

  defp exclude?(_text), do: false

  # Picks that hold some of the site's tools, but none once the leave-outs and Read only count.
  defp not_emptied(changeset, tools, apps, tool_groups, servers, actor) do
    site_id = site_id(changeset)
    excludes = list(changeset, :excludes)

    reads_only =
      Changeset.get_attribute(changeset, :reads_only) == true or
        Changeset.get_attribute(changeset, :access) == :open

    picks = %{
      key: "form",
      label: "form",
      holds: ((apps == [] and tool_groups == [] and servers == []) && :picked) || :sections,
      tools: tools,
      apps: apps,
      tool_groups: tool_groups,
      servers: servers,
      master_tools: Changeset.get_attribute(changeset, :master_tools) == true
    }

    with true <- is_binary(site_id) and (excludes != [] or reads_only),
         {:ok, bare} <- Group.builder(picks),
         {:ok, kept} <-
           Group.builder(Map.merge(picks, %{excludes: excludes, reads_only: reads_only})),
         offered =
           Catalog.tools()
           |> Enum.concat(outside(servers, site_id))
           |> Catalog.on_site(site_id)
           |> Catalog.seen_by(actor),
         [_ | _] <- Catalog.made_names(bare, offered),
         [] <- Catalog.made_names(kept, offered) do
      emptied(excludes)
    else
      _holds_some -> :ok
    end
  end

  defp outside([], _site_id), do: []
  defp outside(_servers, site_id), do: Servers.site_tools(site_id)

  defp emptied([]),
    do:
      {:error,
       field: :reads_only,
       message: gettext("Every tool it holds changes something; Read only leaves it none.")}

  defp emptied(_excludes),
    do:
      {:error,
       field: :excludes,
       message: gettext("These leave-outs take out every tool it holds. Leave fewer out.")}

  defp master_tools(_changeset, true), do: :ok

  defp master_tools(changeset, false) do
    case Changeset.changing_attribute?(changeset, :master_tools) and
           Changeset.get_attribute(changeset, :master_tools) !=
             (changeset.data && Map.get(changeset.data, :master_tools)) do
      true ->
        {:error,
         field: :master_tools,
         message: gettext("Only a master may bring in the tools only a master may use.")}

      false ->
        :ok
    end
  end

  defp masters_only(_tools, true), do: :ok

  defp masters_only(tools, false) do
    master = Catalog.master_only()

    case Enum.find(tools, &MapSet.member?(master, &1)) do
      nil ->
        :ok

      tool ->
        {:error, field: :tools, message: gettext("Only a master may pick {$tool}.", tool: tool)}
    end
  end

  defp site_id(changeset),
    do:
      Changeset.get_attribute(changeset, :site_id) || changeset.tenant ||
        (changeset.data && changeset.data.site_id)

  defp tool_name?(name) when is_binary(name),
    do: byte_size(name) <= @longest and Regex.match?(@shape, name)

  defp tool_name?(_name), do: false
end
