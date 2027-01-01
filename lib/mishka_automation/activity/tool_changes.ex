# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity.ToolChanges do
  @moduledoc """
  A tool's policy set, or the tool turned off or on, in the core's activity log
  (`MishkaAutomation.ToolChange`), one more branch of the log's query
  (`MishkaCmsCore.Activity.Behaviours.UnionSource`), registered on `activity:sources`.

  Each entry is filed under `MishkaAutomation.ToolChange`, read by whoever holds the Library or the
  settings area, a site's admin their own site's and a master every site's (a change on All sites
  has no site), and a rule of the MCP hub added or taken away (#193), which links to the hub; a
  rule of one MCP or one key also says which ("On the MCP Shop helper.", the name it has now, read
  in the same query) and links to its Rules tab. It
  names the tool, the change and why ("blog:blog_post:publish: Asks first to On
  its own. Why: the editors review every post") and links to the tool's page. Loosening the tool
  is a warning, a stricter change information.

  The MCPs without sign-in (#188 stage 7) add three: an MCP opened to anyone (`tool_mcp_opened`,
  linking to the MCP), and a master's change of the sites closed to them (`tool_closed_sites`)
  or of their ceilings (`tool_open_limits`), linking to the Settings page. Opening an MCP, and
  adding a site, are warnings.

  A built-in MCP turned off (`tool_group_off`) or on again (`tool_group_on`, a warning) for a
  site or for every site (#198, ADR 0028) links to the MCP's page.

  The waiting cards of an agent that ended because its person may use the hub no more
  (`tool_cards_ended`) say how many, never whose: who changed the account and when stand on the line.

  A key or sign-in let to change what is live without asking (`tool_live_alone`, a warning) or set to
  ask again (`tool_live_asks`, ADR 0098) links to its Rules tab.

  The settings of a plugin changed (`tool_plugin_settings`, the rule of the Autonomy levels among them) says
  what changed and links to its Settings tab.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias AshPostgres.DataLayer.Info
  alias MishkaAutomation.Hub.Rule
  alias MishkaAutomation.{HubClient, HubMcp, ToolChange, Tools}
  alias MishkaAutomation.Settings.Installed
  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(MishkaAutomation.ToolChange)
  @rule_actions ~w(tool_rule_added tool_rule_changed tool_rule_removed tool_rule_restored tool_rule_deleted)a
  @live_actions ~w(tool_live_alone tool_live_asks)a
  @actions ~w(tool_live_alone tool_live_asks tool_policy tool_off tool_on tool_reads_confirmed tool_reads_withdrawn tool_rule_added tool_rule_changed tool_rule_removed tool_rule_restored tool_rule_deleted tool_mcp_opened tool_closed_sites tool_open_limits tool_group_off tool_group_on tool_cards_ended tool_plugin_settings)a

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_tools"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{gettext("Automation tool"), @resource}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences,
    do: [
      {"tool_policy", gettext("A tool's policy was set")},
      {"tool_off", gettext("A tool was turned off")},
      {"tool_on", gettext("A tool was turned on")},
      {"tool_reads_confirmed", gettext("An outside tool was confirmed as only reading")},
      {"tool_reads_withdrawn",
       gettext("The confirmation that an outside tool only reads was taken back")},
      {"tool_rule_added", gettext("A rule of the MCP hub was added")},
      {"tool_rule_removed", gettext("A rule of the MCP hub was taken away")},
      {"tool_rule_changed", gettext("A rule of the MCP hub was changed")},
      {"tool_rule_restored", gettext("A rule of the MCP hub was restored")},
      {"tool_rule_deleted", gettext("An archived rule of the MCP hub was deleted permanently")},
      {"tool_mcp_opened", gettext("An MCP was opened to anyone")},
      {"tool_closed_sites", gettext("The sites closed to MCPs without sign-in were changed")},
      {"tool_open_limits", gettext("The limits of MCPs without sign-in were changed")},
      {"tool_group_off", gettext("A built-in MCP was turned off")},
      {"tool_group_on", gettext("A built-in MCP was turned on")},
      {"tool_cards_ended",
       gettext("Waiting questions of an agent ended with its person's access")},
      {"tool_live_alone", gettext("A key was let to change what is live without asking")},
      {"tool_live_asks", gettext("A key asks again before it changes what is live")},
      {"tool_plugin_settings", gettext("The settings of a plugin were changed")}
    ]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{severity: severity} = read) when severity in [nil, "info", "warn"] do
    resource = "'#{@resource}'"
    table = Info.table(ToolChange)
    mcps = Info.table(HubMcp)
    clients = Info.table(HubClient)

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            ('tool_' || c.kind) AS action,
            c.tool AS source_id,
            c.id::text AS event_id,
            c.site_id::text AS site_id,
            c.by_id::text AS user_id,
            c.at AS inserted_at,
            jsonb_build_object('tool', c.tool, 'from', c.from, 'to', c.to, 'reason', c.reason, 'kind', c.kind,
                               'mcp', m.name, 'mcp_key', m.key, 'key', k.name, 'client_id', k.id::text) AS payload
       FROM (SELECT * FROM #{table}
              WHERE TRUE#{Query.version_site_clause(read.site_id, false)}) c
       LEFT JOIN #{mcps} m ON m.id = c.mcp_id
       LEFT JOIN #{clients} k ON k.id = c.client_id
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["c.tool", "c.reason", "m.name", "k.name"], "('tool_' || c.kind)", Map.get(read, :search_actions, []))}
      ORDER BY c.at DESC
      LIMIT $1)\
    """

    {sql, []}
  end

  def union_branch(_read), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def entry_from_row(row) do
    payload = row["payload"] || %{}
    action = Enum.find(@actions, :tool_policy, &(Atom.to_string(&1) == row["action"]))
    looser? = looser?(action, payload["from"], payload["to"])

    %{
      id: "automation-tool-" <> to_string(row["event_id"]),
      resource_label: resource_label(action),
      action: action,
      severity: (looser? && :warn) || :info,
      tone: nil,
      badge_label: badge(action),
      badge_tone: (looser? && :amber) || :indigo,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: link(action, row["source_id"], payload, row["site_id"]),
      message: message(action, payload)
    }
  end

  defp resource_label(:tool_plugin_settings), do: gettext("Automation plugin")
  defp resource_label(_tool), do: gettext("Automation tool")

  defp link(:tool_plugin_settings, "plugin:" <> id, _payload, _site_id),
    do: MishkaAutomationWeb.Routes.plugin_path(id, "settings")

  defp link(action, _tool, %{"mcp_key" => key}, site_id)
       when action in @rule_actions and is_binary(key),
       do: MishkaAutomationWeb.Routes.hub_mcp_path(key, tab: "rules", site: site_id)

  defp link(action, _tool, %{"client_id" => id}, _site_id)
       when (action in @rule_actions or action in @live_actions) and is_binary(id),
       do: MishkaAutomationWeb.Routes.hub_client_path(id, "rules")

  defp link(action, _tool, _payload, _site_id)
       when action in @rule_actions or action in @live_actions or action == :tool_cards_ended,
       do: MishkaAutomationWeb.Routes.hub_path()

  defp link(action, "mcp:" <> key, _payload, _site_id)
       when action in [:tool_mcp_opened, :tool_group_off, :tool_group_on],
       do: MishkaAutomationWeb.Routes.hub_mcp_path(key)

  defp link(action, _tool, _payload, _site_id)
       when action in [:tool_closed_sites, :tool_open_limits],
       do: MishkaAutomationWeb.Routes.settings_path("hub_open")

  defp link(_action, tool, _payload, site_id),
    do: MishkaAutomationWeb.Routes.tool_path(tool, nil, site_id)

  defp looser?(:tool_on, _from, _to), do: true
  defp looser?(:tool_reads_confirmed, _from, _to), do: true
  defp looser?(:tool_rule_removed, _from, _to), do: true

  defp looser?(:tool_rule_changed, from, to) when is_binary(from) and is_binary(to),
    do: Rule.looser?(from, to)

  defp looser?(:tool_mcp_opened, _from, _to), do: true
  defp looser?(:tool_group_on, _from, _to), do: true
  defp looser?(:tool_live_alone, _from, _to), do: true

  defp looser?(:tool_closed_sites, opened, _closed), do: opened not in [nil, "0"]

  defp looser?(:tool_policy, from, to) when is_binary(from) and is_binary(to),
    do: rank(to) < rank(from)

  defp looser?(_action, _from, _to), do: false

  defp rank("alone"), do: 0
  defp rank("ask"), do: 1
  defp rank(_never), do: 2

  defp badge(:tool_policy), do: gettext("POLICY")
  defp badge(:tool_off), do: gettext("OFF")
  defp badge(:tool_on), do: gettext("ON")
  defp badge(:tool_reads_confirmed), do: gettext("READS")
  defp badge(:tool_reads_withdrawn), do: gettext("READS")
  defp badge(:tool_rule_added), do: gettext("RULE")
  defp badge(:tool_rule_removed), do: gettext("RULE")
  defp badge(:tool_rule_changed), do: gettext("RULE")
  defp badge(:tool_rule_restored), do: gettext("RULE")
  defp badge(:tool_rule_deleted), do: gettext("RULE")
  defp badge(:tool_mcp_opened), do: gettext("OPEN")
  defp badge(:tool_closed_sites), do: gettext("OPEN")
  defp badge(:tool_open_limits), do: gettext("LIMITS")
  defp badge(:tool_group_off), do: gettext("OFF")
  defp badge(:tool_group_on), do: gettext("ON")
  defp badge(:tool_cards_ended), do: gettext("ENDED")
  defp badge(:tool_live_alone), do: gettext("LIVE")
  defp badge(:tool_live_asks), do: gettext("LIVE")
  defp badge(:tool_plugin_settings), do: gettext("SETTINGS")

  defp message(:tool_plugin_settings, payload) do
    plugin = payload["tool"] |> String.replace_prefix("plugin:", "") |> Installed.title()

    gettext("The settings of {$plugin} were changed. {$changes}",
      plugin: plugin,
      changes: payload["reason"] || ""
    )
  end

  defp message(action, payload) do
    what = action |> what(payload) |> placed(action, payload)

    case payload["reason"] do
      reason when is_binary(reason) and reason != "" ->
        what <> " " <> gettext("Why: {$reason}", reason: reason)

      _none ->
        what
    end
  end

  # A rule of one MCP or one key says which, by the name it has now.
  defp placed(what, action, %{"mcp" => name}) when action in @rule_actions and is_binary(name),
    do: what <> " " <> gettext("On the MCP {$name}.", name: name)

  defp placed(what, action, %{"key" => name}) when action in @rule_actions and is_binary(name),
    do: what <> " " <> gettext("On the key {$name}.", name: name)

  defp placed(what, _action, _payload), do: what

  defp what(:tool_policy, payload) do
    gettext("{$tool}: {$from} to {$to}.",
      tool: Tools.name_of(payload["tool"]),
      from: label(payload["from"]),
      to: label(payload["to"])
    )
  end

  defp what(:tool_off, payload) do
    gettext("{$tool} was turned off.", tool: Tools.name_of(payload["tool"]))
  end

  defp what(:tool_on, payload) do
    gettext("{$tool} was turned on.", tool: Tools.name_of(payload["tool"]))
  end

  defp what(:tool_reads_confirmed, payload) do
    gettext("{$tool} was confirmed as only reading.", tool: Tools.name_of(payload["tool"]))
  end

  defp what(:tool_reads_withdrawn, payload) do
    gettext("{$tool} counts as a change again: its confirmation was taken back.",
      tool: Tools.name_of(payload["tool"])
    )
  end

  defp what(:tool_rule_added, payload) do
    gettext("A rule on {$tool} was added: {$cap}.",
      tool: Tools.name_of(payload["tool"]),
      cap: cap(payload["to"])
    )
  end

  defp what(:tool_rule_removed, payload) do
    gettext("A rule on {$tool} was taken away: {$cap}.",
      tool: Tools.name_of(payload["tool"]),
      cap: cap(payload["from"])
    )
  end

  defp what(:tool_rule_changed, payload) do
    gettext("A rule on {$tool} was changed: {$from} to {$to}.",
      tool: Tools.name_of(payload["tool"]),
      from: cap(payload["from"]),
      to: cap(payload["to"])
    )
  end

  defp what(:tool_rule_restored, payload) do
    gettext("A rule on {$tool} was restored: {$cap}.",
      tool: Tools.name_of(payload["tool"]),
      cap: cap(payload["to"])
    )
  end

  defp what(:tool_rule_deleted, payload) do
    gettext("An archived rule on {$tool} was deleted permanently: {$cap}.",
      tool: Tools.name_of(payload["tool"]),
      cap: cap(payload["from"])
    )
  end

  defp what(:tool_mcp_opened, payload) do
    gettext("The MCP {$key} was opened to anyone, with no sign-in.",
      key: String.replace_prefix(payload["tool"] || "", "mcp:", "")
    )
  end

  defp what(:tool_closed_sites, payload) do
    gettext(
      "The sites closed to MCPs without sign-in: {$closed} closed, {$opened} opened again.",
      closed: payload["to"] || "0",
      opened: payload["from"] || "0"
    )
  end

  defp what(:tool_open_limits, _payload) do
    gettext("The limits of the MCPs without sign-in were changed.")
  end

  defp what(:tool_group_off, payload) do
    gettext("The built-in MCP {$key} was turned off.", key: mcp_key(payload))
  end

  defp what(:tool_group_on, payload) do
    gettext("The built-in MCP {$key} was turned on.", key: mcp_key(payload))
  end

  defp what(:tool_cards_ended, payload) do
    gettext(
      "Waiting questions ended: {$count}. The person their agent acted for can no longer use the hub.",
      count: payload["to"] || "0"
    )
  end

  defp what(:tool_live_alone, payload) do
    gettext("The key {$name} may change what is live without asking.", name: key_name(payload))
  end

  defp what(:tool_live_asks, payload) do
    gettext("The key {$name} asks again before it changes what is live.", name: key_name(payload))
  end

  # The name it has now; its calls and its line stay when the key is gone.
  defp key_name(%{"key" => name}) when is_binary(name), do: name
  defp key_name(_gone), do: gettext("that is gone")

  defp mcp_key(payload), do: String.replace_prefix(payload["tool"] || "", "mcp:", "")

  @doc "A rule's cap in words, as the hub card and the rules form say it."
  @spec cap(String.t() | atom() | nil) :: String.t()
  def cap(cap) when cap in ["ask", :ask], do: gettext("Asks first")
  def cap(cap) when cap in ["read_only", :read_only], do: gettext("Read only")
  def cap(cap) when cap in ["person", :person], do: gettext("Only a person")
  def cap(_never), do: gettext("Never")

  defp label(nil), do: gettext("As All sites")
  defp label(policy), do: policy |> String.to_existing_atom() |> Tools.default_label()
end
