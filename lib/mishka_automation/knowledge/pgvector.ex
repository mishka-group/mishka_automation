# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Pgvector do
  @moduledoc """
  The `vector` Postgres extension Knowledge's pieces and vectors need (pgvector), installed by the
  migration `mix ash.codegen` writes from the repo's `installed_extensions/0`.

  Automation declares it in its application env (`postgres_extensions`), and a host's repo adds
  every declared extension with `MishkaCmsCore.Runtime.Handlers.BootHandler.postgres_extensions/2`,
  so the host never names Automation. A Postgres server without the pgvector package stops the
  migration with one sentence and a hint where to get it, before any table is written, instead of
  Postgres's "could not open extension control file".
  """

  use AshPostgres.CustomExtension, name: "vector", latest_version: 1

  @sentence "Mishka Automation Knowledge needs the pgvector extension, and this Postgres server does not have it."
  @hint "Install pgvector 1.0 or newer on the database server (https://github.com/pgvector/pgvector#installation), then run the migration again."

  @doc "The migration lines that install pgvector, or stop with a sentence when the server lacks it."
  @impl true
  @spec install(non_neg_integer()) :: String.t()
  def install(0) do
    sql =
      "DO $$ BEGIN " <>
        "IF NOT EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'vector') THEN " <>
        "RAISE EXCEPTION '#{@sentence}' USING HINT = '#{@hint}'; " <>
        "END IF; " <>
        "CREATE EXTENSION IF NOT EXISTS vector; " <>
        "END $$;"

    "execute(#{inspect(sql)})"
  end

  @doc "Leaves pgvector installed when the migration rolls back: another table may use it."
  @impl true
  @spec uninstall(non_neg_integer()) :: String.t()
  def uninstall(_version), do: "# execute(\"DROP EXTENSION IF EXISTS vector\")"

  @doc "The sentence a server without pgvector stops the install with."
  @spec missing_sentence() :: String.t()
  def missing_sentence, do: @sentence
end
