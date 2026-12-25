# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

import Config

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  config :mishka_automation, MishkaAutomation.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10")
end

# The suite's values that differ from one machine or run to the next. `config/test.exs` holds the
# rest: a value there that changes compiles the whole project again.
if config_env() == :test do
  partition = System.get_env("MIX_TEST_PARTITION")

  config :mishka_automation, MishkaAutomation.Repo,
    username: System.get_env("POSTGRES_USER", "postgres"),
    password: System.get_env("POSTGRES_PASSWORD", "postgres"),
    hostname: System.get_env("POSTGRES_HOST", "localhost"),
    # a cluster of its own for the `:scale` test (docs/knowledge.md, "Scale")
    port: "POSTGRES_PORT" |> System.get_env("5432") |> String.to_integer(),
    database: "mishka_automation_test#{partition}",
    # A run that records real answers waits for a real provider (`mix mishka_automation.ai.record`).
    ownership_timeout:
      if(System.get_env("MISHKA_AI_RECORD") == "1", do: :infinity, else: 120_000),
    # A test that commits its rows (`Sandbox.mode(Repo, :auto)`) gives each process that queries a
    # connection of its own until the process ends: engine/queue_isolation_test.exs holds 10 before
    # its last jobs start, so the pool has at least 20, also on a machine with few cores. The scale
    # benchmark sets more: it runs twenty engine jobs at once, each with Jido's writes.
    pool_size:
      "AUTOMATION_POOL"
      |> System.get_env("#{max(System.schedulers_online() * 2, 20)}")
      |> String.to_integer()

  # The media library writes a site's files into a folder of the suite's own, which goes when the
  # suite ends (`test/test_helper.exs`), never into this repository's `priv/static/uploads`.
  config :mishka_cms_core,
    media_static_dir: Path.join(System.tmp_dir!(), "mishka_automation_test#{partition}")

  # Each partition has its own folder, so two suites run side by side in one checkout.
  config :mishka_installer, MishkaInstaller.MnesiaRepo,
    mnesia_dir: Path.expand("../.mnesia/test#{partition}", __DIR__)
end
