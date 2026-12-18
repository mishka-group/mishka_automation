# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubMcpPage do
  @moduledoc """
  One MCP's own parts (`automation.hub.mcp`, `MishkaAutomation.Events.hub_mcp_page/0`, #188),
  registered on `"dashboard:page_parts"` like any extension's, so an extension adds a tab or a
  button to the page the same way. Each is given the MCP as `record` (a
  `MishkaAutomation.Hub.Page.McpPage` map, built in or made) and
  `%{actor:, site_id:, record:, origin:, registration?:}` as its context.

    * `:tab`: `tools` (10, its tools, and "What I get" for one person), `rules` (15, its rules
      for agents, `MishkaAutomationWeb.Hub.RowRules`, #193), `people` (20: the people
      on its list, with Add people and Take off the list, for an MCP of listed people; else who
      has a key or a sign-in on it), `keys` (30, "Keys and sign-ins", with New key and End it),
      `calls` (40) and `connect` (50, its address and each agent's setup,
      `MishkaAutomationWeb.Hub.Connect`); an MCP open to anyone (#188 stage 7) has no `people`
      and no `keys` tab, and no `new_key`;
    * `:header_action`: `copy` (5, copied in the browser: the page draws it with
      `MishkaCmsCoreWeb.Live.Admin.LivePage.copy/2`), `edit` (10), `pause` (20) or `resume` (20), `remove` (50,
      Archive, always last so the row's right end never moves when Pause turns into Resume),
      each for the hub's manage area on a made MCP only; `turn_off` (20) or `turn_on` (20) for
      the hub's manage area on a built-in MCP, which is never deleted (#198, ADR 0028); and
      `new_key` (40, the hub's keys area, while it is on).
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomationWeb.Hub.{Actions, McpTabs}

  @page MishkaAutomation.Events.hub_mcp_page()
  @keys [
    "admin:dashboard:automation:hub:keys",
    "admin:dashboard:automation:hub:manage",
    "admin:api:automation:hub:keys",
    "admin:api:automation:hub:manage"
  ]
  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]

  @impl true
  def call(%{page: @page, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ tabs()}}

  def call(%{page: @page, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ actions()}}

  def call(data), do: {:reply, data}

  @doc "One MCP's own tabs."
  @spec tabs() :: [map()]
  def tabs do
    [
      %{
        key: "tools",
        label: gettext_noop("Tools"),
        order: 10,
        count: {__MODULE__, :tools_count},
        component: MishkaAutomationWeb.Hub.McpTools
      },
      %{
        key: "rules",
        label: gettext_noop("Rules"),
        order: 15,
        count: {__MODULE__, :rules_count},
        render: {MishkaAutomationWeb.Hub.RowRules, :mcp}
      },
      %{
        key: "people",
        label: gettext_noop("People"),
        order: 20,
        count: {__MODULE__, :people_count},
        shown?: {__MODULE__, :keyed?},
        render: {McpTabs, :people}
      },
      %{
        key: "keys",
        label: gettext_noop("Keys and sign-ins"),
        order: 30,
        count: {__MODULE__, :keys_count},
        shown?: {__MODULE__, :keyed?},
        render: {McpTabs, :keys}
      },
      %{key: "calls", label: gettext_noop("Calls"), order: 40, render: {McpTabs, :calls}},
      %{key: "connect", label: gettext_noop("Connect"), order: 50, render: {McpTabs, :connect}}
    ]
  end

  @doc "One MCP's own buttons in its head."
  @spec actions() :: [map()]
  def actions do
    [
      %{
        key: "copy",
        label: gettext_noop("Copy the address"),
        order: 5,
        icon: "copy"
      },
      %{
        key: "edit",
        label: gettext_noop("Edit"),
        order: 10,
        icon: "edit",
        permissions: @manage,
        shown?: {__MODULE__, :made?},
        handle: {Actions, :edit_mcp}
      },
      %{
        key: "pause",
        label: gettext_noop("Pause"),
        order: 20,
        icon: "pause",
        permissions: @manage,
        shown?: {__MODULE__, :on?},
        handle: {Actions, :pause_mcp}
      },
      %{
        key: "resume",
        label: gettext_noop("Resume"),
        order: 20,
        icon: "play",
        permissions: @manage,
        shown?: {__MODULE__, :paused?},
        handle: {Actions, :resume_mcp}
      },
      %{
        key: "turn_off",
        label: gettext_noop("Turn off"),
        order: 20,
        icon: "pause",
        tone: :danger,
        permissions: @manage,
        shown?: {__MODULE__, :built_in_on?},
        handle: {Actions, :ask_group_off}
      },
      %{
        key: "turn_on",
        label: gettext_noop("Turn on"),
        order: 20,
        icon: "play",
        permissions: @manage,
        shown?: {__MODULE__, :built_in_off?},
        handle: {Actions, :group_on}
      },
      %{
        key: "remove",
        label: gettext_noop("Archive"),
        order: 50,
        icon: "trash",
        tone: :danger,
        permissions: @manage,
        shown?: {__MODULE__, :made?},
        handle: {Actions, :ask_remove_mcp}
      },
      %{
        key: "new_key",
        label: gettext_noop("New key"),
        order: 40,
        icon: "lock",
        permissions: @keys,
        shown?: {__MODULE__, :usable?},
        handle: {Actions, :new_mcp_key}
      }
    ]
  end

  @doc "The count on the Rules tab: its own rules, and Read only when it is on."
  @spec rules_count(map()) :: non_neg_integer()
  def rules_count(%{record: %{id: id}, reads_only: reads_only}) when is_binary(id),
    do: length(Kept.of_row({:mcp, id})) + if(reads_only, do: 1, else: 0)

  def rules_count(%{reads_only: true}), do: 1
  def rules_count(_view), do: 0

  @doc "The count on the Tools tab: every tool the MCP holds."
  @spec tools_count(map()) :: non_neg_integer()
  def tools_count(%{tools: tools}), do: length(tools)

  @doc "The count on the People tab: the people on its list, else the people on its keys."
  @spec people_count(map()) :: non_neg_integer() | nil
  def people_count(%{access: :people, listed: listed}) when is_integer(listed), do: listed
  def people_count(%{numbers: %{people: people}}), do: people
  def people_count(_view), do: nil

  @doc "The count on the Keys and sign-ins tab: its live keys and sign-ins."
  @spec keys_count(map()) :: non_neg_integer() | nil
  def keys_count(%{numbers: %{keys: keys}}), do: keys
  def keys_count(_view), do: nil

  @doc "Whether the page's MCP was made on a site: only such an MCP is changed here."
  @spec made?(map()) :: boolean()
  def made?(%{record: %{built_in?: false}}), do: true
  def made?(_context), do: false

  @doc "Whether the page's MCP is a made one that is on (not one a master's closed site holds shut)."
  @spec on?(map()) :: boolean()
  def on?(%{record: %{built_in?: false, paused?: false, closed?: false}}), do: true
  def on?(_context), do: false

  @doc "Whether the page's MCP is a made one that is paused (and not held shut by a closed site)."
  @spec paused?(map()) :: boolean()
  def paused?(%{record: %{built_in?: false, paused?: true, closed?: false}}), do: true
  def paused?(_context), do: false

  @doc """
  Whether the page's MCP is a built-in one that is on where the page looks and may be turned off:
  not the one new keys start on, which stays on.
  """
  @spec built_in_on?(map()) :: boolean()
  def built_in_on?(%{record: %{built_in?: true, off?: false, starts_keys?: false}}), do: true
  def built_in_on?(_context), do: false

  @doc "Whether the page's MCP is a built-in one turned off where the page looks."
  @spec built_in_off?(map()) :: boolean()
  def built_in_off?(%{record: %{built_in?: true, off?: true}}), do: true
  def built_in_off?(_context), do: false

  @doc """
  Whether a key can be made on the page's MCP: it is on (a built-in one not turned off), on one
  site, and not open to anyone.
  """
  @spec usable?(map()) :: boolean()
  def usable?(%{record: %{access: :open}}), do: false
  def usable?(%{record: %{off?: true}}), do: false
  def usable?(%{record: %{paused?: false, site_id: site_id}}) when is_binary(site_id), do: true
  def usable?(_context), do: false

  @doc """
  Whether the page's MCP has people and keys at all: an MCP open to anyone (#188 stage 7) has
  neither, so it has no People and no Keys tab.
  """
  @spec keyed?(map()) :: boolean()
  def keyed?(%{record: %{access: :open}}), do: false
  def keyed?(_context), do: true
end
