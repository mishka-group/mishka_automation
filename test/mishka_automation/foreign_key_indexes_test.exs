# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ForeignKeyIndexesTest do
  @moduledoc """
  Every foreign key of Automation's tables has an index that leads with its columns, so a delete
  of the row it points at (a run trimmed by retention, a user or a site removed) finds the rows
  to delete or nilify through the index instead of reading the whole table. An index of a
  multitenant resource leads with `site_id` unless it says `all_tenants?: true`, so such an
  index does not count for a key on another column.
  """
  use MishkaAutomation.Test.Case, async: true

  @unindexed """
  SELECT c.conrelid::regclass::text, c.conname
  FROM pg_constraint c
  WHERE c.contype = 'f'
    AND c.conrelid::regclass::text LIKE 'mishka_automation_%'
    AND NOT EXISTS (
      SELECT 1
      FROM pg_index i
      WHERE i.indrelid = c.conrelid
        AND (string_to_array(i.indkey::text, ' ')::int2[])[1:array_length(c.conkey, 1)] = c.conkey
    )
  ORDER BY 1, 2
  """

  test "every foreign key has an index that leads with its columns" do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    assert repo.query!(@unindexed).rows == []
  end

  test "the month's numbers of Trust and budgets read through their partial indexes" do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    %{rows: rows} =
      repo.query!(
        "SELECT indexname, indexdef FROM pg_indexes WHERE indexname = ANY($1) ORDER BY 1",
        [
          [
            "mishka_automation_step_runs_blocked_by_index",
            "mishka_automation_step_runs_level_gate_index",
            "mishka_automation_waits_decision_index"
          ]
        ]
      )

    assert [
             ["mishka_automation_step_runs_blocked_by_index", blocked],
             ["mishka_automation_step_runs_level_gate_index", gate],
             ["mishka_automation_waits_decision_index", decision]
           ] = rows

    assert blocked =~ "(site_id, blocked_by, inserted_at) WHERE (blocked_by IS NOT NULL)"
    assert gate =~ "(site_id, inserted_at) WHERE (level_gate IS NOT NULL)"
    assert decision =~ "(site_id, inserted_at) WHERE (kind = 'decision'::text)"
  end
end
