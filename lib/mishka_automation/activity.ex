# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity do
  @moduledoc """
  Runs in the core's activity log (#16): a run's start and its end, read from its journal
  (`MishkaAutomation.RunEvent`, the lines `kinds/0` names), as one more branch of the log's query
  (`MishkaCmsCore.Activity.Behaviours.UnionSource`), registered on `activity:sources`.

  Each entry is filed under `MishkaAutomation.Run`, so whoever may read runs or workflows sees it
  (`admin:dashboard:automation:*`), a site's admin only their own site's and a master every site's.
  It reads as the run's number, its workflow and the journal's own sentence ("Nightly digest, run
  #12: Run started by Ada, by hand") and links to the run's page (`MishkaAutomationWeb.Routes.run_path/1`).
  A failed run is an error, a stopped one a warning, a start and a finish information.

  An open log is told when one of these lines is committed (`written/1`, by
  `MishkaAutomation.Resources.Notifiers.TellActivity`,
  `MishkaCmsCore.Activity.Behaviours.UnionSource.changed/1`), so it reads its first page again.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(MishkaAutomation.Run)
  @kinds ~w(run_started run_finished run_failed run_cancelled)
  @actions ~w(run_started run_finished run_failed run_cancelled)a

  @doc "The journal kinds that are entries of the activity log."
  @spec kinds() :: [String.t()]
  def kinds, do: @kinds

  @doc """
  Tells every open activity log of `line`'s site that it has a new entry, when `line` (a
  `MishkaAutomation.RunEvent` just written) is one of `kinds/0`; anything else is left alone.
  """
  @spec written(map()) :: :ok
  def written(%{kind: kind, site_id: site_id}) when kind in @kinds,
    do: UnionSource.changed(site_id)

  def written(_line), do: :ok

  @impl UnionSource
  def id, do: "automation"

  @impl UnionSource
  def resources, do: [{gettext("Automation run"), @resource}]

  @impl UnionSource
  def sentences,
    do: [
      {"run_started", gettext("Run started")},
      {"run_finished", gettext("Run finished")},
      {"run_failed", gettext("The run stopped")},
      {"run_cancelled", gettext("The run was stopped")}
    ]

  @impl UnionSource
  def union_branch(%{severity: severity} = read) do
    case kinds(severity) do
      [] -> nil
      kinds -> {branch(read, kinds), []}
    end
  end

  defp kinds(nil), do: @kinds
  defp kinds("info"), do: ["run_started", "run_finished"]
  defp kinds("warn"), do: ["run_cancelled"]
  defp kinds("error"), do: ["run_failed"]
  defp kinds(_skipped), do: []

  defp branch(read, kinds) do
    resource = "'#{@resource}'"
    listed = Enum.map_join(kinds, ", ", &"'#{&1}'")

    """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            e.kind AS action,
            e.run_id::text AS source_id,
            e.seq::text AS event_id,
            e.site_id::text AS site_id,
            (CASE e.kind WHEN 'run_started' THEN r.started_by_id WHEN 'run_cancelled' THEN r.stopped_by_id END)::text AS user_id,
            e.at AS inserted_at,
            jsonb_build_object('line', e.message, 'number', r.number, 'workflow', w.name) AS payload
       FROM (SELECT seq, site_id, run_id, kind, message, at
               FROM #{table(MishkaAutomation.RunEvent)}
              WHERE kind IN (#{listed})#{Query.version_site_clause(read.site_id, false)}) e
       JOIN #{table(MishkaAutomation.Run)} r ON r.id = e.run_id
       JOIN #{table(MishkaAutomation.Workflow)} w ON w.id = r.workflow_id
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["w.name", "e.message", "r.number::text"], "e.kind", Map.get(read, :search_actions, []))}
      ORDER BY e.at DESC
      LIMIT $1)\
    """
  end

  defp table(resource), do: AshPostgres.DataLayer.Info.table(resource)

  @impl UnionSource
  def entry_from_row(row) do
    payload = row["payload"] || %{}
    action = Enum.find(@actions, :run_started, &(Atom.to_string(&1) == row["action"]))
    {badge, tone} = badge(action)

    %{
      id: "automation-" <> to_string(row["event_id"]),
      resource_label: gettext("Automation run"),
      action: action,
      severity: severity(action),
      tone: nil,
      badge_label: badge,
      badge_tone: tone,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: MishkaAutomationWeb.Routes.run_path(row["source_id"]),
      message:
        gettext("{$workflow}, run \#{$number}: {$line}",
          workflow: payload["workflow"],
          number: payload["number"],
          line: payload["line"]
        )
    }
  end

  defp severity(:run_failed), do: :error
  defp severity(:run_cancelled), do: :warn
  defp severity(_started_or_finished), do: :info

  defp badge(:run_started), do: {gettext("STARTED"), :indigo}
  defp badge(:run_finished), do: {gettext("FINISHED"), :emerald}
  defp badge(:run_failed), do: {gettext("FAILED"), :rose}
  defp badge(:run_cancelled), do: {gettext("STOPPED"), :amber}
end
