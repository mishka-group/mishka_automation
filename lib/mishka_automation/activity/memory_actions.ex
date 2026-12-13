# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity.MemoryActions do
  @moduledoc """
  A press of a memory-run control (`MishkaAutomation.MemoryAction`, #142) in the core's activity
  log, one more branch of the log's query (`MishkaCmsCore.Activity.Behaviours.UnionSource`),
  registered on `activity:sources`.

  Each entry is filed under `MishkaAutomation.MemoryAction`, read by whoever holds the workflows
  or the settings area, a site's admin their own site's and a master every site's. It says what
  was pressed and why ("Paused memory runs of Orders. Why: the shop is down", "Stopped 37 memory
  runs on this site", "Server a@host stopped taking memory runs") and links to the workflow, or to
  the Control room for a site or a server. A master's change for every site, each server's cap or
  the sites that may run workflows in memory, says the value before and after ("Each server holds
  at most 20 memory runs at once (was the app's ceiling).", "3 sites may run workflows in memory
  (was 2). Put on: News, Shop. Taken off: Blog.") and links to Settings, Memory runs. A cancel and
  a stopped server are warnings, the rest information. A server's press and a change for every
  site have no site, so only a master reads them.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaAutomation.Activity.Helpers, as: Lines
  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(MishkaAutomation.MemoryAction)
  @kinds ~w(memory_paused memory_durable memory_on memory_cap memory_limits memory_cancelled memory_closed memory_opened memory_node_cap memory_sites)a

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_memory"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{gettext("Automation memory runs"), @resource}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences,
    do: [
      {"memory_paused", gettext("Memory runs were paused")},
      {"memory_durable", gettext("Memory runs were moved to durable")},
      {"memory_on", gettext("Memory runs were turned on again")},
      {"memory_cap", gettext("A workflow's memory cap was changed")},
      {"memory_limits", gettext("A workflow's memory limits were changed")},
      {"memory_cancelled", gettext("Memory runs in flight were stopped")},
      {"memory_closed", gettext("A server stopped taking memory runs")},
      {"memory_opened", gettext("A server takes memory runs again")},
      {"memory_node_cap", gettext("Each server's memory cap was changed")},
      {"memory_sites", gettext("The sites that may run workflows in memory were changed")}
    ]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{severity: severity} = read) when severity in [nil, "info", "warn"] do
    resource = "'#{@resource}'"
    table = AshPostgres.DataLayer.Info.table(MishkaAutomation.MemoryAction)
    workflows = AshPostgres.DataLayer.Info.table(MishkaAutomation.Workflow)

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            ('memory_' || a.kind) AS action,
            a.workflow_id::text AS source_id,
            a.id::text AS event_id,
            a.site_id::text AS site_id,
            a.by_id::text AS user_id,
            a.at AS inserted_at,
            jsonb_build_object('scope', a.scope, 'workflow', w.name, 'from', a.from, 'to', a.to,
                               'count', a.count, 'reason', a.reason, 'node', a.node,
                               'added', #{Lines.site_names_sql("a.added")},
                               'removed', #{Lines.site_names_sql("a.removed")}) AS payload
       FROM (SELECT * FROM #{table}
              WHERE TRUE#{Query.version_site_clause(read.site_id, false)}) a
       LEFT JOIN #{workflows} w ON w.id = a.workflow_id
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["w.name", "a.reason"], "('memory_' || a.kind)", Map.get(read, :search_actions, []))}
      ORDER BY a.at DESC
      LIMIT $1)\
    """

    {sql, []}
  end

  def union_branch(_read), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def entry_from_row(row) do
    payload = row["payload"] || %{}
    action = Enum.find(@kinds, :memory_on, &(Atom.to_string(&1) == row["action"]))
    warn? = action in [:memory_cancelled, :memory_closed]

    %{
      id: "automation-memory-" <> to_string(row["event_id"]),
      resource_label: gettext("Automation memory runs"),
      action: action,
      severity: (warn? && :warn) || :info,
      tone: nil,
      badge_label: badge(action),
      badge_tone: (warn? && :amber) || :indigo,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: link(action, row["source_id"]),
      message: message(action, payload)
    }
  end

  defp link(action, _none) when action in [:memory_node_cap, :memory_sites],
    do: MishkaAutomationWeb.Routes.settings_path("memory")

  defp link(_action, nil), do: MishkaAutomationWeb.Routes.control_path()
  defp link(_action, workflow_id), do: MishkaAutomationWeb.Routes.workflow_path(workflow_id)

  defp badge(:memory_paused), do: gettext("PAUSED")
  defp badge(:memory_durable), do: gettext("DURABLE")
  defp badge(:memory_on), do: gettext("ON")
  defp badge(:memory_cap), do: gettext("CAP")
  defp badge(:memory_limits), do: gettext("LIMITS")
  defp badge(:memory_cancelled), do: gettext("STOPPED")
  defp badge(:memory_closed), do: gettext("SERVER STOPPED")
  defp badge(:memory_opened), do: gettext("SERVER ON")
  defp badge(:memory_node_cap), do: gettext("SERVER CAP")
  defp badge(:memory_sites), do: gettext("SITES")

  defp message(action, payload) do
    what = what(action, payload["scope"], payload)

    case payload["reason"] do
      reason when is_binary(reason) and reason != "" ->
        what <> " " <> gettext("Why: {$reason}", reason: reason)

      _none ->
        what
    end
  end

  defp what(:memory_paused, "site", _payload), do: gettext("Paused memory runs on this site.")

  defp what(:memory_paused, _workflow, payload),
    do: gettext("Paused memory runs of {$workflow}.", workflow: payload["workflow"])

  defp what(:memory_durable, "site", _payload),
    do: gettext("Moved this site's memory runs to durable runs.")

  defp what(:memory_durable, _workflow, payload),
    do: gettext("Moved {$workflow} to durable runs.", workflow: payload["workflow"])

  defp what(:memory_on, "site", _payload), do: gettext("Memory runs on this site are on again.")

  defp what(:memory_on, _workflow, payload),
    do: gettext("Memory runs of {$workflow} are on again.", workflow: payload["workflow"])

  defp what(:memory_cap, _workflow, payload) do
    gettext("{$workflow} runs at most {$to} at once in memory (was {$from}).",
      workflow: payload["workflow"],
      to: payload["to"] || gettext("the site's"),
      from: payload["from"] || gettext("the site's")
    )
  end

  defp what(:memory_limits, _workflow, payload) do
    gettext(
      "Changed the memory limits of {$workflow}: {$limits}. They hold from its next publish.",
      workflow: payload["workflow"],
      limits: limits_words(payload["to"])
    )
  end

  defp what(:memory_node_cap, _global, payload) do
    gettext("Each server holds at most {$to} memory runs at once (was {$from}).",
      to: payload["to"] || gettext("the app's ceiling"),
      from: payload["from"] || gettext("the app's ceiling")
    )
  end

  defp what(:memory_sites, _global, payload) do
    head =
      gettext(
        ".input {$count :number}\n.match $count\none {{One site may run workflows in memory (was {$from}).}}\n* {{{$count} sites may run workflows in memory (was {$from}).}}",
        from: payload["from"] || 0,
        count: String.to_integer(payload["to"] || "0")
      )

    Enum.join([head | Lines.sites_words(payload)], " ")
  end

  defp what(:memory_closed, _node, payload),
    do: gettext("Server {$node} stopped taking memory runs.", node: payload["node"])

  defp what(:memory_opened, _node, payload),
    do: gettext("Server {$node} takes memory runs again.", node: payload["node"])

  defp what(:memory_cancelled, "node", %{"count" => count} = payload) when is_integer(count),
    do:
      gettext("Stopped {$count} memory runs on server {$node}.",
        count: count,
        node: payload["node"]
      )

  defp what(:memory_cancelled, "node", payload),
    do: gettext("Stopped the memory runs in flight on server {$node}.", node: payload["node"])

  defp what(:memory_cancelled, "site", payload),
    do: gettext("Stopped {$count} memory runs on this site.", count: payload["count"] || 0)

  defp what(:memory_cancelled, _workflow, payload),
    do:
      gettext("Stopped {$count} memory runs of {$workflow}.",
        count: payload["count"] || 0,
        workflow: payload["workflow"]
      )

  # `on_full,keep_failures,sample_every,input` (`MemoryControlled.limits_text/1`) in words.
  defp limits_words(text) when is_binary(text) do
    case String.split(text, ",") do
      [on_full, keep, every, input] ->
        Enum.join(
          [
            full_words(on_full),
            keep_words(keep, input),
            gettext("writes one run in {$every}", every: every)
          ],
          "; "
        )

      _other ->
        text
    end
  end

  defp limits_words(_none), do: gettext("the defaults")

  defp full_words("spill"), do: gettext("when full, a start runs durable")
  defp full_words(_reject), do: gettext("when full, a start is refused")

  defp keep_words(keep, "input"),
    do: gettext("keeps its last {$count} failures with their input", count: keep)

  defp keep_words(keep, _no_input),
    do: gettext("keeps its last {$count} failures", count: keep)
end
