# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.MixProject do
  use Mix.Project

  @version "0.3.0"

  def project do
    [
      app: :mishka_runner,
      version: @version,
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      releases: releases()
    ]
  end

  def application, do: [extra_applications: [:logger, :crypto]]

  def cli, do: [preferred_envs: [ci: :test]]

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      {:req, "~> 0.7"},
      {:plug, "~> 1.21", only: [:dev, :test]},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false}
    ]
  end

  defp releases do
    [
      mishka_runner: [
        include_executables_for: [:unix],
        steps: [:assemble, &put_command/1]
      ]
    ]
  end

  # `bin/mishka-runner pair …` instead of `bin/mishka_runner eval "…"`.
  defp put_command(release) do
    to = Path.join([release.path, "bin", "mishka-runner"])
    File.cp!("rel/mishka-runner.sh", to)
    File.chmod!(to, 0o755)
    release
  end

  defp aliases do
    [
      ci: [
        "deps.unlock --check-unused",
        "deps.audit",
        "format --check-formatted",
        "compile --warnings-as-errors",
        "credo --strict --config-file .credo.exs",
        "test --warnings-as-errors"
      ]
    ]
  end
end
