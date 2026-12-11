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
end
