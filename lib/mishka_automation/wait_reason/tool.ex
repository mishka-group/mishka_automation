# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WaitReason.Tool do
  @moduledoc """
  The core's wait reason `tool` (#348): the tool of a "Use a CMS tool" step does not run on the site
  now, whoever asks. It is turned off, set to Never, kept for a person or refused by a rule of the hub or
  the site's "Never allowed", or it is gone: its outside server was removed or
  lists it no more, or its extension is not installed any more. Each is what `MishkaAutomation.StepType.ToolCall.stands/3` answers for a member of
  staff, so a page and a step never say two things.

  A rule about one value of the tool's input holds no start: nobody knows the value before the run. The
  step says it, as before, and so it does for what one person may not do. A tool that reads one
  person's own rows (`MishkaAutomation.Hub.Rules.one_persons/0`) holds none either: no setting opens it to
  a run, so waiting would end nowhere.

  `said/2` names who made it so and why, from the line their change left
  (`MishkaAutomation.ToolChange`, or the rule itself for "Never allowed"): two queries for any number of
  tools, and one for each outside server's tool.
  """

  use MishkaAutomation.WaitReason,
    key: "tool",
    label: "A tool does not run",
    summary: "The tool of a step is off, never allowed here, a person's only, or gone."

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{BlockRule, People, ToolChange, Tools}
  alias MishkaAutomation.Hub.{Rule, Rules, Servers}
  alias MishkaAutomation.Hub.Rules.{Kept, Names}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.StepType.ToolCall
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.States.SettingsState

  @staff %{site_id: nil}
  @one_persons Rules.one_persons()
  @library [
    "admin:dashboard:automation:library",
    "admin:api:automation:library",
    "admin:dashboard:automation:settings",
    "admin:api:automation:settings"
  ]
  @hub ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
  @trust ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @rule_kinds [:rule_added, :rule_changed, :rule_restored]
  @kinds [:off, :policy | @rule_kinds]
  @newest 100

  @impl MishkaAutomation.WaitReason
  def needs(step), do: step |> Use.tool_of() |> List.wrap()

  @impl MishkaAutomation.WaitReason
  def missing(names, site_id) do
    for name <- names,
        tool = Tools.of(name, site_id),
        tool.resource not in @one_persons,
        state = tool |> ToolCall.stands(site_id, @staff) |> of_server(name, site_id),
        not runs?(state),
        into: %{},
        do: {name, state}
  end

  # Its server is still connected and lists the tool no more, which only the service can mend.
  defp of_server(:missing, "outside:" <> _tool = name, site_id),
    do: if(Servers.prefix(name) in Servers.prefixes(site_id), do: :unlisted, else: :missing)

  defp of_server(state, _name, _site_id), do: state

  defp runs?(%Rule{cap: cap}), do: cap in [:alone, :ask]
  defp runs?(_off_or_missing), do: false

  @impl MishkaAutomation.WaitReason
  def refresh(site_id) do
    for id <- [nil, site_id], key <- StandIns.tool_keys(), do: SettingsState.refresh_key(id, key)
    for scope <- [nil, site_id, {:never, site_id}], do: Kept.stale(scope)
    :ok
  end

  @impl MishkaAutomation.WaitReason
  def short(name, state), do: plain("default", text(name, state), tool: Tools.name_of(name))

  defp text(_name, :off), do: gettext_noop(~s("{$tool}" is off))

  defp text("outside:" <> _tool, :missing),
    do: gettext_noop(~s("{$tool}" is gone with its server))

  defp text(_name, :unlisted),
    do: gettext_noop(~s(the outside server does not offer "{$tool}" any more))

  defp text(_name, :missing), do: gettext_noop(~s(no installed extension has "{$tool}"))

  defp text(_name, %{cap: :person}), do: gettext_noop(~s(only a person may do "{$tool}"))

  defp text(_name, %{cap: _never}),
    do: gettext_noop(~s("{$tool}" never runs from a workflow here))

  defp text(_name, _unknown), do: gettext_noop(~s(it is not known whether "{$tool}" may run))

  @impl MishkaAutomation.WaitReason
  def said(held, %{site_id: site_id, viewer: viewer}) do
    changes = changes(held, site_id)
    blocks = blocks(held, site_id)

    told =
      for {name, state} <- held, do: {name, state, made(name, state, site_id, changes, blocks)}

    people =
      told |> Enum.map(fn {_name, _state, made} -> made[:by_id] end) |> People.by_id(viewer)

    for {name, state, made} <- told do
      {may?, who} = may(state, viewer)

      %{
        what: short(name, state),
        since: made[:at],
        by: get_in(people, [made[:by_id], :name]),
        why: made[:why],
        next: next(name, state),
        may: may?,
        who: if(not may?, do: who),
        link: link(name, state, site_id),
        open: open(state)
      }
    end
  end

  # The lines the changes left, the newest first: the tools' own and those of the hub's rules.
  defp changes(held, site_id) do
    names = Enum.flat_map(held, fn {name, state} -> Names.of(name) ++ pattern(state) end)

    ToolChange
    |> Ash.Query.filter(
      tool in ^names and kind in ^@kinds and (site_id == ^site_id or is_nil(site_id))
    )
    |> Ash.Query.sort(at: :desc)
    |> Ash.Query.limit(@newest)
    |> Ash.read!(authorize?: false)
  end

  defp pattern(%Rule{tool: tool}), do: [tool]
  defp pattern(_state), do: []

  defp blocks(held, site_id) do
    case for({_name, %Rule{source: :blocked, tool: pattern}} <- held, do: pattern) do
      [] ->
        []

      patterns ->
        BlockRule
        |> Ash.Query.filter(pattern in ^patterns)
        |> Ash.read!(tenant: site_id, authorize?: false)
    end
  end

  # Who made it so: the change of the place that holds, the site's own or All sites'.
  defp made(name, :off, site_id, changes, _blocks) do
    place = if StandIns.own_tool_off(site_id, name), do: site_id
    of_change(changes, &(&1.kind == :off and &1.tool in Names.of(name) and &1.site_id == place))
  end

  defp made(name, %Rule{source: :policy}, site_id, changes, _blocks) do
    place = if StandIns.own_tool_policy(site_id, name), do: site_id

    of_change(
      changes,
      &(&1.kind == :policy and &1.to == "never" and &1.tool in Names.of(name) and
          &1.site_id == place)
    )
  end

  defp made(_name, %Rule{source: :blocked, tool: pattern}, _site_id, _changes, blocks) do
    case Enum.find(blocks, &(&1.pattern == pattern)) do
      nil -> %{}
      rule -> %{at: rule.inserted_at, by_id: rule.by_id, why: rule.why}
    end
  end

  defp made(_name, %Rule{source: source, tool: pattern, line: line}, _site_id, changes, _blocks)
       when source in [:site, :master] do
    changes
    |> of_change(
      &(&1.kind in @rule_kinds and &1.tool == pattern and
          is_nil(&1.site_id) == (source == :master))
    )
    |> Map.update(:why, line, &(&1 || line))
  end

  defp made(_name, _nobody_said, _site_id, _changes, _blocks), do: %{}

  defp of_change(changes, fits?) do
    case Enum.find(changes, fits?) do
      nil -> %{}
      change -> %{at: change.at, by_id: change.by_id, why: change.reason}
    end
  end

  defp next(_name, :off), do: gettext("What waits goes on when the tool is turned on again.")

  defp next("outside:" <> _tool = name, :missing) do
    plain(
      "default",
      gettext_noop(
        ~s(What waits goes on when a server "{$prefix}" that has the tool is connected again. Or publish the workflow with another tool, for new starts.)
      ),
      prefix: Servers.prefix(name)
    )
  end

  defp next(_name, :unlisted),
    do:
      gettext(
        "What waits goes on when the server offers the tool again. Or publish the workflow with another tool, for new starts."
      )

  defp next(_name, :missing),
    do:
      gettext(
        "What waits goes on when its extension is installed again. Or publish the workflow with another tool, for new starts."
      )

  defp next(_name, %{cap: _never_or_person}),
    do:
      gettext(
        "What waits goes on when the site lets workflows use the tool. Or publish the workflow without it, for new starts."
      )

  defp next(_name, _unknown), do: gettext("The site looks again within five minutes.")

  defp link(_name, %Rule{source: :blocked}, _site_id), do: Routes.trust_path(tab: "never")

  defp link("outside:" <> _tool, gone, _site_id) when gone in [:missing, :unlisted],
    do: Routes.hub_path()

  defp link(name, %Rule{}, site_id), do: Routes.tool_path(name, "policy", site_id)
  defp link(name, _state, site_id), do: Routes.tool_path(name, nil, site_id)

  defp open(%Rule{source: :blocked}), do: gettext("Open Never allowed")
  defp open(:unlisted), do: gettext("Open the MCP hub")
  defp open(_state), do: gettext("Open the tool")

  defp may(%Rule{source: :blocked}, viewer),
    do:
      {any?(viewer, @trust),
       gettext("Someone who manages Automation on this site can lift the rule.")}

  defp may(%Rule{source: :master}, viewer),
    do:
      {match?(%{site_id: nil}, viewer) and any?(viewer, @hub),
       gettext("Only a master can: the rule holds on every site.")}

  defp may(%Rule{source: :site}, viewer),
    do: {any?(viewer, @hub), gettext("Someone who manages the MCP hub can change the rule.")}

  defp may(%Rule{source: source}, _viewer) when source not in [:policy, :default],
    do: {false, gettext("Its extension keeps it so; nobody changes it on a page.")}

  defp may(%Rule{source: :default}, _viewer),
    do: {false, gettext("It is so on every site; publish the workflow without this step.")}

  defp may(_off_or_policy_or_gone, viewer),
    do:
      {any?(viewer, @library),
       gettext("Someone with the Library or the Settings of Automation can change it.")}

  defp any?(nil, _names), do: false
  defp any?(viewer, names), do: length(AccessPermissions.beyond(viewer, names)) < length(names)
end
