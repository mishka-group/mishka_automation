# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.Facts do
  @moduledoc """
  What the MCP hub page (#181) shows that is not a table: the facts of its address card, its tool
  groups, the servers behind it and Automation's own tools, each counted from the catalogue
  (`MishkaAutomation.Hub.Catalog`) and the call log, never typed.

      Facts.read(user, site_id, "https://example.com")
      #=> {:ok, %{address: "https://example.com/mcp/all", tools: 64, sources: 5, numbers: %{…}, …}}

  `read/3` is six queries: the day's numbers of the site (`MishkaAutomation.Hub.Numbers.of/1`), the
  last 24 hours of every inside server in one read (`MishkaAutomation.Hub.Numbers.inside/3`),
  two counts of the clients the reader may see, one read of the outside servers (a count on All
  sites) and the full groups' read of them as the reader (none on All sites); the catalogue is in
  memory, from the installed extensions. `tools` and `sources` count what the Library counts
  (`MishkaAutomation.Hub.Catalog.count/1`): the tools that can be called, the site's outside
  servers' among them. A master on All sites (`site_id` nil) has no day's numbers: they are per
  site.

  ## What the tool list costs a model

  A group's cost is an estimate, about a quarter of the bytes of what the hub hands a model for it:
  in `:search` mode the fixed tools of the door (`MishkaAutomation.HubDoor`), which never grow; in
  `:full` mode the very definitions `tools/list` adds for the person on the page (name,
  description and input schema, `MishkaAutomation.Hub.Protocol.Full.definitions/1`), as a key of
  theirs that may change things would get them; on All sites every tool the group holds. The
  page says it is an estimate. The full groups add one read of the site's outside servers for
  them all (`MishkaAutomation.Hub.Catalog.for_each/2`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Caller, Catalog, Group, Numbers, Servers}
  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.{HubClient, HubServer}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @outside_fields [
    :id,
    :site_id,
    :name,
    :prefix,
    :group,
    :first_rule,
    :tools,
    :health,
    :down_since
  ]
  @door [:find_tools, :describe_tool, :call_tool, :decision_status, :lua_docs, :lua_eval]
  @context 32_000

  @typedoc "One tool group as the page draws it."
  @type group :: %{
          key: String.t(),
          label: String.t(),
          summary: String.t() | nil,
          path: String.t(),
          mode: :search | :full,
          open_to: :staff | :site_user,
          tools: non_neg_integer(),
          tokens: pos_integer(),
          share: non_neg_integer()
        }

  @typedoc "One server behind the hub: an installed application and its tools."
  @type server :: %{
          app: atom() | nil,
          key: String.t() | :other,
          name: String.t(),
          tools: non_neg_integer(),
          reads: non_neg_integer(),
          numbers: MishkaAutomation.Hub.Numbers.server_numbers() | nil
        }

  @doc """
  The facts of the page for `actor` on `site_id` (nil on All sites) at `origin`, the address the
  page is on (`"https://example.com"`): the catalogue's counts, groups, servers and Automation's
  tools, the site's numbers of the day, and the clients `actor` may see (`all`, and `connected`
  now).
  """
  @spec read(map(), String.t() | nil, String.t()) :: {:ok, map()} | {:error, term()}
  def read(actor, site_id, origin) do
    tools = Catalog.tools()

    with {:ok, numbers} <- Numbers.of(site_id),
         {:ok, by_server} <- Numbers.inside(site_id, owners(tools)),
         {:ok, clients} <- clients(actor, site_id),
         {:ok, {outside, servers}} <- outside_servers(actor, site_id) do
      counted = Catalog.count(tools ++ Enum.flat_map(servers, &Servers.hub_tools/1))

      {:ok,
       %{
         address: address(origin),
         tools: counted.tools,
         sources: counted.sources,
         server_rows: Enum.map(servers(tools), &%{&1 | numbers: Map.get(by_server, &1.key)}),
         groups: groups(tools, page_caller(actor, site_id)),
         workflow_tools: workflow_tools(tools),
         numbers: numbers,
         connected: clients.connected,
         clients: clients,
         outside: outside,
         unreachable: unreachable(servers),
         site_id: site_id
       }}
    end
  end

  # The outside servers that do not answer, for the banner: who, since when, and how many tools
  # are off the hub with it.
  defp unreachable(servers) do
    for %{health: :unreachable} = server <- servers do
      %{
        id: server.id,
        name: server.name,
        since: server.down_since,
        tools: length(server.tools || [])
      }
    end
  end

  @doc """
  How many clients `actor` may see on `site_id` (every site's for a master on All sites): `all`,
  and those `connected` now. Two counts through the Clients table's own read, so each matches its
  list.
  """
  @spec clients(map(), String.t() | nil) ::
          {:ok, %{all: non_neg_integer(), connected: non_neg_integer()}} | {:error, term()}
  def clients(actor, site_id) do
    action = (is_nil(site_id) && :master_hub_list) || :hub_list

    with {:ok, all} <- count(action, %{}, actor, site_id),
         {:ok, connected} <- count(action, %{connected: true}, actor, site_id) do
      {:ok, %{all: all, connected: connected}}
    end
  end

  @doc """
  How many outside servers (`MishkaAutomation.HubServer`, #183) `actor` may see on `site_id`
  (every site's for a master on All sites), through the Outside table's own read, so it matches
  its list. Someone who may not see the servers counts none. On one site it is one read of the
  servers, whose tools the page counts with the CMS's own (`MishkaAutomation.Hub.Catalog.count/1`,
  as the Library does); on All sites one count, since the Library counts no outside tools there.
  """
  @spec outside(map(), String.t() | nil) :: {:ok, non_neg_integer()}
  def outside(actor, site_id) do
    with {:ok, {count, _servers}} <- outside_servers(actor, site_id), do: {:ok, count}
  end

  defp outside_servers(actor, nil) do
    case HubServer
         |> Ash.Query.for_read(:master_hub_list, %{}, actor: actor)
         |> Ash.count() do
      {:ok, count} -> {:ok, {count, []}}
      {:error, _forbidden} -> {:ok, {0, []}}
    end
  end

  defp outside_servers(actor, site_id) do
    case HubServer
         |> Ash.Query.for_read(:hub_list, %{}, actor: actor, tenant: site_id)
         |> Ash.Query.select(@outside_fields)
         |> Ash.read() do
      {:ok, servers} -> {:ok, {length(servers), servers}}
      {:error, _forbidden} -> {:ok, {0, []}}
    end
  end

  defp count(action, args, actor, site_id) do
    HubClient
    |> Ash.Query.for_read(action, args, actor: actor, tenant: site_id)
    |> Ash.count()
  end

  @doc "The address of the group `path` at `origin`; `all`, the group that holds every tool, unless given."
  @spec address(String.t(), String.t()) :: String.t()
  def address(origin, path \\ "all"), do: String.trim_trailing(origin, "/") <> "/mcp/" <> path

  @doc "The command that adds the hub to Claude Code."
  @spec command(String.t()) :: String.t()
  def command(address), do: "claude mcp add --transport http mishka " <> address

  @doc """
  Every tool group with its tools and the estimated cost of its list (see the moduledoc); a full
  group's cost as `caller` would be handed it, every tool it holds when there is no caller.
  """
  @spec groups([MishkaAutomation.Hub.Tool.t()], Caller.t() | nil) :: [group()]
  def groups(tools \\ Catalog.tools(), caller \\ nil) do
    door = door_bytes()
    groups = Catalog.groups()
    listed = listed(groups, caller)

    for %Group{} = group <- groups do
      held = Enum.filter(tools, &Group.holds?(group, &1))
      tokens = tokens(group.mode, Map.get(listed, group.key, held), door)

      %{
        key: group.key,
        label: words(group.label),
        summary: group.summary && words(group.summary),
        path: Group.address(group),
        mode: group.mode,
        open_to: group.open_to,
        tools: length(held),
        tokens: tokens,
        share: min(100, div(tokens * 100, @context))
      }
    end
  end

  @doc """
  The groups of the hub that hold the tool `name`, each `%{key, label, path, open_to}`, in the
  catalogue's order: `[]` when no installed extension declares it. No query.
  """
  @spec groups_of(String.t()) :: [map()]
  def groups_of(name) when is_binary(name) do
    case Enum.find(Catalog.tools(), &(&1.name == name)) do
      nil ->
        []

      tool ->
        for %Group{} = group <- Catalog.groups(), Group.holds?(group, tool) do
          %{
            key: group.key,
            label: words(group.label),
            path: Group.address(group),
            open_to: group.open_to
          }
        end
    end
  end

  @doc """
  What the tool group `key` reads as where a person sees it: its catalogue label, translated now
  (`"dev"` reads "Automation"), or the key itself when no installed extension declares that group
  any more. No query.
  """
  @spec group_label(String.t() | nil) :: String.t()
  def group_label(key) do
    case Catalog.group(key) do
      %Group{label: label} -> words(label)
      nil -> to_string(key)
    end
  end

  defp words(text), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", text)

  defp tokens(:search, _held, door), do: max(div(door, 4), 1)

  defp tokens(:full, tools, _door) do
    tools
    |> Full.definitions()
    |> JSON.encode!()
    |> byte_size()
    |> div(4)
    |> max(1)
  end

  # The tools each full group hands `caller`, with one read of the outside servers for them all.
  defp listed(_groups, nil), do: %{}

  defp listed(groups, caller),
    do: Catalog.for_each(caller, for(%Group{mode: :full, key: key} <- groups, do: key))

  defp page_caller(_actor, nil), do: nil

  defp page_caller(actor, site_id) do
    case Caller.builder(%{
           user: AccessPermissions.with_permissions(actor),
           site_id: site_id,
           group: "all",
           read_only: false
         }) do
      {:ok, caller} -> caller
      {:error, _not_a_person} -> nil
    end
  end

  defp door_bytes do
    @door
    |> Enum.map(fn name ->
      action = Ash.Resource.Info.action(MishkaAutomation.HubDoor, name)
      %{name: name, description: (action && action.description) || ""}
    end)
    |> JSON.encode!()
    |> byte_size()
  end

  @doc "The share of a small model's context window (#{@context} tokens) a list takes."
  @spec context() :: pos_integer()
  def context, do: @context

  @doc """
  The servers behind the hub: each source of tools (`MishkaAutomation.Hub.Catalog.count/1`), the
  most tools first. The CMS's own tools are one, whether their resource names an application or
  not, as in the Library.
  """
  @spec servers([MishkaAutomation.Hub.Tool.t()]) :: [server()]
  def servers(tools \\ Catalog.tools()) do
    tools
    |> Enum.group_by(& &1.source)
    |> Enum.map(fn {source, held} ->
      %{
        app: Enum.find_value(held, & &1.app),
        key: source || :other,
        name: source || gettext("Other"),
        tools: length(held),
        reads: Enum.count(held, &(&1.risk == :read)),
        numbers: nil
      }
    end)
    |> Enum.sort_by(&{-&1.tools, &1.name})
  end

  # The server each tool belongs to, as `servers/1` keys them.
  defp owners(tools), do: Map.new(tools, &{&1.name, &1.source || :other})

  @doc """
  Automation's own tools by what they may do: "See" (they only read) and "Change and run" (the
  rest), each by name.
  """
  @spec workflow_tools([MishkaAutomation.Hub.Tool.t()]) :: [
          %{key: String.t(), tools: [MishkaAutomation.Hub.Tool.t()]}
        ]
  def workflow_tools(tools \\ Catalog.tools()) do
    own = Enum.filter(tools, &(&1.app == :mishka_automation))
    {reads, changes} = Enum.split_with(own, &(&1.risk == :read))
    [%{key: "see", tools: reads}, %{key: "change", tools: changes}]
  end

  @doc """
  The tool groups of `site_id` as a key form's choice cards: the groups in code, then the MCPs the
  site made (#188), each with its count of tools; one read of the site's MCPs, none with no site.
  """
  @spec group_options(String.t() | nil) :: [keyword()]
  def group_options(site_id \\ nil) do
    built_in =
      for group <- groups() do
        [
          label: gettext("{$group} · {$count} tools", group: group.label, count: group.tools),
          value: group.key,
          description: group.summary
        ]
      end

    built_in ++ for(group <- made(site_id), do: made_option(group))
  end

  defp made(nil), do: []
  defp made(site_id), do: site_id |> Catalog.groups() |> Enum.filter(&Group.made?/1)

  defp made_option(group),
    do: [
      label: gettext("{$group} · {$count} tools", group: group.label, count: length(group.tools)),
      value: group.key,
      description: group.summary
    ]

  @doc "The tool groups as the server form's choices."
  @spec server_group_options() :: [{String.t(), String.t()}]
  def server_group_options,
    do:
      for(
        group <- Catalog.groups(),
        do: {Gettext.dgettext(MishkaCmsCore.Gettext, "default", group.label), group.key}
      )

  @doc "The kinds of outside server as the server form's choice cards."
  @spec kind_options() :: [keyword()]
  def kind_options do
    for kind <- Servers.kinds(),
        do: [
          label: translated(kind.label),
          value: kind.key,
          description: translated(kind.summary)
        ]
  end

  @doc "The ways to sign in at an outside server as the server form's choice cards."
  @spec auth_options() :: [keyword()]
  def auth_options do
    for auth <- Servers.auths(),
        do: [
          label: translated(auth.label),
          value: auth.key,
          description: translated(auth.summary)
        ]
  end

  @doc "What a server's tools may do at first, as the server form's choice cards."
  @spec first_rule_options() :: [keyword()]
  def first_rule_options do
    [
      [
        label: gettext("Ask first, except reading"),
        value: "by_risk",
        description:
          gettext("A tool that says it only reads runs alone; every other asks a person first.")
      ],
      [
        label: gettext("Always ask first"),
        value: "ask",
        description: gettext("Every tool asks a person first.")
      ],
      [
        label: gettext("Off until I choose"),
        value: "off",
        description: gettext("No tool runs until you set it in the Library.")
      ]
    ]
  end

  @doc "Whether the server form's sign-in is a shared key."
  @spec key_sign_in?(map()) :: boolean()
  def key_sign_in?(state), do: MishkaAutomationWeb.FormState.value(state, :auth, "oauth") == "key"

  defp translated(nil), do: nil
  defp translated(text), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", text)

  @doc "How long a key lasts, as a key form's choices."
  @spec end_options() :: [{String.t(), String.t()}]
  def end_options do
    [
      {gettext("30 days"), "30"},
      {gettext("90 days"), "90"},
      {gettext("6 months, the longest"), "180"}
    ]
  end
end
