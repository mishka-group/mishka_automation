# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity.PublishedAnyway do
  @moduledoc """
  A version that went live though its examples said no (`MishkaAutomation.Evals.Publish`, #332), in the
  core's activity log, one more branch of the log's query
  (`MishkaCmsCore.Activity.Behaviours.UnionSource`), registered on `activity:sources`.

  Each entry is filed under `MishkaAutomation.Version`, read by whoever may read workflows, a site's
  admin their own site's and a master every site's. It says who gave which reason and names the first
  examples that got worse (`Titles, version 3 went live anyway: "The rule is old" Got worse: Post 1,
  Post 7.`), and links to the workflow's versions. It is a warning.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(MishkaAutomation.Version)

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_published_anyway"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{gettext("Automation version"), @resource}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences, do: [{"version_published_anyway", gettext("A version went live anyway")}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{severity: severity} = read) when severity in [nil, "warn"] do
    resource = "'#{@resource}'"
    versions = AshPostgres.DataLayer.Info.table(MishkaAutomation.Version)
    workflows = AshPostgres.DataLayer.Info.table(MishkaAutomation.Workflow)

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            'version_published_anyway' AS action,
            v.workflow_id::text AS source_id,
            v.id::text AS event_id,
            v.site_id::text AS site_id,
            v.published_by_id::text AS user_id,
            v.published_at AS inserted_at,
            jsonb_build_object('workflow', w.name, 'number', v.number,
              'reason', v.evals->>'anyway', 'worst', v.evals->'worst') AS payload
       FROM (SELECT * FROM #{versions}
              WHERE evals->>'anyway' IS NOT NULL#{Query.version_site_clause(read.site_id, false)}) v
       JOIN #{workflows} w ON w.id = v.workflow_id
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["w.name", "v.evals->>'anyway'"], "'version_published_anyway'", Map.get(read, :search_actions, []))}
      ORDER BY v.published_at DESC
      LIMIT $1)\
    """

    {sql, []}
  end

  def union_branch(_read), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def entry_from_row(row) do
    payload = row["payload"] || %{}

    %{
      id: "automation-version-" <> to_string(row["event_id"]),
      resource_label: gettext("Automation version"),
      action: :version_published_anyway,
      severity: :warn,
      tone: nil,
      badge_label: gettext("ANYWAY"),
      badge_tone: :amber,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: MishkaAutomationWeb.Routes.workflow_path(row["source_id"], "versions"),
      message: Enum.join([said(payload) | worse(payload["worst"])], " ")
    }
  end

  defp said(payload),
    do:
      gettext("{$workflow}, version {$number} went live anyway: \"{$reason}\"",
        workflow: payload["workflow"],
        number: payload["number"],
        reason: payload["reason"]
      )

  defp worse([_first | _rest] = worst),
    do: [gettext("Got worse: {$names}.", names: Enum.map_join(worst, ", ", & &1["name"]))]

  defp worse(_none), do: []
end
