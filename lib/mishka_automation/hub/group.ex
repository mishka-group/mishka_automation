# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Group do
  @moduledoc """
  A tool group of the MCP hub (#171): a set of tools with its own address,
  `https://<site host>/mcp/<path>`, so a key or a sign-in is given only what its work needs. A
  plugin of `"hub:groups"` adds one as a plain map; Automation's own
  (`MishkaAutomation.Hooks.HubGroups`) are on the same event:

      defmodule MyShop.Hub.Groups do
        use MishkaInstaller.Event.Hook, event: "hub:groups", initial: %{priority: 50}

        @impl true
        def call(%{groups: groups} = data),
          do: {:reply, %{data | groups: groups ++ [%{key: "shop", label: "The shop", apps: [:my_shop]}]}}
      end

    * `key`: lower-case words (small letters, digits, `_` and `-`), the group's name in a key
      and in a tool's `group`;
    * `path`: the last part of its address, the key unless set;
    * `open_to`: `:staff`, `:site_user` for a group a site may open to its users (#176), or
      `:anyone` for an open MCP (#188 stage 7), which nobody signs in to;
    * `mode`: `:search` (the hub lists its fixed tools and the caller finds the rest) or `:full`
      (every tool listed, #185); a `:full` group whose list is over the site's budget is listed as
      `:search` (`MishkaAutomation.Hub.Protocol.Full.as_listed/3`);
    * `list`: how an admin chose to send an MCP's tools (`MishkaAutomation.HubMcp`'s
      `list_mode`): `:auto` (by `mode` and the budget, the default), `:search` (always searched)
      or `:full` (always the full list, whatever the budget);
    * `holds`: `:all` (every tool), `:reads` (every tool that only reads), `:listed` (only
      the tools that name this group, those of the applications in `apps` that name no group,
      and those whose name starts with one of `also`), `:picked` (only the tools named in
      `tools`, whatever group they name) or `:sections` (an MCP an admin made of whole sections,
      ADR 0035: every tool of the applications in `apps`, of the groups in `tool_groups` and of
      the outside servers in `servers`, now and later, and the tools named in `tools`; a master's
      tool, `open_to: :master`, comes in by a section only with `master_tools`, and by name as
      `:picked` takes it);
    * `tool_groups` and `master_tools`: a `:sections` group's whole groups (the `group` tags its
      tools carry, such as `content`) and whether its sections bring in a master's tools;
    * `servers`: a `:sections` group's whole outside servers, by id (`MishkaAutomation.HubServer`
      on its site): every tool the server lists, a tool it lists later too (a tool's
      `server_id`);
    * `excludes`: tool names or patterns (`runtime:*`, `MishkaAutomation.Hub.Rule.names?/2`) a
      group of any kind never holds, whatever else brings them in;
    * `also`: the `<prefix>:<resource>` starts of the names of other groups' tools a `:listed`
      group holds as well, for an extension whose tools name a group of their own: Content takes
      the core's pages, layouts, components, error pages and media (`runtime:page`) so. A whole
      name takes that one tool (`receipts.read`);
    * `tools`: the names of a `:picked` group's tools;
    * `access`: who may use a group an admin made (`MishkaAutomation.HubMcp`): `:staff`,
      `:people` (its list), `:everyone` of the site or `:open` (anyone, with no sign-in,
      `MishkaAutomation.Hub.Open`); nil for a group in code, which `open_to` and the site's
      switches decide (`MishkaAutomation.Hub.Auth.may_use?/2`);
    * `calls_a_minute` and `calls_a_minute_each`: an open MCP's own limits, of every address and
      of one (`MishkaAutomation.Hub.OpenLimits`); nil for any other group;
    * `mcp_id`: the id of the `MishkaAutomation.HubMcp` row it was made from, nil for a group in
      code;
    * `reads_only`: `true` for a group that offers only the tools that read, whatever its tools
      say, as a read-only key gets: the `account` group of site users is one, so a buyer's key
      sees their own things and never changes anything, nothing that moves money among them;
    * `rules`: the rules an admin kept on the MCP (`MishkaAutomation.Hub.Rule`, kept as
      `MishkaAutomation.HubRule` rows and read from memory, `MishkaAutomation.Hub.Rules.Kept.of_row/1`), which hold only for a caller through this group
      (`MishkaAutomation.Hub.Rules.of_group/1`, with `reads_only` as one more).

  The plugins are asked with the site (`%{groups: [], site_id: site_id, only: key_or_nil}`): a
  plugin may answer per site, and `only` names the one key or address the caller looks for, so a
  plugin that reads its groups may read only that one (`MishkaAutomation.Hooks.HubMadeGroups` adds
  the site's MCPs, after the groups in code, and reads nothing when one of them answers `only`).

  A group of the same key as one before it is dropped; a map that does not build is dropped with
  one warning (`MishkaAutomation.Hub.Catalog.groups/1`).
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :key, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=40, regex=^[a-z0-9_-]+$)"

    field :label, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, max_len=80)"

    field :summary, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=300])"

    field :path, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[string, max_len=40, regex=^[a-z0-9_-]+$])"

    field :open_to, atom(),
      default: :staff,
      derives: "validate(enum=Atom[staff::site_user::anyone])"

    field :mode, atom(), default: :search, derives: "validate(enum=Atom[search::full])"
    field :list, atom(), default: :auto, derives: "validate(enum=Atom[auto::search::full])"

    field :holds, atom(),
      default: :listed,
      derives: "validate(enum=Atom[all::reads::listed::picked::sections])"

    field :apps, list(atom()), default: [], derives: "validate(list)"
    field :also, list(String.t()), default: [], derives: "validate(list)"
    field :reads_only, boolean(), default: false, derives: "validate(boolean)"
    field :tools, list(String.t()), default: [], derives: "validate(list)"
    field :tool_groups, list(String.t()), default: [], derives: "validate(list)"
    field :servers, list(String.t()), default: [], derives: "validate(list)"
    field :excludes, list(String.t()), default: [], derives: "validate(list)"
    field :master_tools, boolean(), default: false, derives: "validate(boolean)"

    field :access, atom(),
      derives: "validate(optional=[enum=Atom[staff::people::everyone::open]])"

    field :calls_a_minute, integer(), derives: "validate(optional=[integer])"
    field :calls_a_minute_each, integer(), derives: "validate(optional=[integer])"

    field :mcp_id, String.t(), derives: "validate(optional=[string, uuid])"
    field :rules, list(struct()), default: [], derives: "validate(list)"
  end

  @doc "The last part of the group's address: its `path`, else its key."
  @spec address(t()) :: String.t()
  def address(%__MODULE__{path: path}) when is_binary(path) and path != "", do: path
  def address(%__MODULE__{key: key}), do: key

  @doc """
  `group` as a key sends it (`MishkaAutomation.HubClient`'s `list_mode`, ADR 0035 point 6): as it
  is for nil, else always searched (`:search`) or always the full list (`:full`), whatever the
  group or its MCP chose. `MishkaAutomation.Hub.Auth` hands a caller this group, so the protocol,
  `tools/list` and `find_tools` follow the key. No query.
  """
  @spec listed_as(t(), :search | :full | nil) :: t()
  def listed_as(%__MODULE__{} = group, nil), do: group

  def listed_as(%__MODULE__{} = group, mode) when mode in [:search, :full],
    do: %{group | list: mode, mode: mode}

  @doc "`group` with the tools `names` and no other, listed in full: for a caller that is kept to them."
  @spec only(t(), [String.t()]) :: t()
  def only(%__MODULE__{} = group, names),
    do: %{listed_as(group, :full) | holds: :picked, tools: names}

  @doc """
  Whether `group` holds no tool that changes something, so a key on it only reads whatever its own
  Read only says. No query.
  """
  @spec only_reads?(t()) :: boolean()
  def only_reads?(%__MODULE__{holds: holds, reads_only: reads_only}),
    do: reads_only or holds == :reads

  @doc "Whether `group` is an open MCP: anyone may call it, with no sign-in."
  @spec open?(t()) :: boolean()
  def open?(%__MODULE__{access: :open}), do: true
  def open?(%__MODULE__{}), do: false

  @doc "Whether an admin made `group` on the hub page (`MishkaAutomation.HubMcp`), not code."
  @spec made?(t()) :: boolean()
  def made?(%__MODULE__{mcp_id: mcp_id}), do: is_binary(mcp_id)

  @doc """
  Whether `group` holds `tool` (a `MishkaAutomation.Hub.Tool`): never one its `excludes` name,
  else as its `holds` says (see the moduledoc). No query.
  """
  @spec holds?(t(), MishkaAutomation.Hub.Tool.t()) :: boolean()
  def holds?(%__MODULE__{excludes: [_ | _]} = group, %{name: name} = tool) when is_binary(name),
    do: not excluded?(group, name) and held?(group, tool)

  def holds?(group, tool), do: held?(group, tool)

  @doc "Whether one of `group`'s `excludes` (a name or a pattern) names the tool `name`. No query."
  @spec excluded?(t(), String.t()) :: boolean()
  def excluded?(%__MODULE__{excludes: excludes}, name) when is_binary(name),
    do: Enum.any?(excludes, &MishkaAutomation.Hub.Rule.names?(&1, name))

  defp held?(%__MODULE__{holds: :picked, tools: tools}, %{name: name}), do: name in tools
  defp held?(%__MODULE__{holds: :picked}, _tool), do: false

  defp held?(%__MODULE__{holds: :sections} = group, %{name: name} = tool),
    do: name in group.tools or (in_section?(group, tool) and master_ok?(group, tool))

  defp held?(%__MODULE__{holds: :all}, _tool), do: true
  defp held?(%__MODULE__{holds: :reads}, %{risk: :read}), do: true
  defp held?(%__MODULE__{key: key}, %{group: key}), do: true

  defp held?(%__MODULE__{holds: :listed, apps: apps, also: also}, tool),
    do:
      (is_nil(Map.get(tool, :group)) and Map.get(tool, :app) in apps) or
        also?(also, Map.get(tool, :name))

  defp held?(_group, _tool), do: false

  defp also?(also, name) when is_binary(name),
    do: name in also or String.starts_with?(name, Enum.map(also, &(&1 <> ":")))

  defp also?(_also, _name), do: false

  defp in_section?(group, tool),
    do:
      Map.get(tool, :app) in group.apps or
        in_tool_group?(group.tool_groups, Map.get(tool, :group)) or
        in_server?(group.servers, Map.get(tool, :server_id))

  defp in_tool_group?(_tool_groups, nil), do: false
  defp in_tool_group?(tool_groups, tag), do: tag in tool_groups

  defp in_server?(_servers, nil), do: false
  defp in_server?(servers, server_id), do: server_id in servers

  defp master_ok?(%__MODULE__{master_tools: true}, _tool), do: true
  defp master_ok?(_group, tool), do: Map.get(tool, :open_to) != :master
end
