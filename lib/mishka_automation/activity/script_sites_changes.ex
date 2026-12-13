# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity.ScriptSitesChanges do
  @moduledoc """
  A master's change of the sites that may write a script language
  (`MishkaAutomation.ScriptSitesChange`, #127) in the core's activity log, one more branch of the
  log's query (`MishkaCmsCore.Activity.Behaviours.UnionSource`), registered on
  `activity:sources`.

  Each entry is filed under `MishkaAutomation.ScriptSitesChange`, read by a master who holds the
  settings area: the list is one for every site, so a site's admin, and a master reading one
  site, read none. It names the language and the list before and after ("Elixir: 3 sites may
  write it (was 2). Put on: News, Shop. Taken off: Blog.") and links to Settings, Script
  languages.
  """

  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaAutomation.Activity.Helpers, as: Lines
  alias MishkaAutomation.ScriptLanguages
  alias MishkaCmsCore.Activity.{Helpers, Query}

  @resource to_string(MishkaAutomation.ScriptSitesChange)

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "automation_scripts"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{gettext("Automation script languages"), @resource}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences,
    do: [{"script_sites", gettext("The sites that may write a script language were changed")}]

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{site_id: nil, severity: severity} = read) when severity in [nil, "info"] do
    resource = "'#{@resource}'"
    table = AshPostgres.DataLayer.Info.table(MishkaAutomation.ScriptSitesChange)

    sql = """
    (SELECT '#{id()}' AS source, #{resource} AS resource,
            'script_sites' AS action,
            NULL::text AS source_id,
            c.id::text AS event_id,
            NULL::text AS site_id,
            c.by_id::text AS user_id,
            c.at AS inserted_at,
            jsonb_build_object('language', c.language, 'from', c.from, 'to', c.to,
                               'added', #{Lines.site_names_sql("c.added")},
                               'removed', #{Lines.site_names_sql("c.removed")}) AS payload
       FROM #{table} c
      WHERE TRUE#{Query.resource_clause(resource)}#{Query.shown_clause(resource, read.shown)}#{Query.search_clause(["c.language"], "'script_sites'", Map.get(read, :search_actions, []))}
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
      id: "automation-scripts-" <> to_string(row["event_id"]),
      resource_label: gettext("Automation script languages"),
      action: :script_sites,
      severity: :info,
      tone: nil,
      badge_label: gettext("SITES"),
      badge_tone: :indigo,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: nil,
      site_id: nil,
      user_id: row["user_id"],
      link: MishkaAutomationWeb.Routes.settings_path("scripts"),
      message: message(payload)
    }
  end

  defp message(payload) do
    head =
      gettext(
        ".input {$count :number}\n.match $count\none {{{$language}: one site may write it (was {$from}).}}\n* {{{$language}: {$count} sites may write it (was {$from}).}}",
        language: ScriptLanguages.label(payload["language"]),
        from: payload["from"] || 0,
        count: payload["to"] || 0
      )

    Enum.join([head | Lines.sites_words(payload)], " ")
  end
end
