# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Tool do
  @moduledoc """
  One tool of the MCP hub (#171): an Ash action a caller may find and call through the hub. Every
  tool of the Library is one (`MishkaAutomation.Tools`, the core's `"agent:operations"`), and a
  plugin of `"hub:tools"` adds tools that are not an operation, or more facts about one that is,
  as plain maps, so a package that must not depend on Automation still declares its tools:

      defmodule MyShop.Hub.Tools do
        use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

        @impl true
        def call(%{tools: tools} = data) do
          mine = [
            %{name: "shop.my_orders", resource: MyShop.Order, action: :mine,
              group: "account", open_to: :site_user, summary: "The orders you bought"}
          ]

          {:reply, %{data | tools: tools ++ mine}}
        end
      end

  A map that names an operation's tool (`%{name: "blog:blog_post:read", group: "content"}`) adds
  its facts to that tool; any other map is a new tool and needs its `resource` and `action`. Both
  come out in this one shape (`MishkaAutomation.Hub.Catalog`); a map that does not build is
  dropped with one warning.

    * `name`: lower-case words joined by `:` or `.`, as a caller names it in `call_tool`;
    * `resource` and `action`: the Ash action it runs, always with the caller as the actor and
      the caller's site as the tenant;
    * `group`: the key of the `MishkaAutomation.Hub.Group` it belongs to, besides the groups
      that hold every tool or every read;
    * `risk`: `:read`, `:change`, `:outside`, `:permanent` or `:person`, as the Library says
      (`MishkaAutomation.Tools`); a read-only caller gets only `:read` tools;
    * `default`: what it may do alone when the site has not chosen (`:alone`, `:ask`, `:never`);
    * `open_to`: `:staff` (people who hold anything under `admin:dashboard`, and masters) or
      `:site_user` (every signed-in user of the site, such as "my own orders");
    * `needs`: the permission names of which the caller must hold one; empty, a `:staff` tool
      needs the whole dashboard (`admin:dashboard:*`) and a `:site_user` tool nothing more than a
      signed-in user of the site;
    * `source` and `app`: the title and the OTP application of its resource; a tool of an
      application that is off on the site is not offered there.
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :name, String.t(),
      enforce: true,
      derives:
        "sanitize(trim, downcase) validate(string, max_len=160, regex=^[a-z0-9_]+([:.][a-z0-9_]+)+$)"

    field :resource, atom(), enforce: true, derives: "validate(atom)"
    field :action, atom(), enforce: true, derives: "validate(atom)"
    field :summary, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=500])"

    field :group, String.t(),
      derives: "sanitize(trim, downcase) validate(optional=[string, max_len=60])"

    field :risk, atom(),
      default: :change,
      derives: "validate(enum=Atom[read::change::outside::permanent::person])"

    field :default, atom(), default: :ask, derives: "validate(enum=Atom[alone::ask::never])"
    field :open_to, atom(), default: :staff, derives: "validate(enum=Atom[staff::site_user])"
    field :needs, list(String.t()), default: [], derives: "validate(list)"
    field :source, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :app, atom(), derives: "validate(optional=[atom])"
  end

  @doc """
  `tool` as an Ash AI tool (`AshAi.Tool`): `describe_tool` answers its input schema
  (`AshAi.Tools.parameter_schema/2`) and the door runs it (`AshAi.Tools.execute/4`), so what a
  client is told to send is exactly what a call takes: an action's inputs under `"input"`, a
  record to change by its `"id"`, and a read's `"filter"`, `"sort"`, `"limit"`, `"offset"` and
  `"result_type"`.
  """
  @spec ash_tool(t()) :: struct()
  def ash_tool(%__MODULE__{} = tool),
    do: %AshAi.Tool{
      name: :hub_tool,
      resource: tool.resource,
      action: Ash.Resource.Info.action(tool.resource, tool.action),
      domain: Ash.Resource.Info.domain(tool.resource),
      description: tool.summary || tool.name,
      load: [],
      arguments: [],
      identity: nil,
      get_by: nil,
      read_action: nil
    }

  @doc "The fields of a tool of the Library (`MishkaAutomation.Tools`), to build a hub tool from."
  @spec fields(MishkaAutomation.Tools.t()) :: map()
  def fields(%MishkaAutomation.Tools{} = tool),
    do: %{
      name: tool.name,
      resource: tool.resource,
      action: tool.action,
      summary: tool.summary,
      risk: tool.risk,
      default: tool.default,
      needs: tool.needs,
      source: tool.source,
      app: tool.app
    }
end
