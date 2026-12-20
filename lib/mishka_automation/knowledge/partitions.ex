# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Partitions do
  @moduledoc """
  The hash partitions by `site_id` of Knowledge's large tables (`MishkaAutomation.KnowledgePiece`,
  `MishkaAutomation.KnowledgeVector`): the SQL of the `custom_statements :partitions` entry each
  resource declares under `create_table_options "PARTITION BY HASH (site_id)"`, so
  `mix ash.codegen` writes the partitions after the table (`docs/agents/ash.md`, "Knowledge's
  tables"). One count for both, so a site's piece and its vectors sit in partitions of one number.
  """

  @count 8

  @doc "How many partitions each table has."
  @spec count() :: pos_integer()
  def count, do: @count

  @doc "The statement that makes the partitions of `table`, each `<table>_p<n>`."
  @spec up(String.t()) :: String.t()
  def up(table) do
    """
    DO $$ BEGIN
      FOR i IN 0..#{@count - 1} LOOP
        EXECUTE format('CREATE TABLE IF NOT EXISTS %I PARTITION OF #{table} FOR VALUES WITH (MODULUS #{@count}, REMAINDER %s)', '#{table}_p' || i, i);
      END LOOP;
    END $$;
    """
  end

  @doc "The statement that drops the partitions of `table`."
  @spec down(String.t()) :: String.t()
  def down(table) do
    """
    DO $$ BEGIN
      FOR i IN 0..#{@count - 1} LOOP
        EXECUTE format('DROP TABLE IF EXISTS %I', '#{table}_p' || i);
      END LOOP;
    END $$;
    """
  end
end
