# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Activity.Helpers do
  @moduledoc """
  What the activity sources that keep a change of a sites list share
  (`MishkaAutomation.Activity.MemoryActions`, `MishkaAutomation.Activity.ScriptSitesChanges`):
  the SQL that names the sites put on or taken off, and the sentences that say them.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc """
  The SQL of the names of the sites whose ids the uuid array `column` holds, sorted, as a JSON
  array, null when it holds none: one value of a branch's `jsonb_build_object` payload.
  """
  @spec site_names_sql(String.t()) :: String.t()
  def site_names_sql(column) do
    sites = AshPostgres.DataLayer.Info.table(MishkaCmsCore.Runtime.Site)
    "(SELECT jsonb_agg(s.name ORDER BY s.name) FROM #{sites} s WHERE s.id = ANY(#{column}))"
  end

  @doc """
  The sentences of the sites a list change put on (`payload["added"]`) and took off
  (`payload["removed"]`), each list of names as `site_names_sql/1` reads it; none for an empty one.
  """
  @spec sites_words(map()) :: [String.t()]
  def sites_words(payload) do
    [
      {payload["added"], &gettext("Put on: %{sites}.", sites: &1)},
      {payload["removed"], &gettext("Taken off: %{sites}.", sites: &1)}
    ]
    |> Enum.flat_map(fn
      {[_ | _] = names, words} -> [words.(Enum.join(names, ", "))]
      {_none, _words} -> []
    end)
  end
end
