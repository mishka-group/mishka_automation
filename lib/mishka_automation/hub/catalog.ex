# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Catalog do
  @moduledoc """
  What a caller of the MCP hub may find in one group (#171): the one read of the hub SDK. The
  site's tool choices come from the settings cache (`MishkaAutomation.Settings.StandIns`), and
  only the outside servers are read (below).

  The tools are those of the Library (`MishkaAutomation.Tools`, the core's `"agent:operations"`),
  the actions the core derives from each extension's Ash resources (`"agent:actions"`,
  `MishkaCmsCore.Agent.Actions.all/0`, ADR 0026), those the plugins of `"hub:tools"` declare
  (`MishkaAutomation.Hub.Tool`) and those of the
  caller's site's outside servers (`MishkaAutomation.Hub.Servers.tools/1`, one query, two when a
  server needs each person's sign-in: the only reads of the catalogue); the groups are
  what the plugins of `"hub:groups"` declare for the caller's site (`MishkaAutomation.Hub.Group`):
  those in code, read from nothing, and the MCPs an admin made there
  (`MishkaAutomation.Hooks.HubMadeGroups`), one read of the MCP's row unless the caller already
  carries the group the door read (`MishkaAutomation.Hub.Caller`'s `tool_group`). A caller
  (`MishkaAutomation.Hub.Caller`) gets a tool of a group only when:

    * the caller's user belongs to the caller's site, or is a master (`Caller.on_own_site?/1`);
    * the group holds it (`MishkaAutomation.Hub.Group.holds?/2`), and a site user is only ever
      given a group open to site users;
    * it is open to site users, when the caller is not staff (`Caller.staff?/1`);
    * its application is installed and switched on for the caller's site, when it is an
      extension a site installs (`MishkaCmsCore.Install.Extensions.installable/0`); the core's
      and the platform's own, such as the page builder, are always on;
    * the site has not turned it off;
    * the user holds one of its `needs` (see `MishkaAutomation.Hub.Tool`); a derived tool names
      none, and is left out when its action's policies certainly refuse the user
      (`MishkaAutomation.Hub.Reach`, ADR 0030, no query);
    * the hub's rules leave it open (`MishkaAutomation.Hub.Rules.verdict/4`, #193): the site's
      Runs alone / Asks first / Never, the rules of the plugins, of All sites and of the site, of
      the caller's MCP (`reads_only` among them) and key (`read_only` among them), the Ash rule of
      its action, and that a caller who is not staff only reads. A tool they keep for a person is
      not offered either, but `verdict_of/3` tells it apart, so the door answers its line.

  The list is a convenience: the wall is the action's own policy, run with the user and the site
  on every call (`MishkaAutomation.Hub.Call`).

  ## Derived tools

  Each map of `"agent:actions"` is one tool, named as the core names it, unless an operation or a
  `"hub:tools"` plugin wrote a tool of that name by hand: the hand-written one wins, with its own
  summary, permissions and facts, but keeps the map's `rule` and `rule_when`, so a rule an
  extension declared for the action holds whoever wrote the tool. It is one more rule of the
  verdict, so the strictest of it, the tool's class and every other rule wins (ADR 0023, ADR 0026
  point 2). A derived tool carries the map's `master_action` (the twin a master runs, ADR 0027), `open_to`
  (`:staff` or `:master`: a master's tool is never offered to a site user), its `rule` (a
  default the site may make stricter, `MishkaAutomation.Hub.Rules`) and `rule_when` (the input
  the rule is about: the door applies it to the call's input, `Rules.with_input/6`). A generic
  action the map serves as a read (`type: :read`, the core's `reads`) is a read tool, risk `:read`
  run alone, whatever its name says. It needs no
  An action only a master runs that names no site, a change of the sites themselves for example, is no
  tool: a key, a run and a call each work for one site (`above_site?/1`, #352).
  A derived tool needs no
  permission of its own (`derived`): staff find it, and its action's policies decide each call;
  what those policies certainly refuse the caller is left out (`MishkaAutomation.Hub.Reach`,
  kept on the tool as `reach` when it is built, so a read adds no query). `for/2` hands each tool as the caller
  runs it (`MishkaAutomation.Hub.Tool.for_caller/2`), and a tool with no action for the caller,
  a master's twin alone for a site user, is left out.

  ## Built once, kept until a plugin changes

  The tools are built once and kept in `:persistent_term` with a stamp of what built them: the
  module each event the tools come from (`"agent:operations"`, `"agent:actions"`, `"hub:tools"`,
  `"automation:tool_risks"`, `"automation:risk_classes"`) runs now and its plugins, as the
  installer compiled them. Every read compares the stamp (no query, no process): a plugin started, stopped
  or recompiled changes it, so the next read builds the tools again and the hub changes at once.
  `forget/0` drops them by hand. Each build sends `built_event/0` with its time.

  The Ash AI part of each tool's input schema is built with it, once for the action anyone runs
  and once for a master's twin, in parallel and each within a bound
  (`MishkaAutomation.Hub.Tool.ash_schemas/1`), and kept beside the tools (`ash_schema/1`): the
  hub page's cost of a group, `tools/list`, `describe_tool` and every call read it, building
  nothing. A tool one of whose schemas does not build in time, or crashes, is dropped with one
  warning and `dropped_event/0` (`:schema`): no agent could be told how to call it, and one such
  tool never holds up the page or a list. Each tool left out is kept with why (`dropped/0`), so
  the hub page's server rows and the Library say how many are missing.

      Catalog.for(%Caller{user: buyer, site_id: site.id, group: "account", read_only: true}, "account")
      #=> [%Hub.Tool{name: "shop.my_orders", open_to: :site_user, risk: :read}, ...]

  ## Nobody

  For nobody, a stranger on an open MCP (`MishkaAutomation.Hub.Caller`'s `open`, #188 stage 7,
  ADR 0024), only the tools of the group that are open to anyone (`MishkaAutomation.Hub.Tool`),
  whose application is on for the site, that the site did not turn off and whose verdict is
  `:alone`, and only through a group whose access is open: a signed-in caller never reaches an
  open MCP's tools, and nobody never reaches any other group. The outside servers are never read
  for nobody, so the catalogue costs no query there.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :tool, :dropped]` (`dropped_event/0`) for each declared tool
      that did not build, with the metadata `:tool` and `:reason` (`:invalid`, `:schema` for one
      whose input schema did not build, or why it may not be open to anyone:
      `MishkaAutomation.Hub.Tool.open_problem/1`).
    * `[:mishka_cms, :automation_hub, :catalog]` after each `for/2` (each group of `for_each/2`),
      `find/3` and `describe/3`,
      with the measurement `:count` (the tools it answered) and the metadata `:op` (`:for`,
      `:find`, `:describe`), `:group`, `:site_id`, `:client_id` and `:user_id`.
    * `[:mishka_cms, :automation_hub, :catalog, :built]` (`built_event/0`) after each build of
      the tools, with the measurements `:count` (the tools built) and `:duration` (native time
      units). A thousand tools build in about a fifth of a second, and their input schemas in
      about seven tenths more on ten schedulers; the hub page's definitions of them all are then
      read in about 25 ms.
  """

  require Logger

  alias Ash.Resource.Info, as: ResourceInfo
  alias MishkaAutomation.Builder.Pictures
  alias MishkaAutomation.{Events, HubMcp, Tools}
  alias MishkaAutomation.Hooks.HubMadeGroups
  alias MishkaAutomation.Hub.{Caller, Group, Reach, Rule, Rules, Servers, Tool, ToolVectors}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.Settings.StandIns
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Agent.{Actions, Operation}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaInstaller.Event.{Hook, ModuleStateCompiler}

  @event [:mishka_cms, :automation_hub, :catalog]
  @dropped [:mishka_cms, :automation_hub, :tool, :dropped]
  @built [:mishka_cms, :automation_hub, :catalog, :built]
  @facts [:group, :open_to, :summary, :needs, :open_fields, :open_args, :example]
  @own [:get_by, :fixed, :loads, :default, :master_action, :alone_when, :only_in]
  @kept {__MODULE__, :offered}
  @stamped [
    "agent:operations",
    "agent:actions",
    "hub:tools",
    "automation:tool_risks",
    "automation:risk_classes"
  ]
  @found 20

  @doc "The telemetry event of the catalogue, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "The telemetry event of a declared tool that did not build, see the moduledoc."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped

  @doc "The telemetry event of the tools built again after a plugin changed, see the moduledoc."
  @spec built_event() :: [atom()]
  def built_event, do: @built

  @doc """
  Drops the tools kept since the last build, so the next read builds them again: for a node whose
  resources were recompiled while it ran, or a test that watches a build. A plugin started or
  stopped needs none of it.
  """
  @spec forget() :: :ok
  def forget do
    :persistent_term.erase(@kept)
    :ok
  end

  @doc """
  The Ash AI part of the input schema the catalogue built for `key`
  (`MishkaAutomation.Hub.Tool.schema_key/1`), as `MishkaAutomation.Hub.Tool.schema/1` reads it:
  `:error` for a key no tool of the catalogue has. No query, no build.
  """
  @spec ash_schema(Tool.schema_key()) :: {:ok, map()} | :error
  def ash_schema(key), do: kept() |> elem(1) |> Map.fetch(key)

  @doc """
  The declared tools the last build left out, each with its `source` (as the Library names it)
  and why (`:invalid`, `:schema` for one whose input schema did not build, or why it may not be
  open to anyone), by name: the hub page's server rows and the Library say how many are missing
  and why, beside the one warning each logged. No query: kept with the tools.
  """
  @spec dropped() :: [%{name: String.t(), source: String.t() | nil, reason: atom()}]
  def dropped, do: kept() |> elem(2)

  @doc "Every tool of the hub, built, before any caller is asked about: by name."
  @spec tools() :: [Tool.t()]
  def tools, do: Enum.map(offered(), &elem(&1, 1))

  @doc """
  The tools the Library lists for `site_id` (`MishkaAutomation.Tools`): the same ones as
  `tools/0`, by name, and those of the site's outside servers
  (`MishkaAutomation.Hub.Servers.library/1`, one query; none for All sites, nil), by source then
  name. An operation that names no resource or action nobody can call, so it is not one of them:
  `uncallable/0` counts those.
  """
  @spec library(String.t() | nil) :: [Tools.t()]
  def library(site_id) do
    inside = Enum.map(offered(), &elem(&1, 0))
    Enum.sort_by(inside ++ Servers.library(site_id), &{&1.source, &1.name})
  end

  @doc "The entry of `library/1` named `name`, or nil. None of an outside server; no query."
  @spec listed(String.t()) :: Tools.t() | nil
  def listed(name) do
    Enum.find_value(offered(), fn {listed, _tool} -> if listed.name == name, do: listed end)
  end

  @doc """
  The tools `site_id` offers, whoever asks: the CMS's own (`tools/0`) and those of its outside
  servers (`MishkaAutomation.Hub.Servers.site_tools/1`, one query; none on All sites), less those
  `offered_on/2` leaves out. On All sites (nil) the tools some active site offers, so a count never
  holds a tool no site has. Every count of a site's tools a person reads is of these: the hub
  page's total and its MCP cards (`held/2`), a built-in MCP's page, its server rows and the key
  form's choices.
  """
  @spec site_tools(String.t() | nil) :: [Tool.t()]
  def site_tools(site_id), do: offered_on(tools() ++ Servers.site_tools(site_id), site_id)

  @doc """
  The tools of `site_tools/1` that `viewer` may read of (`seen_by/2`): the ones a page counts and
  lists for its person, so a site user never reads of a master's.
  """
  @spec site_tools(String.t() | nil, map() | nil) :: [Tool.t()]
  def site_tools(site_id, viewer), do: site_id |> site_tools() |> seen_by(viewer)

  @doc """
  The tools `site_id` has, whatever the site and the rules say of them: the hub's own of the
  applications on there and the site's outside servers'. A rule must cover one of them
  (`MishkaAutomation.Resources.Changes.HubRuleChanged`). One query for the servers; on All
  sites (nil) every hub tool.
  """
  @spec site_known(String.t() | nil) :: [Tool.t()]
  def site_known(nil), do: tools()

  def site_known(site_id),
    do: Enum.filter(tools() ++ Servers.site_tools(site_id), &app_on?(&1.app, site_id))

  @doc """
  The tools `site_id` offers as the Library lists them (`library/1` less what `on_site/2` leaves
  out): the New MCP picker's list, the same names as `site_tools/1`. One query; none on All sites.
  """
  @spec site_library(String.t() | nil) :: [Tools.t()]
  def site_library(site_id), do: site_id |> library() |> on_site(site_id)

  @doc """
  The tools of `site_library/1` that `viewer` may read of (`seen_by/2`): the New MCP picker's list
  for its person, the same names as `site_tools/2`.
  """
  @spec site_library(String.t() | nil, map() | nil) :: [Tools.t()]
  def site_library(site_id, viewer), do: site_id |> site_library() |> seen_by(viewer)

  @doc """
  The tools of `tools` (hub tools or the Library's) that `viewer` may read of: every one for a
  master (`MishkaCmsCore.Accounts.AdminSite.master?/1`), and for anyone else all but a master's
  (`MishkaAutomation.Hub.Tool`'s `open_to: :master`, a resource with no tenant), which no key of
  theirs could ever reach. The hub page, its counts, a built-in MCP's page, the key form's
  choices, the New MCP picker and the Library list these, so a site admin is never offered what
  the door refuses. No query: the catalogue in memory.
  """
  @spec seen_by([Tool.t() | Tools.t()], map() | nil) :: [Tool.t() | Tools.t()]
  def seen_by(tools, viewer) do
    case AdminSite.master?(viewer) do
      true ->
        tools

      false ->
        master = master_only()
        Enum.reject(tools, &MapSet.member?(master, &1.name))
    end
  end

  @doc """
  The names of the tools only a master may be handed (`open_to: :master`): those `seen_by/2`
  leaves out for anyone else, and that `MishkaAutomation.Resources.Validations.HubMcpTools`
  refuses in a site user's MCP. No query.
  """
  @spec master_only() :: MapSet.t(String.t())
  def master_only,
    do: for(%Tool{open_to: :master, name: name} <- tools(), into: MapSet.new(), do: name)

  @doc "The tools of `tools` that `group` holds (`MishkaAutomation.Hub.Group.holds?/2`). No query."
  @spec held([Tool.t()], Group.t()) :: [Tool.t()]
  def held(tools, %Group{} = group), do: Enum.filter(tools, &Group.holds?(group, &1))

  @doc """
  The names an MCP an admin made (`group`, `MishkaAutomation.Hub.Group.made?/1`) holds among
  `tools`: its hand-picked names that no exclude names, a name no extension offers now kept
  (its page says it is gone), and for one of sections every tool of `tools` it holds by them
  (`held/2`), in that order. A `reads_only` MCP holds only the tools of `tools` that read, as a
  key on it is offered them. The count its row, its page and the key form show. No query.
  """
  @spec made_names(Group.t(), [Tool.t()]) :: [String.t()]
  def made_names(%Group{} = group, tools) do
    changes = for tool <- tools, change?(group, tool), into: MapSet.new(), do: tool.name

    group.tools
    |> Enum.reject(&(Group.excluded?(group, &1) or MapSet.member?(changes, &1)))
    |> Enum.concat(
      for tool <- held(tools, group), not MapSet.member?(changes, tool.name), do: tool.name
    )
    |> Enum.uniq()
  end

  defp change?(%Group{reads_only: true}, %{risk: risk}), do: risk != :read
  defp change?(_group, _tool), do: false

  @doc """
  How many tools `tools` holds and how many sources they come from (their `source`, one per
  installed application and one per outside server): the numbers the hub page and the Library
  both show, so the two always agree. No query.
  """
  @spec count([Tool.t() | Tools.t()]) :: %{tools: non_neg_integer(), sources: non_neg_integer()}
  def count(tools) do
    %{
      tools: tools |> Enum.uniq_by(& &1.name) |> length(),
      sources: tools |> Enum.uniq_by(& &1.source) |> length()
    }
  end

  @doc """
  The tools of `tools` (hub tools or the Library's) that `site_id` offers, whoever asks: their
  application is installed and switched on there (or always on, as the core's), and the site has
  neither turned them off nor capped them (Never, a rule, a person's; `MishkaAutomation.Hub.Rules`);
  a locked tool keeps its own default. The tools a caller finds are these, fewer by the caller's
  group, permissions and keys (`for/2`). On All sites (nil) there is no site to ask, so every tool
  counts. No query: the settings cache.
  """
  @spec on_site([Tool.t() | Tools.t()], String.t() | nil) :: [Tool.t() | Tools.t()]
  def on_site(tools, nil), do: tools

  def on_site(tools, site_id), do: open(tools, conditions(site_id, apps(tools), installable()))

  # Everything that decides which of the tools a site offers when nobody asks: the applications on
  # there, the tools turned off there, and its rules with its tool choices.
  defp conditions(site_id, apps, installable) do
    %{
      apps: Enum.filter(apps, &on_site?(&1, site_id, installable)),
      off: StandIns.tools_off(site_id),
      rules: Rules.of(site_id)
    }
  end

  defp apps(tools), do: tools |> Enum.map(& &1.app) |> Enum.uniq()

  defp open(tools, %{apps: apps, off: off, rules: rules}) do
    Enum.filter(tools, fn tool ->
      tool.app in apps and not MapSet.member?(off, tool.name) and
        rules |> Rules.verdict(tool, nil) |> Rules.open?()
    end)
  end

  @doc """
  The tools of `tools` a count shows for `site_id`: those `on_site/2` keeps there, and on All sites
  (nil) those some active site offers (`MishkaCmsCore.Runtime.States.SiteState`), in `tools`'
  order. The hub page's card, a built-in MCP's page and the server rows count these, so the three
  agree on All sites too. The sites alike in what they have on, off and as rules are asked once.
  No query: the sites and the settings in memory.
  """
  @spec offered_on([Tool.t() | Tools.t()], String.t() | nil) :: [Tool.t() | Tools.t()]
  def offered_on(tools, site_id) when is_binary(site_id), do: on_site(tools, site_id)

  def offered_on(tools, nil) do
    apps = apps(tools)
    installable = installable()

    offered =
      SiteState.get_active_sites()
      |> Enum.map(&conditions(&1.id, apps, installable))
      |> Enum.uniq_by(&%{&1 | rules: Rules.alike(&1.rules)})
      |> Enum.flat_map(&open(tools, &1))
      |> MapSet.new(& &1.name)

    Enum.filter(tools, &MapSet.member?(offered, &1.name))
  end

  @doc """
  Whether the application `app` is on for `site_id`: always for the core's own, a tool with no
  application and any application a site does not install; otherwise installed there and switched
  on. On All sites (nil) every application counts as on. No query.
  """
  @spec app_on?(atom() | nil, String.t() | nil) :: boolean()
  def app_on?(_app, nil), do: true
  def app_on?(app, site_id), do: on_site?(app, site_id, installable())

  @doc """
  How the tools of the group `key` stand on `site_id`, the site's own rules for them: how many it
  offers there (`tools`), how many of those ask a person before they run (`ask`), how many the
  site or its rules keep from agents (`never`), and how many a rule keeps for a person to run in
  the admin (`person`, #201). The tools of
  extensions off there or turned off count in none. The hub's own tools only, not an outside server's; no query but a made group's row (`group/2`).
  """
  @spec site_rules(String.t(), String.t()) :: %{
          tools: non_neg_integer(),
          ask: non_neg_integer(),
          never: non_neg_integer(),
          person: non_neg_integer()
        }
  def site_rules(site_id, key) do
    case group(site_id, key) do
      %Group{} = group ->
        set = Rules.of(site_id)
        off = StandIns.tools_off(site_id)
        installable = installable()

        caps =
          tools()
          |> Enum.filter(fn tool ->
            Group.holds?(group, tool) and on_site?(tool.app, site_id, installable) and
              not MapSet.member?(off, tool.name)
          end)
          |> Enum.frequencies_by(
            &((person?(set, &1, group) && :person) || Rules.verdict(set, &1, nil, group).cap)
          )

        %{
          tools: Map.get(caps, :alone, 0) + Map.get(caps, :ask, 0),
          ask: Map.get(caps, :ask, 0),
          never: Map.get(caps, :never, 0),
          person: Map.get(caps, :person, 0)
        }

      nil ->
        %{tools: 0, ask: 0, never: 0, person: 0}
    end
  end

  defp installable, do: MapSet.new(Extensions.installable(), & &1.app)

  @doc """
  Whether `tool` is a person's under the rules `set` (through `group`): only a person runs it,
  in the admin, never an agent. Its class says so (`:person`, a permanent removal locked to
  Never) or a rule keeps it for a person. The hub page and the Library count these apart from
  the tools set to Never or turned off (#201). No query.
  """
  @spec person?(Rules.t(), Tool.t(), Group.t() | nil) :: boolean()
  def person?(set, tool, group \\ nil),
    do: tool.risk == :person or Rules.verdict(set, tool, nil, group).cap == :person

  @doc """
  How many operations the installed extensions declare that nobody can call, because the resource
  or the action they name is not there: they are in neither `tools/0` nor `library/1`. No query.
  """
  @spec uncallable() :: non_neg_integer()
  def uncallable, do: Enum.count(Operation.all(), &(not callable?(&1.resource, &1.action)))

  # Each callable tool as the Library's tool and as the hub's, by name: built once for the
  # plugins that run now and kept in `:persistent_term` beside what they were built from, so a
  # read is one term and a plugin started or stopped builds them again (see the moduledoc).
  defp offered, do: elem(kept(), 0)

  defp kept do
    stamp = stamp()

    case :persistent_term.get(@kept, nil) do
      {^stamp, offered, schemas, dropped} -> {offered, schemas, dropped}
      _stale -> kept(stamp)
    end
  end

  @doc """
  A number that changes when the tools change: a plugin that adds tools, risks or risk classes
  started, stopped or recompiled. A cache of something built from the tools keys on it, so a tool
  an extension adds shows at once (`MishkaAutomation.Hub.Lua.Docs.surface/1`). No query: the
  installer's compiled modules.
  """
  @spec version() :: non_neg_integer()
  def version, do: :erlang.phash2(stamp())

  # What the tools are built from: the module each event runs now and its plugins, as the
  # installer compiled them. A plugin started, stopped or recompiled changes it.
  defp stamp do
    Enum.map(@stamped, fn event ->
      case ModuleStateCompiler.event_module(event) do
        nil -> nil
        module -> {module, module.initialize().plugins}
      end
    end)
  end

  defp kept(stamp) do
    {duration, {offered, schemas, dropped}} =
      :timer.tc(fn -> build() |> described() end, :native)

    :persistent_term.put(@kept, {stamp, offered, schemas, dropped})
    :telemetry.execute(@built, %{count: length(offered), duration: duration}, %{})
    {offered, schemas, dropped}
  end

  # Each tool with the Ash AI part of its input schema, as it runs for anyone and as a master runs
  # it (`MishkaAutomation.Hub.Tool.ash_schemas/1`): a tool one of them did not build for is dropped,
  # since no agent could be told how to call it.
  defp described({offered, dropped}) do
    built =
      offered
      |> Enum.flat_map(&variants(elem(&1, 1)))
      |> Tool.ash_schemas()

    {kept, lost} =
      offered
      |> Enum.map(&{&1, schema_failure(elem(&1, 1), built)})
      |> Enum.split_with(&is_nil(elem(&1, 1)))

    {Enum.map(kept, &elem(&1, 0)),
     for({key, {:ok, schema}} <- built, into: %{}, do: {key, schema}),
     dropped ++
       Enum.map(lost, fn {{_listed, tool}, reason} ->
         drop(tool, :schema, "Ash AI did not build its input schema (#{Raised.kinds(reason)})")
       end)}
  end

  defp variants(%Tool{input_schema: %{}}), do: []

  defp variants(%Tool{} = tool),
    do:
      [tool.action, tool.master_action]
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.map(&%{tool | action: &1})

  # Why the first of `tool`'s variants whose schema did not build failed, or nil when all built.
  defp schema_failure(tool, built) do
    tool
    |> variants()
    |> Enum.find_value(fn variant ->
      case Map.fetch!(built, Tool.schema_key(variant)) do
        {:ok, _schema} -> nil
        {:error, reason} -> reason
      end
    end)
  end

  defp build do
    operations = Operation.all()
    declared = declared()
    hand = MapSet.new(operations ++ declared, & &1.name)
    names = MapSet.new(operations, & &1.name)
    {facts, added} = Enum.split_with(declared, &MapSet.member?(names, &1.name))
    {shadowed, derived} = Enum.split_with(Actions.all(), &MapSet.member?(hand, &1.name))

    by_name =
      Map.new(
        Enum.map(operations, &{&1.name, %{master_action: &1.master_action}}) ++
          Enum.map(derived, &{&1.name, derived_facts(&1)})
      )
      |> Map.merge(
        Map.new(
          Enum.map(facts, &{&1.name, Map.take(&1, @facts)}) ++
            Enum.map(added, &{&1.name, Map.take(&1, @facts ++ @own)})
        ),
        fn _name, own, declared -> Map.merge(own, declared) end
      )
      |> Map.merge(Map.new(shadowed, &{&1.name, said(&1)}), fn _name, own, said ->
        Map.merge(own, said)
      end)

    {built, dropped} =
      (operations ++
         Enum.flat_map(added, &operation/1) ++ Enum.map(derived, &derived_operation/1))
      |> Enum.filter(&(callable?(&1.resource, &1.action) and not above_site?(&1)))
      |> Tools.from()
      |> Enum.map(&{&1, build(&1, Map.get(by_name, &1.name, %{}))})
      |> Enum.split_with(&match?({_listed, %Tool{}}, &1))

    offered =
      built
      |> Enum.map(fn {tool, hub} ->
        {Map.merge(
           tool,
           Map.take(hub, [:rule, :rule_when, :rule_on, :alone_when, :risk, :default])
         ), hub}
      end)
      |> Enum.uniq_by(&elem(&1, 1).name)
      |> Enum.sort_by(&elem(&1, 1).name)

    {offered, Enum.map(dropped, &elem(&1, 1))}
  end

  @doc """
  Whether `map` (an operation, or a map of `"agent:actions"`) runs an action that only a master may run,
  with no site (`TenantContext`'s `require_master`), and that is no master's twin of a site's: the
  archived sites, or a new site. The hub offers none of them, a master does them in the admin. No query.
  """
  @spec above_site?(map()) :: boolean()
  def above_site?(%{action: action, master_action: action}), do: false

  def above_site?(%{resource: resource, action: action}),
    do: TenantContext.requires_master?(resource, action)

  # A derived action as the Library reads an operation: the action a site user runs, or the
  # master twin when only a master has one, so its risk follows the action that runs.
  defp derived_operation(map),
    do: %Operation{
      name: map.name,
      resource: map.resource,
      action: map.action || map.master_action,
      master_action: map.master_action,
      visibility: [],
      description: map.summary,
      stages: [],
      required: []
    }

  defp derived_facts(map),
    do:
      map
      |> derived_reach()
      |> Map.merge(generic_facts(map))
      |> Map.merge(alone(map))

  # A generic action its extension declares a read (`reads`) or a plain change (`changes`, its
  # map's type `:update`) is that, and runs alone, never scored by its name as permanent.
  defp generic_facts(%{type: type, resource: resource, action: action, master_action: master})
       when type in [:read, :update] do
    case Ash.Resource.Info.action(resource, action || master) do
      %{type: :action} -> %{risk: (type == :read && :read) || :change, default: :alone}
      _own_type -> %{}
    end
  end

  defp generic_facts(_map), do: %{}

  # A change its extension declares to run alone (`alone`), though nothing takes it back: a draft's
  # words, which no visitor sees. A site may still ask first.
  defp alone(%{alone: true}), do: %{default: :alone}
  defp alone(_map), do: %{}

  # What the action's own extension says of when it asks holds for a tool written by hand over it too.
  defp said(map), do: map |> Map.take([:rule, :rule_when, :rule_on]) |> Map.merge(alone(map))

  defp derived_reach(map),
    do: %{
      action: map.action,
      master_action: map.master_action,
      group: map.group,
      open_to: map.open_to,
      rule: map.rule,
      rule_when: map.rule_when,
      rule_on: Map.get(map, :rule_on),
      derived: true,
      reach:
        for(
          name <- Enum.uniq([map.action, map.master_action]),
          not is_nil(name),
          into: %{},
          do: {name, Reach.plan(map.resource, name)}
        )
    }

  @doc """
  Every group of the hub on `site_id`, in the order the plugins gave them; a repeated key is
  dropped, and so is a group in code the site turned off (`MishkaAutomation.Hub.Settings.group_off?/2`,
  ADR 0028), so `group/2` and `at/2` do not find it either and its address answers 404.
  With no site (nil) only the groups every site has: those in code, off or not, never an MCP an
  admin made (`MishkaAutomation.Hooks.HubMadeGroups`, one read of the site's MCPs otherwise).
  """
  @spec groups(String.t() | nil) :: [Group.t()]
  def groups(site_id \\ nil), do: asked(site_id, nil)

  @doc """
  The group whose key is `key` on `site_id`, or nil. A group in code reads nothing; an MCP an
  admin made is one read of its row, by its unique key.
  """
  @spec group(String.t() | nil, String.t()) :: Group.t() | nil
  def group(site_id, key) when is_binary(key),
    do: site_id |> asked(key) |> Enum.find(&(&1.key == key))

  def group(_site_id, _key), do: nil

  @doc """
  The group of a made MCP's row, built as `"hub:groups"` builds it
  (`MishkaAutomation.Hooks.HubMadeGroups.group/1`) with no read, paused or not: what the MCP's
  page draws its rules and verdicts from. A paused MCP is no group of the site, so
  `group/2` has none for it.
  """
  @spec made_group(HubMcp.t()) :: Group.t() | nil
  def made_group(%HubMcp{} = mcp),
    do: mcp |> HubMadeGroups.group() |> group_of() |> List.first()

  @doc "The group whose key is `key` among those every site has (`groups/1` with no site), or nil."
  @spec group(String.t()) :: Group.t() | nil
  def group(key), do: group(nil, key)

  @doc """
  The group of `site_id` whose address ends in `path` (`/mcp/<path>`), or nil: the door's one
  look-up of a request (no read for a group in code, one for a made MCP).
  """
  @spec at(String.t() | nil, String.t()) :: Group.t() | nil
  def at(site_id, path) when is_binary(path),
    do: site_id |> asked(path) |> Enum.find(&(Group.address(&1) == path))

  def at(_site_id, _path), do: nil

  @doc """
  The group of `site_id` whose key or address is `word`, or nil: what a new MCP's key may not be
  (`MishkaAutomation.Resources.Validations.HubMcpKey`). A built-in MCP the site turned off still
  holds its key, so it is found here.
  """
  @spec holder(String.t() | nil, String.t()) :: Group.t() | nil
  def holder(site_id, word) when is_binary(word),
    do: site_id |> declared(word) |> Enum.find(&(&1.key == word or Group.address(&1) == word))

  defp asked(site_id, only),
    do: site_id |> declared(only) |> Enum.reject(&off?(&1, site_id))

  defp declared(site_id, only) do
    Events.hub_groups()
    |> Hook.call(%{groups: [], site_id: site_id, only: only})
    |> listed(:groups)
    |> Enum.flat_map(&group_of/1)
    |> Enum.uniq_by(& &1.key)
  end

  # A group in code the site turned off (`MishkaAutomation.Hub.Settings.group_off?/2`, ADR 0028);
  # with no site, every group in code is listed, off or not.
  defp off?(%Group{mcp_id: nil, key: key}, site_id) when is_binary(site_id),
    do: HubSettings.group_off?(key, site_id)

  defp off?(_group, _site_id), do: false

  @doc "The tools of the group `key` that `caller` may find, by name (see the moduledoc)."
  @spec for(Caller.t(), String.t()) :: [Tool.t()]
  def for(%Caller{} = caller, key) do
    caller
    |> offered(key)
    |> told(:for, caller, key)
  end

  @doc """
  The tools of each group of `keys` that `caller` may find, by key, as `for/2` answers each: the
  outside servers are read once for them all (the hub page's cost of each full group).
  """
  @spec for_each(Caller.t(), [String.t()]) :: %{String.t() => [Tool.t()]}
  def for_each(%Caller{} = caller, keys) when is_list(keys) do
    outside = outside(caller)

    Map.new(keys, fn key ->
      {key, caller |> offered(key, outside) |> told(:for, caller, key)}
    end)
  end

  @doc """
  The tools of the group `key` that `caller` may find whose words match `text`, the best first, at
  most #{@found}: a word of the name counts twice a word of the summary, and a word of three
  letters or more matches the start of a tool's word, a shorter one only the same word. Of two
  equally good, one written for agents comes before one derived from an action (ADR 0026). An empty
  `text` finds the first #{@found} by name.
  """
  @spec find(Caller.t(), String.t(), String.t() | nil) :: [Tool.t()]
  def find(%Caller{} = caller, key, text), do: find(caller, key, text, offered(caller, key))

  @doc """
  As `find/3`, among `tools`: the caller's tools of the group `key` as `for/2` answered them, so a
  caller who also needs the whole list (`MishkaAutomation.Hub.Protocol.Full.fits?/2`) reads it
  once. No query.
  """
  @spec find(Caller.t(), String.t(), String.t() | nil, [Tool.t()]) :: [Tool.t()]
  def find(%Caller{} = caller, key, text, tools) when is_list(tools),
    do: tools |> scored(words(text || ""), %{}) |> best(caller, key)

  @doc """
  What an agent's search answers: as `find/4`, with how the tools were found: `by: :meaning` when the site's embedding model
  ranked them beside their words, so a tool that says the same in other words is found too,
  `:words` when only their words did (`MishkaAutomation.Hub.ToolVectors.strengths/3`).

  A tool counts by both at once: `1 - (1 - words) * (1 - meaning)`, each a share of 1.
  """
  @spec search(Caller.t(), String.t(), String.t() | nil, [Tool.t()] | nil) ::
          %{tools: [Tool.t()], by: :meaning | :words}
  def search(caller, key, text, tools \\ nil)

  def search(%Caller{} = caller, key, text, nil),
    do: search(caller, key, text, offered(caller, key))

  def search(%Caller{} = caller, key, text, tools) do
    text = String.trim(text || "")

    {by, close} =
      case text != "" and ToolVectors.strengths(caller, text, tools) do
        {:ok, close} -> {:meaning, close}
        _by_words -> {:words, %{}}
      end

    %{tools: tools |> scored(words(text), close) |> best(caller, key), by: by}
  end

  @doc """
  `tools`, the hub's or the Library's, the best for `text` first, for a person who reads the list: by how
  many of its words are in a tool's name, then the name with the fewest others, so "draft" is
  `workflows.draft` before `runtime:layout_draft:create`, then by how many are in what the tool is said to
  do. Words match as in `find/3`. None is left out, and with no word in `text` they keep their order. No
  query.
  """
  @spec ranked([Tool.t() | Tools.t()], String.t()) :: [Tool.t() | Tools.t()]
  def ranked(tools, text) do
    case words(text) do
      [] ->
        tools

      words ->
        Enum.sort_by(tools, fn tool ->
          {named, told} = score(tool, words)
          {-named, MapSet.size(words_of(tool).named), -told, tool.name}
        end)
    end
  end

  @doc "The tool `name` of the group `key`, when `caller` may find it."
  @spec describe(Caller.t(), String.t(), String.t()) :: {:ok, Tool.t()} | {:error, :not_found}
  def describe(%Caller{} = caller, key, name) do
    case verdict_of(caller, key, name) do
      {:ok, tool, _verdict} -> {:ok, tool}
      _hidden -> {:error, :not_found}
    end
  end

  @doc """
  The tool `name` of the group `key` with its verdict for `caller` (`MishkaAutomation.Hub.Rules`):
  `{:ok, tool, verdict}` when it is offered (alone, or asking first); `{:person, tool, verdict}`
  when the caller could use it but a rule keeps it for a person, so the door answers its line;
  `{:hidden, tool, verdict}` when a rule or Never hides it (the door answers which rule says Never,
  or `not_found` for the hub's own, `MishkaAutomation.Hub.Call.never/3`, and logs the rule's
  source); `{:error, :not_found}` for any other name: of another group, beyond the caller's
  permissions, off on the site or no tool at all. `outside` stands for the caller's outside
  servers' tools when the caller already knows them (`[]` for a CMS tool on another site, which
  then reads nothing); nil reads them.
  """
  @spec verdict_of(Caller.t(), String.t(), String.t(), [Tool.t()] | nil) ::
          {:ok, Tool.t(), Rule.t()}
          | {:person, Tool.t(), Rule.t()}
          | {:hidden, Tool.t(), Rule.t()}
          | {:error, :not_found}
  def verdict_of(caller, key, name, outside \\ nil)

  def verdict_of(%Caller{} = caller, key, name, outside) when is_binary(name) do
    {set, group, reachable} = reachable(caller, key, outside)

    answer =
      case Enum.filter(reachable, &(&1.name == name)) do
        [tool] -> judged(Rules.verdict(set, tool, caller, group), tool)
        _none -> {:error, :not_found}
      end

    found = if match?({:ok, _tool, _verdict}, answer), do: [elem(answer, 1)], else: []
    told(found, :describe, caller, key)
    answer
  end

  def verdict_of(caller, key, _name, _outside) do
    told([], :describe, caller, key)
    {:error, :not_found}
  end

  @doc """
  What `verdict_of/4` answers for each of `names` of the group `key`, by name, with one read of
  what `caller` reaches: a step that names several tools learns at once which it may offer and why
  not the others (`kept_from/3`). `outside` as in `verdict_of/4`.
  """
  @spec verdicts(Caller.t(), String.t(), [String.t()], [Tool.t()] | nil) :: %{
          String.t() =>
            {:ok, Tool.t(), Rule.t()}
            | {:person, Tool.t(), Rule.t()}
            | {:hidden, Tool.t(), Rule.t()}
            | {:error, :not_found}
        }
  def verdicts(%Caller{} = caller, key, names, outside \\ nil) do
    {set, group, reachable} = reachable(caller, key, outside)
    named = MapSet.new(names)

    answers =
      for tool <- reachable,
          MapSet.member?(named, tool.name),
          into: Map.new(named, &{&1, {:error, :not_found}}),
          do: {tool.name, set |> Rules.verdict(tool, caller, group) |> judged(tool)}

    told(for({_name, {:ok, tool, _verdict}} <- answers, do: tool), :for, caller, key)
    answers
  end

  @typedoc """
  Why a tool is not offered: the rule that hides it or keeps it for a person, `:off` (turned off in
  the Library), `:gone` (no tool of the site now), `:no_right` (its caller may not use it), or `:visitor` (somebody
  outside asked for the run, and a signed-out visitor may not read it, `MishkaAutomation.Guard.Visitor`).
  """
  @type kept_from :: Rule.t() | :off | :gone | :no_right | :visitor

  @doc """
  Why `verdicts/4` offers `site_id`'s caller some of its names not, each `{name, why}` in the order
  of `names`. No query, but for the site's outside servers (one) when a tool of one is out of the
  caller's reach.
  """
  @spec kept_from(map(), [String.t()], String.t()) :: [{String.t(), kept_from()}]
  def kept_from(answers, names, site_id) do
    beyond = for {name, {:error, :not_found}} <- answers, do: name
    off = if beyond == [], do: MapSet.new(), else: StandIns.tools_off(site_id)
    known = beyond |> Enum.reject(&MapSet.member?(off, &1)) |> known(site_id)

    for name <- names, why = why_kept(answers[name], name, off, known), do: {name, why}
  end

  # Which of `names` the site has.
  defp known([], _site_id), do: []

  defp known(names, site_id) do
    own = Enum.filter(tools(), &(&1.name in names and app_on?(&1.app, site_id)))

    outside =
      if Enum.any?(names, &String.starts_with?(&1, "outside:")),
        do: Servers.site_tools(site_id),
        else: []

    Enum.map(own ++ outside, & &1.name)
  end

  defp why_kept({:ok, _tool, _verdict}, _name, _off, _known), do: nil
  defp why_kept({_kept, _tool, %Rule{source: :hub}}, _name, _off, _known), do: :no_right
  defp why_kept({_kept, _tool, %Rule{} = rule}, _name, _off, _known), do: rule

  defp why_kept({:error, :not_found}, name, off, known) do
    cond do
      MapSet.member?(off, name) -> :off
      name in known -> :no_right
      true -> :gone
    end
  end

  @doc """
  What `verdict_of/4` answers for the tool `name` of the group `key`, and where that is
  `not_found`, why, for a person who opened the tool by its name: `{:off, tool}` (turned off in
  the Library), `{:sign_in, tool, server}` (its server wants this person's own sign-in),
  `{:paused, tool, server}`, `server` being its name, or `{:needs, tool, permissions}` (any one of
  them is enough and they hold none). Only for a member of staff, and for a tool they may read of:
  one of a master's stays `{:error, :not_found}`, as a name nobody declared does. At most four queries more, all for a tool of an outside server.
  """
  @spec standing(Caller.t(), String.t(), String.t()) ::
          {:ok, Tool.t(), Rule.t()}
          | {:person, Tool.t(), Rule.t()}
          | {:hidden, Tool.t(), Rule.t()}
          | {:off, Tool.t()}
          | {:sign_in | :paused, Tool.t(), String.t()}
          | {:needs, Tool.t(), [String.t()]}
          | {:error, :not_found}
  def standing(%Caller{} = caller, key, name) do
    case verdict_of(caller, key, name) do
      {:error, :not_found} -> beyond(caller, name)
      found -> found
    end
  end

  @doc """
  The name of the paused outside server the tool `name` waits on, when `caller` would have that
  tool in the group `key` were the server on: its group, the permissions, the Library and the
  rules all let it. Nil for anyone else, who learns nothing of it. One query for a name of an
  outside tool, else none.
  """
  @spec paused(Caller.t(), String.t(), String.t()) :: String.t() | nil
  def paused(%Caller{} = caller, key, name) do
    with {tool, server} <- Servers.paused_tool(caller.site_id, name),
         {set, group, [_one | _more] = reachable} <- reachable(caller, key, [tool]),
         %Tool{} = tool <- Enum.find(reachable, &(&1.name == name)),
         true <- set |> Rules.verdict(tool, caller, group) |> Rules.open?() do
      server
    else
      _not_theirs -> nil
    end
  end

  defp beyond(caller, name) do
    with true <- Caller.on_own_site?(caller) and Caller.staff?(caller),
         %Tool{} = tool <- named(caller, name),
         {true, tool} <- {permitted?(tool, caller), tool} do
      case MapSet.member?(StandIns.tools_off(caller.site_id), name) do
        true -> {:off, tool}
        false -> held_up(caller, tool)
      end
    else
      {false, tool} -> without(tool, Tools.asked_for(tool))
      _no_word -> {:error, :not_found}
    end
  end

  defp without(_tool, []), do: {:error, :not_found}
  defp without(tool, permissions), do: {:needs, tool, permissions}

  defp named(caller, name) do
    caller.site_id
    |> site_known()
    |> seen_by(caller.user)
    |> Enum.find(&(&1.name == name))
  end

  defp held_up(caller, tool) do
    case Servers.held_up(caller, tool) do
      {why, server} -> {why, tool, server}
      nil -> {:error, :not_found}
    end
  end

  defp judged(%Rule{cap: cap} = verdict, tool) when cap in [:alone, :ask],
    do: {:ok, tool, verdict}

  defp judged(%Rule{cap: :person} = verdict, tool), do: {:person, tool, verdict}
  defp judged(verdict, tool), do: {:hidden, tool, verdict}

  defp offered(caller, key, outside \\ nil) do
    {set, group, reachable} = reachable(caller, key, outside)
    Enum.filter(reachable, &(set |> Rules.verdict(&1, caller, group) |> Rules.open?()))
  end

  # The tools of the caller's site's outside servers: none for nobody, who never reaches one.
  defp outside(%Caller{open: true}), do: []

  defp outside(caller),
    do: if(Caller.on_own_site?(caller), do: Servers.tools(caller), else: [])

  # Every tool of the group the caller could use but for the hub's rules, with the rules and the
  # group they are judged by.
  defp reachable(caller, key, outside) do
    with true <- Caller.on_own_site?(caller),
         %Group{} = group <- group_of_caller(caller, key),
         true <- Group.open?(group) == Caller.nobody?(caller),
         true <- group.open_to in [:site_user, :anyone] or Caller.staff?(caller) do
      choices = %{
        off: StandIns.tools_off(caller.site_id),
        master?: Caller.master?(caller),
        staff?: Caller.staff?(caller),
        nobody?: Caller.nobody?(caller),
        installable: installable()
      }

      tools =
        (tools() ++ (outside || outside(caller)))
        |> Enum.filter(&reachable?(&1, group, caller, choices))
        |> Enum.map(&Tool.for_caller(&1, caller))
        |> Enum.reject(&is_nil(&1.action))

      {Rules.of(caller.site_id, caller), group, tools}
    else
      _not_here -> {nil, nil, []}
    end
  end

  # The group the door already read for this caller (`Caller.tool_group`), else read now.
  defp group_of_caller(%Caller{tool_group: %Group{key: key} = group}, key), do: group
  defp group_of_caller(%Caller{site_id: site_id}, key), do: group(site_id, key)

  defp reachable?(tool, group, caller, choices) do
    Group.holds?(group, tool) and open_to?(tool.open_to, choices) and
      on_site?(tool.app, caller.site_id, choices.installable) and
      not MapSet.member?(choices.off, tool.name) and
      there?(tool, caller) and permitted?(tool, caller)
  end

  defp there?(%Tool{only_in: nil}, _caller), do: true

  defp there?(%Tool{only_in: :page_editor}, %Caller{origin: origin}),
    do: is_map(origin) and origin[:page_editor] == true

  # One ladder: a master reaches every tool, staff every tool but a master's, a site user those
  # open to site users or to anyone, nobody only those open to anyone.
  defp open_to?(:anyone, _choices), do: true
  defp open_to?(_open_to, %{nobody?: true}), do: false
  defp open_to?(:site_user, _choices), do: true
  defp open_to?(:master, %{master?: master?}), do: master?
  defp open_to?(_staff, %{staff?: staff?}), do: staff?

  defp on_site?(nil, _site_id, _installable), do: true
  defp on_site?(:mishka_cms_core, _site_id, _installable), do: true

  defp on_site?(app, site_id, installable) do
    not MapSet.member?(installable, app) or
      (Extensions.installed?(site_id, app) and Extensions.active?(site_id, app))
  end

  defp permitted?(%Tool{needs: [], open_to: open_to}, _caller)
       when open_to in [:site_user, :anyone],
       do: true

  defp permitted?(%Tool{}, %Caller{user: nil}), do: false

  # A derived tool names no permission: the caller is staff (its rung said so), and the action's
  # own policies decide, as they do in the admin. What they certainly refuse is left out, read
  # from the policies the catalogue kept for the action the caller runs (`Reach`), no query.
  defp permitted?(%Tool{needs: [], derived: true} = tool, caller),
    do: not Reach.refused?(Map.get(tool.reach, Tool.action_for(tool, caller)), caller.user)

  defp permitted?(%Tool{needs: []}, caller),
    do: AccessPermissions.match?(caller.user, %{}, permissions: ["admin:dashboard:*"])

  defp permitted?(%Tool{needs: needs} = tool, caller) do
    AccessPermissions.match?(caller.user, %{}, permissions: needs) or
      Pictures.by_hand?(tool.name, caller)
  end

  defp best(ranked, caller, key), do: ranked |> Enum.take(@found) |> told(:find, caller, key)

  defp scored(tools, [], close) when close == %{}, do: tools

  defp scored(tools, words, close) do
    most = max(3 * length(words), 1)

    tools
    |> Enum.map(fn tool ->
      {named, told} = score(tool, words)
      by_words = (2 * named + told) / most
      {1 - (1 - by_words) * (1 - Map.get(close, tool.name, 0.0)), tool}
    end)
    |> Enum.filter(fn {score, _tool} -> score > 0 end)
    |> Enum.sort_by(fn {score, tool} -> {-score, tool.derived, tool.name} end)
    |> Enum.map(&elem(&1, 1))
  end

  # How many of `words` the tool's name holds, and how many its summary.
  defp score(tool, words) do
    %{named: named, told: told} = words_of(tool)

    Enum.reduce(words, {0, 0}, fn word, {in_name, in_told} ->
      {in_name + matches(named, word), in_told + matches(told, word)}
    end)
  end

  # A word of three letters or more matches the start of a tool's word (`note` finds `notes`); a
  # shorter one only itself, so the `a` of "save a note" does not match every `automation` tool.
  defp matches(set, word) when byte_size(word) < 3, do: if(word in set, do: 1, else: 0)

  defp matches(set, word),
    do: if(Enum.any?(set, &String.starts_with?(&1, word)), do: 1, else: 0)

  # A tool's words, split once when the catalogue builds it; an outside server's now.
  defp words_of(%Tool{words: %{named: _named, told: _told} = words}), do: words

  defp words_of(tool),
    do: %{named: MapSet.new(words(tool.name)), told: MapSet.new(words(tool.summary || ""))}

  defp words(text) do
    text
    |> String.downcase()
    |> String.split(~r/[^a-z0-9]+/u, trim: true)
    |> Enum.map(&singular/1)
  end

  defp singular(word) when byte_size(word) > 3,
    do: if(String.ends_with?(word, "s"), do: String.slice(word, 0..-2//1), else: word)

  defp singular(word), do: word

  defp told(tools, op, caller, key) do
    :telemetry.execute(@event, %{count: length(tools)}, %{
      op: op,
      group: key,
      site_id: caller.site_id,
      client_id: caller.client_id,
      user_id: Caller.user_id(caller)
    })

    tools
  end

  defp declared do
    Events.hub_tools()
    |> Hook.call(%{tools: []})
    |> listed(:tools)
    |> Enum.filter(&named?/1)
  end

  defp named?(%{name: name}) when is_binary(name), do: true

  defp named?(other) do
    Logger.warning(
      "[MishkaAutomation.Hub] a hub:tools entry without a name was dropped, of the resource #{Raised.entry(%{key: Map.get(other, :resource)})}"
    )

    false
  end

  defp listed(%{} = data, key) do
    case Map.get(data, key) do
      list when is_list(list) -> Enum.filter(list, &is_map/1)
      _other -> []
    end
  end

  defp listed(_data, _key), do: []

  defp operation(%{name: name, resource: resource, action: action} = map)
       when is_atom(resource) and is_atom(action) do
    [
      %Operation{
        name: name,
        resource: resource,
        action: action,
        visibility: List.wrap(map[:needs]),
        description: map[:summary],
        stages: [],
        required: []
      }
    ]
  end

  defp operation(map) do
    Logger.warning(
      "[MishkaAutomation.Hub] the hub:tools entry #{inspect(map[:name])} names no resource and action, so it was dropped"
    )

    []
  end

  defp callable?(resource, action)
       when is_atom(resource) and is_atom(action) and not is_nil(action),
       do: ResourceInfo.resource?(resource) and not is_nil(ResourceInfo.action(resource, action))

  defp callable?(_resource, _action), do: false

  defp build(tool, facts) do
    with {:ok, built} <-
           tool |> Tool.fields() |> Map.merge(facts) |> said_when() |> Tool.builder(),
         :ok <- Tool.open_problem(built) do
      %{built | words: words_of(built)}
    else
      {:error, errors} when is_list(errors) or is_map(errors) ->
        drop(tool, :invalid, Raised.kinds(errors))

      {:error, reason} ->
        drop(tool, reason, "it may not be open to anyone (#{Raised.kinds(reason)})")
    end
  end

  # A rule that asks about some input or some record says when the action asks (ADR 0030 point 3):
  # the class's own Ask first yields to it, so a call it does not match runs as the site sets the
  # tool, and one it matches still asks, whatever the site chose.
  defp said_when(%{rule: :ask, default: :ask} = fields) do
    case Enum.any?([fields[:rule_when], fields[:rule_on]], &(is_map(&1) and &1 != %{})) do
      true -> %{fields | default: :alone}
      false -> fields
    end
  end

  defp said_when(fields), do: fields

  defp drop(%{name: name, source: source}, reason, why) do
    Logger.warning("[MishkaAutomation.Hub] the tool #{inspect(name)} was dropped: #{why}")
    :telemetry.execute(@dropped, %{count: 1}, %{tool: name, reason: reason})
    %{name: name, source: source, reason: reason}
  end

  defp group_of(map) do
    map = Map.update(map, :rules, [], &Rules.from_kept(&1, :mcp))

    case Group.builder(map) do
      {:ok, group} ->
        [group]

      {:error, errors} ->
        Logger.warning(
          "[MishkaAutomation.Hub] the group #{inspect(map[:key])} was dropped: #{Raised.kinds(errors)}"
        )

        []
    end
  end
end
