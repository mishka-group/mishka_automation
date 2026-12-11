# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity.TriggerChanges do
  @moduledoc """
  A webhook trigger given a new secret, in the core's activity log
  (`MishkaAutomation.TriggerChange`), one more branch of the log's query
  (`MishkaCmsCore.Activity.Behaviours.UnionSource`), registered on `activity:sources`.

  Each entry is filed under `MishkaAutomation.TriggerChange`, read by whoever holds the workflows
  area, a site's admin their own site's and a master every site's. It names the trigger ("A signed
  webhook: a new secret was made. The old address and signature stopped.") and links to its
  workflow's Triggers tab. It is a warning: every caller of the old address must be told.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(MishkaAutomation.TriggerChange)

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_triggers"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{gettext("Automation trigger"), @resource}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences, do: [{"trigger_secret_replaced", gettext("A webhook got a new secret")}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{severity: severity} = read) when severity in [nil, "warn"] do
    resource = "'#{@resource}'"
    table = AshPostgres.DataLayer.Info.table(MishkaAutomation.TriggerChange)

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            ('trigger_' || c.kind) AS action,
            c.workflow_id::text AS source_id,
            c.id::text AS event_id,
            c.site_id::text AS site_id,
            c.by_id::text AS user_id,
            c.at AS inserted_at,
            jsonb_build_object('title', c.title, 'trigger_id', c.trigger_id) AS payload
       FROM (SELECT * FROM #{table}
              WHERE TRUE#{Query.version_site_clause(read.site_id, false)}) c
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["c.title"], "('trigger_' || c.kind)", Map.get(read, :search_actions, []))}
      ORDER BY c.at DESC
      LIMIT $1)\
    """

    {sql, []}
  end

  def union_branch(_read), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def entry_from_row(row) do
    payload = row["payload"] || %{}

    %{
      id: "automation-trigger-" <> to_string(row["event_id"]),
      resource_label: gettext("Automation trigger"),
      action: :trigger_secret_replaced,
      severity: :warn,
      tone: nil,
      badge_label: gettext("SECRET"),
      badge_tone: :amber,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: MishkaAutomationWeb.Routes.workflow_path(row["source_id"], "triggers"),
      message:
        gettext(
          "%{title}: a new secret was made. The old address and signature stopped.",
          title: payload["title"]
        )
    }
  end
end
