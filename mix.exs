# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/mishka-group/mishka_automation"

  def project do
    [
      app: :mishka_automation,
      name: "Mishka Automation",
      version: @version,
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      elixirc_paths: elixirc_paths(Mix.env()),
      source_url: @source_url,
      # `test/support` is compiled in the test env, where `mix ci` runs dialyzer. It calls `Mix`
      # and, from `mix mishka_automation.credence`, Credence; neither is in the default PLT.
      dialyzer: [
        plt_add_apps: [:mix, :ex_unit, :credence],
        ignore_warnings: ".dialyzer_ignore.exs"
      ]
    ]
  end

  def cli, do: [preferred_envs: [ci: :test, "mishka_automation.credence": :test]]

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {MishkaAutomation.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:lazy_html, "~> 0.1", only: [:test]},
      # The CMS this extension runs in: `MishkaCmsCore.ExtensionRouter`, the sidebar, the admin
      # LiveView base and the extension provision.
      mishka_dep(:mishka_cms_core, "~> 0.0.7"),
      # Every link, page and setup step is a plugin on one of its events.
      mishka_dep(:mishka_installer, "~> 0.1.18"),
      # Every admin table and form.
      mishka_dep(:mishka_gervaz, "~> 0.0.13"),
      {:igniter, "~> 0.8", only: [:dev, :test]},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.19", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "~> 0.7", only: [:dev, :test], runtime: false},
      {:ex_slop, "~> 0.4", only: [:dev, :test], runtime: false},
      {:ex_dna, "~> 1.5", only: [:dev, :test], runtime: false},
      # `mix mishka_automation.credence` (test/support/mix/tasks) runs its pattern rules.
      {:credence, "~> 0.8.1", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  # A Mishka package is its sibling checkout `../<name>` when there is one, and its Hex release
  # otherwise. Only a git checkout counts, so the copy Mix fetched into a host's `deps/` never does,
  # and a `hex.*` task (`mix hex.build`, `mix hex.publish`) always takes Hex, as a package must.
  defp mishka_dep(name, requirement) do
    sibling? =
      File.dir?(Path.expand("../#{name}/.git", __DIR__)) and
        not Enum.any?(System.argv(), &String.starts_with?(&1, "hex."))

    case sibling? do
      true -> {name, path: "../#{name}"}
      false -> {name, requirement}
    end
  end

  defp aliases do
    [
      # The suite's database is made from the resources it reaches, the core's included
      # (`mix ash.codegen` writes the gitignored migrations; `ash.setup` runs them).
      test: ["ash.setup --quiet", "test"],
      ci: [
        # First: after `compile` Mix has pruned the code path and the Hex archive's task is gone.
        "hex.audit",
        "compile --warnings-as-errors",
        "format --check-formatted",
        "credo --strict",
        "mishka_automation.credence",
        "sobelow --config",
        "deps.audit",
        "deps.unlock --check-unused",
        "dialyzer",
        "ex_dna --max-clones 0",
        "test --warnings-as-errors"
      ]
    ]
  end

  defp elixirc_paths(:test), do: elixirc_paths(:dev) ++ ["test/support"]
  defp elixirc_paths(_), do: ["lib"]
end
