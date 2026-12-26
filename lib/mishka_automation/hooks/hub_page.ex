# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubPage do
  @moduledoc """
  The MCP hub pages' own parts (#181, #182), registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) like any other extension's, so an extension adds a
  section, a tab or a button to them the same way, and hides or reorders the hub's own on
  `"hub:sections"` (`MishkaAutomation.Events.hub_sections/0`).

  The MCP hub (`automation.hub`, `MishkaAutomation.Events.hub_page/0`):

    * `:panel`, each a section of the page, given the page's facts as `record` (an
      `Phoenix.LiveView.AsyncResult` of `MishkaAutomation.Hub.Page.Facts.read/2`) and its
      context `%{actor:, site_id:, origin:}`; `area` is `"wide"` for a section across the page,
      else it takes one of two columns:
      `automation.hub.address` (10), `automation.hub.clients` (20),
      `automation.hub.mcps` (30, wide: the built-in MCPs and "Made here"), `automation.hub.down` (35, wide, only while an outside server
      does not answer), `automation.hub.servers` (40, wide), the builder's `builder.open_to_agents`
      (45, wide, "Open to agents", ADR 0031), `automation.hub.workflows` (50, wide),
      `automation.hub.calls` (60), `automation.hub.tryout` (70);
    * `:header_action`: `automation.hub.new_key` (10, for a holder of the hub's keys area),
      `automation.hub.add_server` (20, the hub's manage area) and `automation.hub.new_mcp` (30, the
      hub's manage area).

  One outside server of the hub (`automation.hub.server`,
  `MishkaAutomation.Events.hub_server_page/0`, #183, #66):

    * `:tab`: `overview` (10), `tools` (20, each tool with its policy on the site), `sign_ins` (30,
      a server where each person signs in, each with End the sign-in) or `key` (30, "Key", a
      shared-key server), `calls` (40) and `safety` (50, its limits and the breaker), each given
      the server as `record` and `%{actor:, site_id:, record:, numbers:}`;
    * `:header_action`: `sign_in` (5, a server where each person signs in), `check` (10),
      `refresh` (20), `pick` (25, "Pick its tools", an API), `edit` (30), `rotate_key` (35, a shared-key server), `pause` (40) or
      `resume` (40) and `remove` (50, with a reason), all but the first two for the hub's manage
      area, each shown only when it can run.

  One inside server of the hub (`automation.hub.site_server`,
  `MishkaAutomation.Events.hub_site_server_page/0`, #66): `:tab`s `overview` (10), `tools` (20),
  `sign_ins` (30, that there is nothing to sign in to), `calls` (40) and `safety` (50)
  (`MishkaAutomationWeb.Hub.SiteServerTabs`), each given the server as `record`
  (`MishkaAutomation.Hub.Page.Facts.site_server/3`) and `%{actor:, site_id:, record:, numbers:}`.

  One client of the hub (`automation.hub.client`, `MishkaAutomation.Events.hub_client_page/0`):

    * `:tab`: `overview` (10), `tools` (15, "What it may call", `MishkaAutomationWeb.Hub.ClientTools`),
      `rules` (17, its rules for agents, `MishkaAutomationWeb.Hub.RowRules`, #193), `calls` (20)
      and `key` (30, "Key", an access key) or `sign_in` (30, "Sign-in", an agent), each given the
      client as `record` and `%{actor:, site_id:, record:, numbers:, origin:, heads:}` as its
      context (`heads`, the keys of the head's buttons the reader has);
    * `:header_action`: `change_scope` (10, the hub's manage area), `rotate` (20, a live key),
      `rotate_now` (21, a live key on a site whose rotate keeps the old key a while: rotate and
      stop the old one at once),
      `revoke` (30, a live key), `end_sign_in` (30, a live agent) and `connect_again` (40, a
      revoked key), each shown only when it can run.

  One person of People (`automation.person`, `MishkaAutomation.Events.person_page/0`, #176, #182):

    * `:tab`: `automation.person.agent_access` (40, "Agent access",
      `MishkaAutomationWeb.Hub.PersonAccess`, for the hub's manage area): the keys and agents that
      act as the person, with Revoke, and their sign-ins at outside servers, with End the
      sign-in; its presses are `MishkaAutomationWeb.Hub.Actions.person_access/2`.

  One tool of the Library (`automation.tool`, `MishkaAutomation.Events.tool_page/0`):

    * `:panel`: `automation.tool.hub` (10, `MishkaAutomationWeb.Hub.ToolHub`), under the
      Overview, given the tool as `record` and `%{actor:, site_id:, origin:, closed?:}` as its
      context (`closed?`: off here, or Never by a rule, so no agent finds it). An extension's own
      part of a tool's page is a `:panel` part of this page too.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Rules.Kept

  alias MishkaAutomationWeb.Hub.{
    Actions,
    ClientTabs,
    ClientTools,
    PersonAccess,
    Sections,
    ServerTabs,
    SiteServerTabs,
    ToolHub,
    Tryout
  }

  @hub MishkaAutomation.Events.hub_page()
  @client MishkaAutomation.Events.hub_client_page()
  @server MishkaAutomation.Events.hub_server_page()
  @site_server MishkaAutomation.Events.hub_site_server_page()
  @tool MishkaAutomation.Events.tool_page()
  @person MishkaAutomation.Events.person_page()
  @keys [
    "admin:dashboard:automation:hub:keys",
    "admin:dashboard:automation:hub:manage",
    "admin:api:automation:hub:keys",
    "admin:api:automation:hub:manage"
  ]
  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]

  @impl true
  def call(%{page: @hub, kind: :panel, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ sections()}}

  def call(%{page: @hub, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ hub_actions()}}

  def call(%{page: @client, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ client_tabs()}}

  def call(%{page: @client, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ client_actions()}}

  def call(%{page: @server, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ server_tabs()}}

  def call(%{page: @server, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ server_actions()}}

  def call(%{page: @site_server, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ site_server_tabs()}}

  def call(%{page: @tool, kind: :panel, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ [tool_part()]}}

  def call(%{page: @person, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ [person_tab()]}}

  def call(data), do: {:reply, data}

  @doc "The hub's tab on One person: what reaches the hub as them."
  @spec person_tab() :: map()
  def person_tab,
    do: %{
      key: "automation.person.agent_access",
      label: gettext_noop("Agent access"),
      order: 40,
      permissions: @manage,
      component: PersonAccess,
      handle: {Actions, :person_access}
    }

  @doc "The hub's part of one tool's page: its groups, its calls through the hub, Try it."
  @spec tool_part() :: map()
  def tool_part,
    do: %{
      key: "automation.tool.hub",
      label: gettext_noop("On the MCP hub"),
      order: 10,
      component: ToolHub
    }

  @doc "The hub page's own sections, in the shape `PageParts.Part` takes."
  @spec sections() :: [map()]
  def sections do
    [
      %{
        key: "automation.hub.address",
        label: gettext_noop("Your hub address"),
        order: 10,
        render: {Sections, :address}
      },
      %{
        key: "automation.hub.clients",
        label: gettext_noop("Clients"),
        order: 20,
        render: {Sections, :clients}
      },
      %{
        key: "automation.hub.mcps",
        label: gettext_noop("MCPs"),
        order: 30,
        area: "wide",
        render: {Sections, :mcps}
      },
      %{
        key: "automation.hub.down",
        label: gettext_noop("A server does not answer"),
        order: 35,
        area: "wide",
        render: {Sections, :down}
      },
      %{
        key: "automation.hub.servers",
        label: gettext_noop("Servers behind the hub"),
        order: 40,
        area: "wide",
        render: {Sections, :servers}
      },
      %{
        key: "automation.hub.workflows",
        label: gettext_noop("Automation's own tools in the hub"),
        order: 50,
        area: "wide",
        render: {Sections, :workflows}
      },
      %{
        key: "automation.hub.calls",
        label: gettext_noop("Every call, as it happens"),
        order: 60,
        render: {Sections, :calls}
      },
      %{
        key: "automation.hub.tryout",
        label: gettext_noop("Find, describe, call"),
        order: 70,
        component: Tryout
      }
    ]
  end

  @doc "The hub page's own buttons in its head."
  @spec hub_actions() :: [map()]
  def hub_actions do
    [
      %{
        key: "automation.hub.new_key",
        label: gettext_noop("New access key"),
        order: 10,
        icon: "key",
        permissions: @keys,
        handle: {Actions, :new_key}
      },
      %{
        key: "automation.hub.add_server",
        label: gettext_noop("Add a server"),
        order: 20,
        icon: "plus",
        permissions: @manage,
        handle: {Actions, :add_server}
      },
      %{
        key: "automation.hub.new_mcp",
        label: gettext_noop("New MCP"),
        order: 30,
        icon: "layers",
        permissions: @manage,
        handle: {Actions, :new_mcp}
      }
    ]
  end

  @doc "One client's own tabs."
  @spec client_tabs() :: [map()]
  def client_tabs do
    [
      %{
        key: "overview",
        label: gettext_noop("Overview"),
        order: 10,
        render: {ClientTabs, :overview}
      },
      %{
        key: "tools",
        label: gettext_noop("What it may call"),
        order: 15,
        component: ClientTools
      },
      %{
        key: "rules",
        label: gettext_noop("Rules"),
        order: 17,
        count: {__MODULE__, :rules_count},
        render: {MishkaAutomationWeb.Hub.RowRules, :key}
      },
      %{key: "calls", label: gettext_noop("Calls"), order: 20, render: {ClientTabs, :calls}},
      %{
        key: "key",
        label: gettext_noop("Key"),
        order: 30,
        shown?: {__MODULE__, :key?},
        render: {ClientTabs, :key}
      },
      %{
        key: "sign_in",
        label: gettext_noop("Sign-in"),
        order: 30,
        shown?: {__MODULE__, :signs_in?},
        render: {ClientTabs, :sign_in}
      }
    ]
  end

  @doc "The count on a client's Rules tab: its own rules, and Read only when it is on."
  @spec rules_count(map()) :: non_neg_integer()
  def rules_count(%{id: id, read_only: read_only}) when is_binary(id),
    do: length(Kept.of_row({:key, id})) + if(read_only, do: 1, else: 0)

  def rules_count(_client), do: 0

  @doc "One client's own buttons in its head."
  @spec client_actions() :: [map()]
  def client_actions do
    [
      %{
        key: "change_scope",
        label: gettext_noop("Change what it may call"),
        order: 10,
        icon: "sliders",
        permissions: @manage,
        shown?: {__MODULE__, :live?},
        handle: {Actions, :change_scope}
      },
      %{
        key: "rotate",
        label: gettext_noop("Rotate the key"),
        order: 20,
        icon: "refresh",
        shown?: {__MODULE__, :rotatable?},
        handle: {Actions, :ask_rotate}
      },
      %{
        key: "rotate_now",
        label: gettext_noop("Stop the old key now"),
        order: 21,
        icon: "refresh",
        shown?: {__MODULE__, :live_key_kept?},
        handle: {Actions, :ask_rotate_now}
      },
      %{
        key: "revoke",
        label: gettext_noop("Revoke"),
        order: 30,
        icon: "stop",
        tone: :danger,
        shown?: {__MODULE__, :live_key?},
        handle: {Actions, :ask_revoke}
      },
      %{
        key: "end_sign_in",
        label: gettext_noop("End the sign-in"),
        order: 30,
        icon: "stop",
        tone: :danger,
        shown?: {__MODULE__, :live_agent?},
        handle: {Actions, :ask_end_agent}
      },
      %{
        key: "connect_again",
        label: gettext_noop("Let it connect again"),
        order: 40,
        icon: "refresh",
        shown?: {__MODULE__, :revoked_key?},
        handle: {Actions, :connect_again}
      }
    ]
  end

  @doc "One outside server's own tabs."
  @spec server_tabs() :: [map()]
  def server_tabs do
    [
      %{
        key: "overview",
        label: gettext_noop("Overview"),
        order: 10,
        render: {ServerTabs, :overview}
      },
      %{
        key: "tools",
        label: gettext_noop("Tools"),
        order: 20,
        count: {__MODULE__, :tools_count},
        render: {ServerTabs, :tools}
      },
      %{
        key: "sign_ins",
        label: gettext_noop("Sign-ins"),
        order: 30,
        count: {__MODULE__, :sign_ins_count},
        shown?: {__MODULE__, :per_person?},
        render: {ServerTabs, :sign_ins}
      },
      %{
        key: "key",
        label: gettext_noop("Key"),
        order: 30,
        shown?: {__MODULE__, :shared_key?},
        render: {ServerTabs, :key}
      },
      %{key: "calls", label: gettext_noop("Calls"), order: 40, render: {ServerTabs, :calls}},
      %{
        key: "safety",
        label: gettext_noop("Safety"),
        order: 50,
        render: {ServerTabs, :safety}
      }
    ]
  end

  @doc "One inside server's own tabs."
  @spec site_server_tabs() :: [map()]
  def site_server_tabs do
    [
      %{
        key: "overview",
        label: gettext_noop("Overview"),
        order: 10,
        render: {SiteServerTabs, :overview}
      },
      %{
        key: "tools",
        label: gettext_noop("Tools"),
        order: 20,
        count: {__MODULE__, :listed_count},
        render: {SiteServerTabs, :tools}
      },
      %{
        key: "sign_ins",
        label: gettext_noop("Sign-ins"),
        order: 30,
        render: {SiteServerTabs, :sign_ins}
      },
      %{key: "calls", label: gettext_noop("Calls"), order: 40, render: {SiteServerTabs, :calls}},
      %{
        key: "safety",
        label: gettext_noop("Safety"),
        order: 50,
        render: {SiteServerTabs, :safety}
      }
    ]
  end

  @doc "The count on an inside server's Tools tab: the tools its reader may see."
  @spec listed_count(map()) :: non_neg_integer()
  def listed_count(%{listed: tools}) when is_list(tools), do: length(tools)
  def listed_count(_server), do: 0

  @doc "The count on a server's Tools tab: what it lists on the hub, none once it is removed."
  @spec tools_count(map()) :: non_neg_integer()
  def tools_count(%{removed_at: nil, tools: tools}) when is_list(tools), do: length(tools)
  def tools_count(_server), do: 0

  @doc "The count on a server's Sign-ins tab: how many people are signed in, as its page read them."
  @spec sign_ins_count(map()) :: non_neg_integer()
  def sign_ins_count(%{__metadata__: %{sign_ins: count}}) when is_integer(count), do: count
  def sign_ins_count(_server), do: 0

  @doc "One outside server's own buttons in its head."
  @spec server_actions() :: [map()]
  def server_actions do
    [
      %{
        key: "sign_in",
        label: gettext_noop("Sign in"),
        order: 5,
        icon: "lock",
        shown?: {__MODULE__, :sign_in?},
        handle: {Actions, :sign_in}
      },
      %{
        key: "check",
        label: gettext_noop("Check now"),
        order: 10,
        icon: "pulse",
        permissions: @manage,
        shown?: {__MODULE__, :running?},
        handle: {Actions, :check_server}
      },
      %{
        key: "refresh",
        label: gettext_noop("Refresh its tools"),
        order: 20,
        icon: "refresh",
        permissions: @manage,
        shown?: {__MODULE__, :running?},
        handle: {Actions, :refresh_server}
      },
      %{
        key: "pick",
        label: gettext_noop("Pick its tools"),
        order: 25,
        icon: "sliders",
        permissions: @manage,
        shown?: {__MODULE__, :picks?},
        handle: {Actions, :pick_tools}
      },
      %{
        key: "edit",
        label: gettext_noop("Edit"),
        order: 30,
        icon: "sliders",
        permissions: @manage,
        shown?: {__MODULE__, :not_removed?},
        handle: {Actions, :edit_server}
      },
      %{
        key: "rotate_key",
        label: gettext_noop("Rotate the key"),
        order: 35,
        icon: "refresh",
        permissions: @manage,
        shown?: {__MODULE__, :key_server?},
        handle: {Actions, :rotate_server_key}
      },
      %{
        key: "pause",
        label: gettext_noop("Pause"),
        order: 40,
        icon: "pause",
        permissions: @manage,
        shown?: {__MODULE__, :running?},
        handle: {Actions, :ask_pause}
      },
      %{
        key: "resume",
        label: gettext_noop("Turn it on"),
        order: 40,
        icon: "play",
        permissions: @manage,
        shown?: {__MODULE__, :paused?},
        handle: {Actions, :resume_server}
      },
      %{
        key: "remove",
        label: gettext_noop("Remove"),
        order: 50,
        icon: "stop",
        tone: :danger,
        permissions: @manage,
        shown?: {__MODULE__, :not_removed?},
        handle: {Actions, :ask_remove}
      }
    ]
  end

  @doc "Whether the page's server is not removed."
  @spec not_removed?(map()) :: boolean()
  def not_removed?(%{record: %{removed_at: nil}}), do: true
  def not_removed?(_context), do: false

  @doc "Whether the page's server signs every call in with one shared key: its tab is Key."
  @spec shared_key?(map()) :: boolean()
  def shared_key?(%{record: %{auth: "key"}}), do: true
  def shared_key?(_context), do: false

  @doc "Whether the page's server has a shared key that can be rotated: it is not removed."
  @spec key_server?(map()) :: boolean()
  def key_server?(context), do: shared_key?(context) and not_removed?(context)

  @doc "Whether the page's server is neither removed nor paused: it can be called and checked."
  @spec running?(map()) :: boolean()
  def running?(%{record: %{removed_at: nil, health: health}}), do: health != :paused
  def running?(_context), do: false

  @doc "Whether a person can pick the page's server's tools: a running API whose description was read."
  @spec picks?(map()) :: boolean()
  def picks?(%{record: %{kind: "openapi", spec_facts: %{}}} = context), do: running?(context)
  def picks?(_context), do: false

  @doc "Whether the page's server is paused and not removed: it can be resumed."
  @spec paused?(map()) :: boolean()
  def paused?(%{record: %{removed_at: nil, health: :paused}}), do: true
  def paused?(_context), do: false

  @doc "Whether each person signs in at the page's server."
  @spec per_person?(map()) :: boolean()
  def per_person?(%{record: %{auth: auth}}), do: MishkaAutomation.Hub.Servers.per_person?(auth)
  def per_person?(_context), do: false

  @doc "Whether the reader can sign in at the page's server: it is running and wants each person."
  @spec sign_in?(map()) :: boolean()
  def sign_in?(context), do: running?(context) and per_person?(context)

  @doc "Whether the page's client is not revoked: it can be changed or revoked."
  @spec live?(map()) :: boolean()
  def live?(%{record: %{revoked_at: nil}}), do: true
  def live?(_context), do: false

  @doc "Whether the page's client is an access key, revoked or not."
  @spec key?(map()) :: boolean()
  def key?(%{record: %{kind: :key}}), do: true
  def key?(_context), do: false

  @doc "Whether the page's client has no key: an agent that signed in, or the agents of a machine."
  @spec signs_in?(map()) :: boolean()
  def signs_in?(%{record: %{kind: kind}}), do: kind != :key
  def signs_in?(_context), do: false

  @doc """
  Whether the reader can rotate the page's client: a live key that is theirs to give out (`gives?`,
  `MishkaAutomation.Resources.Validations.HubActsAs.may_give?/2`).
  """
  @spec rotatable?(map()) :: boolean()
  def rotatable?(context), do: live_key?(context) and Map.get(context, :gives?, true)

  @doc "Whether the page's client is a key that is not revoked: it can be revoked."
  @spec live_key?(map()) :: boolean()
  def live_key?(%{record: %{kind: :key, revoked_at: nil}}), do: true
  def live_key?(_context), do: false

  @doc """
  Whether the page's client is a key the reader can rotate on a site whose rotate keeps the old key working for a
  while (`MishkaAutomation.Hub.Settings.rotate_overlap_minutes/1` above 0): it can also be rotated
  with the old key stopped at once. No query.
  """
  @spec live_key_kept?(map()) :: boolean()
  def live_key_kept?(%{record: %{site_id: site_id}} = context),
    do: rotatable?(context) and MishkaAutomation.Hub.Settings.rotate_overlap_minutes(site_id) > 0

  def live_key_kept?(_context), do: false

  @doc "Whether the page's client is an agent's sign-in that is not ended: it can be ended."
  @spec live_agent?(map()) :: boolean()
  def live_agent?(%{record: %{kind: :agent, revoked_at: nil}}), do: true
  def live_agent?(_context), do: false

  @doc """
  Whether the page's client is a revoked key: a new key may be made from it. An agent's ended
  sign-in connects again only when its person signs in again from the agent, as its page says.
  """
  @spec revoked_key?(map()) :: boolean()
  def revoked_key?(%{record: %{kind: :key, revoked_at: %DateTime{}}}), do: true
  def revoked_key?(_context), do: false
end
