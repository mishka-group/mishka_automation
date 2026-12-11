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
  has no site). It names the tool, the change and why ("blog:blog_post:publish: Asks first to On
  its own. Why: the editors review every post") and links to the tool's page. Loosening the tool
  is a warning, a stricter change information.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(MishkaAutomation.ToolChange)
  @actions ~w(tool_policy tool_off tool_on)a

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_tools"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{gettext("Automation tool"), @resource}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences,
    do: [
      {"tool_policy", gettext("A tool's policy was set")},
      {"tool_off", gettext("A tool was turned off")},
      {"tool_on", gettext("A tool was turned on")}
    ]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{severity: severity} = read) when severity in [nil, "info", "warn"] do
    resource = "'#{@resource}'"
    table = AshPostgres.DataLayer.Info.table(MishkaAutomation.ToolChange)

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            ('tool_' || c.kind) AS action,
            c.tool AS source_id,
            c.id::text AS event_id,
            c.site_id::text AS site_id,
            c.by_id::text AS user_id,
            c.at AS inserted_at,
            jsonb_build_object('tool', c.tool, 'from', c.from, 'to', c.to, 'reason', c.reason, 'kind', c.kind) AS payload
       FROM (SELECT * FROM #{table}
              WHERE TRUE#{Query.version_site_clause(read.site_id, false)}) c
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["c.tool", "c.reason"], "('tool_' || c.kind)", Map.get(read, :search_actions, []))}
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
      resource_label: gettext("Automation tool"),
      action: action,
      severity: (looser? && :warn) || :info,
      tone: nil,
      badge_label: badge(action),
      badge_tone: (looser? && :amber) || :indigo,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: MishkaAutomationWeb.Routes.tool_path(row["source_id"]),
      message: message(action, payload)
    }
  end

  defp looser?(:tool_on, _from, _to), do: true

  defp looser?(:tool_policy, from, to) when is_binary(from) and is_binary(to),
    do: rank(to) < rank(from)

  defp looser?(_action, _from, _to), do: false

  defp rank("alone"), do: 0
  defp rank("ask"), do: 1
  defp rank(_never), do: 2

  defp badge(:tool_policy), do: gettext("POLICY")
  defp badge(:tool_off), do: gettext("OFF")
  defp badge(:tool_on), do: gettext("ON")

  defp message(action, payload) do
    what =
      case action do
        :tool_policy ->
          gettext("%{tool}: %{from} to %{to}.",
            tool: payload["tool"],
            from: label(payload["from"]),
            to: label(payload["to"])
          )

        :tool_off ->
          gettext("%{tool} was turned off.", tool: payload["tool"])

        :tool_on ->
          gettext("%{tool} was turned on.", tool: payload["tool"])
      end

    case payload["reason"] do
      reason when is_binary(reason) and reason != "" ->
        what <> " " <> gettext("Why: %{reason}", reason: reason)

      _none ->
        what
    end
  end

  defp label(nil), do: gettext("As All sites")
  defp label(policy), do: policy |> String.to_existing_atom() |> Tools.default_label()
end
