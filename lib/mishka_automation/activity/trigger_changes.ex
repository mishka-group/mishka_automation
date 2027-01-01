# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity.TriggerChanges do
  @moduledoc """
  A webhook trigger given a new secret and a workflow whose settings a person changed, in the core's
  activity log (`MishkaAutomation.TriggerChange`), one more branch of the log's query
  (`MishkaCmsCore.Activity.Behaviours.UnionSource`), registered on `activity:sources`.

  Whoever holds the workflows area reads them, a site's admin their own site's and a master every site's:

    * A new secret, filed under `MishkaAutomation.TriggerChange`, names the trigger ("A signed webhook: a
      new secret was made. The old address and signature stopped.") and links to its workflow's Triggers
      tab. It is a warning: every caller of the old address must be told.
    * Changed settings, filed under `MishkaAutomation.Workflow`, name the workflow and what changed
      ("Weekly digest: its settings were changed: Name, Owner.") and link to its Settings tab.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaAutomation.Workflow.Page.SettingsForm
  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(MishkaAutomation.TriggerChange)
  @workflow to_string(MishkaAutomation.Workflow)

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_triggers"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources,
    do: [
      {gettext("Automation trigger"), @resource},
      {gettext("Automation workflow"), @workflow}
    ]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences,
    do: [
      {"trigger_secret_replaced", gettext("A webhook got a new secret")},
      {"trigger_trusted", gettext("A webhook is trusted")},
      {"trigger_untrusted", gettext("A webhook is not trusted any more")},
      {"trigger_limits_changed", gettext("A trigger's limits were changed")},
      {"workflow_settings_changed", gettext("A workflow's settings were changed")}
    ]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{severity: severity} = read) when severity in [nil, "info", "warn"] do
    resource = "(CASE c.kind WHEN 'settings_changed' THEN '#{@workflow}' ELSE '#{@resource}' END)"

    action =
      "(CASE c.kind WHEN 'settings_changed' THEN 'workflow_settings_changed' ELSE 'trigger_' || c.kind END)"

    table = AshPostgres.DataLayer.Info.table(MishkaAutomation.TriggerChange)

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            #{action} AS action,
            c.workflow_id::text AS source_id,
            c.id::text AS event_id,
            c.site_id::text AS site_id,
            c.by_id::text AS user_id,
            c.at AS inserted_at,
            jsonb_build_object('title', c.title, 'trigger_id', c.trigger_id, 'fields', c.fields) AS payload
       FROM (SELECT * FROM #{table}
              WHERE TRUE#{kind_clause(severity)}#{Query.version_site_clause(read.site_id, false)}) c
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["c.title"], action, Map.get(read, :search_actions, []))}
      ORDER BY c.at DESC
      LIMIT $1)\
    """

    {sql, []}
  end

  def union_branch(_read), do: nil

  defp kind_clause("info"), do: " AND kind IN ('settings_changed', 'untrusted', 'limits_changed')"
  defp kind_clause("warn"), do: " AND kind IN ('secret_replaced', 'trusted')"
  defp kind_clause(nil), do: ""

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def entry_from_row(%{"action" => "workflow_settings_changed"} = row) do
    payload = row["payload"] || %{}

    %{
      id: "automation-trigger-" <> to_string(row["event_id"]),
      resource_label: gettext("Automation workflow"),
      action: :workflow_settings_changed,
      severity: :info,
      tone: nil,
      badge_label: gettext("SETTINGS"),
      badge_tone: :indigo,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: MishkaAutomationWeb.Routes.workflow_path(row["source_id"], "settings"),
      message:
        gettext("{$title}: its settings were changed: {$fields}.",
          title: payload["title"],
          fields: (payload["fields"] || []) |> SettingsForm.labels() |> Enum.join(", ")
        )
    }
  end

  def entry_from_row(row) do
    title = (row["payload"] || %{})["title"]

    row["action"]
    |> turned(title)
    |> Map.merge(%{
      id: "automation-trigger-" <> to_string(row["event_id"]),
      resource_label: gettext("Automation trigger"),
      tone: nil,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: MishkaAutomationWeb.Routes.workflow_path(row["source_id"], "triggers")
    })
  end

  defp turned("trigger_trusted", title),
    do: %{
      action: :trigger_trusted,
      severity: :warn,
      badge_label: gettext("TRUST"),
      badge_tone: :amber,
      message: gettext("{$title}: what it sends counts as the site's own words.", title: title)
    }

  defp turned("trigger_untrusted", title),
    do: %{
      action: :trigger_untrusted,
      severity: :info,
      badge_label: gettext("TRUST"),
      badge_tone: :indigo,
      message: gettext("{$title}: the site does not trust it any more.", title: title)
    }

  defp turned("trigger_limits_changed", title),
    do: %{
      action: :trigger_limits_changed,
      severity: :info,
      badge_label: gettext("LIMITS"),
      badge_tone: :indigo,
      message:
        gettext("{$title}: how much somebody outside the site may start through it was changed.",
          title: title
        )
    }

  defp turned(_secret_replaced, title),
    do: %{
      action: :trigger_secret_replaced,
      severity: :warn,
      badge_label: gettext("SECRET"),
      badge_tone: :amber,
      message:
        gettext(
          "{$title}: a new secret was made. The old address and signature stopped.",
          title: title
        )
    }
end
