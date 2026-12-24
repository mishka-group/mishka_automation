# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Activity.ThemeImports do
  @moduledoc """
  A theme published on a site or taken back (`MishkaAutomation.ThemeImport`, #215) in the core's
  activity log, one more branch of the log's query
  (`MishkaCmsCore.Activity.Behaviours.UnionSource`), registered on `activity:sources`.

  One line for the whole import beside the line each row it wrote has of its own: "Published a theme
  from Shop: 12 new, 3 changed.", and a second one when it was undone. It is read by whoever holds
  an area a theme writes (`MishkaAutomation.ThemeImport.areas/0`), a site's admin their own site's
  and a master every site's.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaAutomation.ThemeImport
  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(ThemeImport)

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_themes"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{gettext("Theme import"), @resource}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences,
    do: [
      {"theme_published", gettext("A theme was published")},
      {"theme_undone", gettext("A theme was taken back")}
    ]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{severity: severity} = read) when severity in [nil, "info"] do
    resource = "'#{@resource}'"
    table = AshPostgres.DataLayer.Info.table(ThemeImport)

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            e.kind AS action,
            t.id::text AS source_id,
            (e.kind || '-' || t.id) AS event_id,
            t.site_id::text AS site_id,
            e.by_id::text AS user_id,
            e.at AS inserted_at,
            jsonb_build_object('from', t.from,
              'new', (SELECT count(*) FROM unnest(t.items) i WHERE i->>'change' = 'create'),
              'changed', (SELECT count(*) FROM unnest(t.items) i WHERE i->>'change' = 'update'))
              AS payload
       FROM (SELECT * FROM #{table}
              WHERE TRUE#{Query.version_site_clause(read.site_id, false)}) t
      CROSS JOIN LATERAL (VALUES ('theme_published', t.published_at, t.published_by_id),
                                 ('theme_undone', t.undone_at, t.undone_by_id)) e(kind, at, by_id)
      WHERE e.at IS NOT NULL#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["t.from"], "e.kind", Map.get(read, :search_actions, []))}
      ORDER BY e.at DESC
      LIMIT $1)\
    """

    {sql, []}
  end

  def union_branch(_read), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def entry_from_row(row) do
    payload = row["payload"] || %{}
    undone? = row["action"] == "theme_undone"

    %{
      id: "automation-" <> to_string(row["event_id"]),
      resource_label: gettext("Theme import"),
      action: if(undone?, do: :theme_undone, else: :theme_published),
      severity: :info,
      tone: nil,
      badge_label: if(undone?, do: gettext("UNDONE"), else: gettext("PUBLISHED")),
      badge_tone: if(undone?, do: :amber, else: :indigo),
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      link: nil,
      message: message(undone?, payload)
    }
  end

  defp message(undone?, payload) do
    words = [
      site: payload["from"] || "?",
      new: payload["new"] || 0,
      changed: payload["changed"] || 0
    ]

    case undone? do
      true ->
        gettext(
          "Took a theme from {$site} back: {$new} removed again, {$changed} as before.",
          words
        )

      false ->
        gettext("Published a theme from {$site}: {$new} new, {$changed} changed.", words)
    end
  end
end
