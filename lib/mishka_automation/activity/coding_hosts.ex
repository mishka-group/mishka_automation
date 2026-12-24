# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity.CodingHosts do
  @moduledoc """
  A host put on the list a coding agents' box may reach, or taken off it
  (`MishkaAutomation.CodingHostChange`, #24), in the core's activity log, one more branch of the
  log's query (`MishkaCmsCore.Activity.Behaviours.UnionSource`), registered on `activity:sources`.

  Each entry is filed under `MishkaAutomation.CodingHostChange`: a site's admin reads their own
  site's, a master every site's (a change on All sites has no site). It says why ("registry.npmjs.org
  may be reached from the box. Why: the builder installs JavaScript packages") and links to the page
  Coding agents. A host more is a warning, a host less information.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias AshPostgres.DataLayer.Info
  alias MishkaAutomation.CodingHostChange
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(CodingHostChange)

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_coding_hosts"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{gettext("Network of the coding agents"), @resource}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences,
    do: [
      {"coding_host_allowed", gettext("The coding agents' box may reach one more host")},
      {"coding_host_refused", gettext("A host was taken off the coding agents' list")}
    ]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{severity: severity} = read) when severity in [nil, "info", "warn"] do
    resource = "'#{@resource}'"
    action = "(CASE WHEN c.allowed THEN 'coding_host_allowed' ELSE 'coding_host_refused' END)"

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            #{action} AS action,
            c.host AS source_id,
            c.id::text AS event_id,
            c.site_id::text AS site_id,
            c.by_id::text AS user_id,
            c.at AS inserted_at,
            jsonb_build_object('host', c.host, 'why', c.why) AS payload
       FROM (SELECT * FROM #{Info.table(CodingHostChange)}
              WHERE TRUE#{Query.version_site_clause(read.site_id, false)}) c
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["c.host", "c.why"], action, Map.get(read, :search_actions, []))}
      ORDER BY c.at DESC
      LIMIT $1)\
    """

    {sql, []}
  end

  def union_branch(_read), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def entry_from_row(row) do
    payload = row["payload"] || %{}
    allowed? = row["action"] == "coding_host_allowed"

    %{
      id: "automation-coding-host-" <> to_string(row["event_id"]),
      resource_label: gettext("Network of the coding agents"),
      action: if(allowed?, do: :coding_host_allowed, else: :coding_host_refused),
      severity: if(allowed?, do: :warn, else: :info),
      tone: nil,
      badge_label: gettext("NETWORK"),
      badge_tone: if(allowed?, do: :amber, else: :indigo),
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: Routes.agents_path(),
      message: message(allowed?, payload)
    }
  end

  defp message(true, payload) do
    gettext("{$host} may be reached from the box. Why: {$reason}",
      host: payload["host"],
      reason: payload["why"]
    )
  end

  defp message(false, payload),
    do: gettext("{$host} is refused from the box.", host: payload["host"])
end
