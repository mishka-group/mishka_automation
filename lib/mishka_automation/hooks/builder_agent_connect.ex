# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentConnect do
  @moduledoc """
  Tells an editor's Assistant tab where an agent connects (#200, #204): on the builder's
  `"builder:agent:connect"` event (`MishkaCmsBuilderWeb.Live.PageAgents`), a picker of the agents
  the hub writes Connect lines for (`MishkaAutomation.Hub.Connect.agents/0`), each with its whole
  setup for the site's MCP whose tools edit that editor's document, signing in through the browser
  (the same blocks the hub's Connect shows, `MishkaAutomation.Hub.Connect.lines/2`), then that
  MCP's address. The builder draws them under one "Connect an agent" row.

  | Editor | MCP | Its tools |
  |---|---|---|
  | the workflow builder (`{:kind, "automation.workflow"}`) | `dev` (`/mcp/dev`) | `workflows.read_graph`, `.apply`, `.undo`, `.check` |
  | a page, a layout, an error page, a component, any other kind | `content` (`/mcp/content`) | `builder:document:read`, `:apply`, `:undo` |

  The address is the site's own (`MishkaAutomation.Hub.Page.Facts.origin/1`); a site whose address
  is not known, or that turned that MCP off (ADR 0028), gets no entry. Cursor's browser sign-in
  follows the site's "Agents may register themselves". No query: the sites, the settings, the
  groups and the agents in memory.

  ## The connect dialog's guide

  The same answer fills the payload's `guide` (`guide/3`), which the builder's "Connect an agent"
  dialog draws step by step (ADR 0031, amendment "The builder connects an agent in a dialog"):

    * `mcp`: the MCP's key, its name, its full address and one line on what its tools reach;
    * `agents`: each agent of `"hub:connect"` with its browser sign-in blocks (`browser`);
    * `key`: `:ok` when the person may make a key here (the `HubClient` key policy,
      `MishkaAutomation.HubClient.keys/0`), else `{:refused, sentence}`;
    * `tips`: the warnings that hold here, each `%{key, tone, text}`: `asks_first` (the site's
      rules ask a person before the MCP's change tool runs), `person_only` (they keep it for a
      person), `acts_as_you`, and `read_only` for a site user, whose keys never change things
      (`MishkaAutomation.Resources.Validations.HubWrites`);
    * `watch`: the topics the dialog follows: `connect`, the site's new sign-ins and calls, while
      it waits for the agent's first call (`MishkaAutomation.Hooks.BuilderAgentStatus`), and
      `cards`, the site's cards, for the Assistant tab's decisions
      (`MishkaAutomation.Hooks.BuilderAgentCards`).

  No query here either: the rules, the catalogue and the person's permissions are in memory.
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:connect", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Caller, Catalog, Connect, Group, Rules, Settings}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubClient, Topics}
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @documents [
    "page",
    "layout",
    "error_page",
    "component",
    :page,
    :layout,
    :error_page,
    :component
  ]

  @impl true
  def call(%{entries: entries, site_id: site_id} = payload) when is_list(entries) do
    section = Map.get(payload, :section)

    new_payload =
      payload
      |> Map.put(:entries, entries ++ entries(site_id, section))
      |> Map.put(:guide, Map.get(payload, :guide) || guide(site_id, section, payload[:actor]))

    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  @doc """
  The entries for a document of `section` on `site_id`: the agents' picker, each agent's setup
  for its MCP, then the address, or none.
  """
  @spec entries(String.t() | nil, term()) :: [map()]
  def entries(site_id, section \\ :page)

  def entries(site_id, section) when is_binary(site_id) do
    with %Group{} = group <- Catalog.group(site_id, group_of(section)),
         origin when origin != "" <- Facts.origin(site_id) do
      path = Group.address(group)
      address = Facts.address(origin, path)

      setup = %{
        address: address,
        name: Connect.client_name(site_id, path),
        way: :browser,
        registration?: Settings.registration?(site_id)
      }

      [
        %{label: gettext("Your agent"), choices: choices(setup)},
        %{label: gettext("MCP address"), value: address}
      ]
    else
      _unknown -> []
    end
  end

  def entries(_site_id, _section), do: []

  @doc "The key of the MCP whose tools edit a document of `section`."
  @spec group_of(term()) :: String.t()
  def group_of({:kind, key}) when is_binary(key), do: kind_group(key)
  def group_of(key) when is_binary(key), do: kind_group(key)
  def group_of(_section), do: "content"

  defp kind_group(key) do
    case key == WorkflowKind.key() do
      true -> "dev"
      false -> "content"
    end
  end

  @doc """
  The dialog's guide for a document of `section` on `site_id`, for `actor` (see the moduledoc), or
  nil where `entries/2` gives none.
  """
  @spec guide(String.t() | nil, term(), map() | nil) :: map() | nil
  def guide(site_id, section, actor) when is_binary(site_id) do
    with %Group{} = group <- Catalog.group(site_id, group_of(section)),
         origin when origin != "" <- Facts.origin(site_id) do
      setup = setup(site_id, group, origin)

      %{
        mcp: %{
          key: group.key,
          label: Facts.group_label(group.key),
          address: setup.address,
          about: about(group.key)
        },
        agents: Enum.map(Connect.agents(), &agent(&1, setup)),
        key: key(actor),
        tips: tips(site_id, group, section, actor),
        watch: %{connect: connect_topics(site_id), cards: Topics.cards(site_id)}
      }
    else
      _unknown -> nil
    end
  end

  def guide(_site_id, _section, _actor), do: nil

  @doc """
  The name of the tool of the MCP `key` that changes a document of `section`: the one whose rule
  the dialog's `asks_first` tip reads.
  """
  @spec change_tool(term()) :: String.t()
  def change_tool(section) do
    case {group_of(section), section} do
      {"dev", _workflow} -> "workflows.apply"
      {_content, document} when document in @documents -> "builder:document:apply"
      {_content, _kind} -> "builder:kind:apply"
    end
  end

  @doc "The site's topics a connect test follows: its new sign-ins and its new calls."
  @spec connect_topics(String.t()) :: [String.t()]
  def connect_topics(site_id),
    do: Enum.filter(Topics.hub(site_id), &(&1 =~ ~r/:hub_(clients|call):.*:created\z/))

  defp setup(site_id, group, origin) do
    path = Group.address(group)

    %{
      address: Facts.address(origin, path),
      name: Connect.client_name(site_id, path),
      way: :browser,
      registration?: Settings.registration?(site_id)
    }
  end

  defp agent(agent, setup),
    do: %{
      key: agent.key,
      label: Gettext.dgettext(MishkaCmsCore.Gettext, "default", agent.label),
      browser: Connect.lines(agent, setup)
    }

  defp about("dev"),
    do: gettext("The workflow's steps, pipes and trigger, as you. Publishing stays yours.")

  defp about(_content),
    do: gettext("Pages, layouts, error pages and components, as you. Publishing stays yours.")

  defp key(actor) when is_map(actor) do
    case AccessPermissions.match?(actor, %{}, permissions: HubClient.keys()) do
      true ->
        :ok

      false ->
        {:refused,
         gettext("You may not make keys on this site. Sign in through the browser instead.")}
    end
  end

  defp key(_nobody), do: {:refused, gettext("Sign in to make a key.")}

  defp tips(site_id, group, section, actor) do
    [rule_tip(site_id, group, change_tool(section)), acts_as_you(), read_only(actor, site_id)]
    |> Enum.reject(&is_nil/1)
  end

  defp rule_tip(site_id, group, name) do
    with %{} = tool <- Enum.find(Catalog.site_tools(site_id), &(&1.name == name)) do
      set = Rules.of(site_id)

      case {Catalog.person?(set, tool, group), Rules.verdict(set, tool, nil, group).cap} do
        {true, _cap} ->
          tip("person_only", :bad, person_only())

        {false, :never} ->
          tip("person_only", :bad, person_only())

        {false, :ask} ->
          tip("asks_first", :warn, asks_first(Catalog.site_rules(site_id, group.key)))

        {false, _alone} ->
          nil
      end
    end
  end

  defp asks_first(%{ask: ask, tools: tools}) when ask == tools and tools > 0,
    do: gettext("This site asks first for every tool: approve each change here or on Decisions.")

  defp asks_first(_some),
    do:
      gettext(
        "This site asks first before an agent changes this: approve each change here or on Decisions."
      )

  defp person_only,
    do:
      gettext(
        "This site keeps changes here for a person: an agent may read this, never change it."
      )

  defp acts_as_you,
    do:
      tip(
        "acts_as_you",
        :info,
        gettext("Your agent acts as you: it may change only what you may change here.")
      )

  defp read_only(actor, site_id) when is_map(actor) do
    case Caller.staff_of?(actor, site_id) do
      true ->
        nil

      false ->
        tip(
          "read_only",
          :bad,
          gettext(
            "Read only keys cannot change this. Your keys and sign-ins stay read only on this site."
          )
        )
    end
  end

  defp read_only(_nobody, _site_id), do: nil

  defp tip(key, tone, text), do: %{key: key, tone: tone, text: text}

  defp choices(setup) do
    for agent <- Connect.agents(),
        blocks = Connect.lines(agent, setup),
        blocks != [],
        do: %{
          key: agent.key,
          label: Gettext.dgettext(MishkaCmsCore.Gettext, "default", agent.label),
          blocks: blocks
        }
  end
end
