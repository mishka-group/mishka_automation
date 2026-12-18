# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MixProject do
  use Mix.Project

  @version "0.0.1"
  @source_url "https://github.com/mishka-group/mishka_automation"

  def project do
    [
      app: :mishka_automation,
      name: "Mishka Automation",
      version: @version,
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      compilers: compilers(Mix.env()),
      consolidate_protocols: Mix.env() != :dev,
      aliases: aliases(),
      elixirc_paths: elixirc_paths(Mix.env()),
      description: description(),
      package: package(),
      homepage_url: "https://mishka.tools/cms/extensions/automation",
      source_url: @source_url,
      docs: [
        main: "readme",
        source_ref: "v#{@version}",
        extras: [
          "README.md",
          "docs/testing-plugins.md",
          "docs/hub-plugins.md",
          "documentation/dsls/DSL-MishkaAutomation.Hub.AgentRules.md",
          "docs/when-a-step-runs-twice.md",
          "CHANGELOG.md",
          LICENSE: [title: "License"]
        ],
        source_url: @source_url,
        groups_for_modules: [
          Public: [
            MishkaAutomation,
            MishkaAutomation.Application,
            MishkaAutomation.Plugins,
            MishkaAutomation.Provision,
            MishkaAutomation.Topics,
            MishkaAutomation.Triggers.Events,
            MishkaAutomation.Branch,
            MishkaAutomation.Connection,
            MishkaAutomation.DurableRecord,
            MishkaAutomation.LevelChange,
            MishkaAutomation.Project,
            MishkaAutomation.ProjectMember,
            MishkaAutomation.Run,
            MishkaAutomation.RunEvent,
            MishkaAutomation.RunExport,
            MishkaAutomation.SavedTemplate,
            MishkaAutomation.Signal,
            MishkaAutomation.StepRun,
            MishkaAutomation.StepTypeSwitch,
            MishkaAutomation.Trigger,
            MishkaAutomation.Version,
            MishkaAutomation.Wait,
            MishkaAutomation.Workflow,
            MishkaAutomation.WorkflowDraft,
            MishkaAutomationWeb.Routes,
            MishkaAutomationWeb.SidebarMenu
          ],
          SDK: [
            ~r/^MishkaAutomation\.(StepType|GroupMode|JoinRule|FailureRule|Fallback|StepFamily|CardClass|ConnectionKind|TriggerType|Template|PipeKind)(\.[A-Za-z]+)?$/,
            ~r/^MishkaAutomation\.Workflow\.(Definition|Draft|Edge|GroupRules|Parts|Step|ToDo|Trigger)$/,
            ~r/^MishkaAutomation\.(Schema|Test)(\..+)?$/,
            ~r/^MishkaAutomationWeb\.(Components|Design)(\..+)?$/,
            MishkaAutomation.Events,
            MishkaAutomation.Fragments.Plugin,
            MishkaAutomation.Shapes
          ],
          Internal: ~r/.*/
        ]
      ],
      # `test/support` is compiled in the test env, where `mix ci` runs dialyzer. It calls `Mix`
      # and, from `mix mishka_automation.credence`, Credence; neither is in the default PLT.
      dialyzer: [
        plt_add_apps: [:mix, :ex_unit, :credence],
        ignore_warnings: ".dialyzer_ignore.exs"
      ]
    ]
  end

  # `:ash_signals` finds every listener of each Ash signal once per build and writes its dispatch
  # modules into the project that compiles it, so only the top project may run it: the CMS does,
  # for every extension. This suite, run on its own, is the top project.
  defp compilers(:test), do: [:ash_signals] ++ Mix.compilers()
  defp compilers(_env), do: Mix.compilers()

  defp description do
    "Workflows, durable runs, human decisions, AI agents and an MCP hub for Mishka CMS, as an extension."
  end

  # `lib` and nothing generated: `priv/repo` and `priv/resource_snapshots` are made by
  # `mix ash.codegen` for the standalone test database, with tables this extension does not own, and
  # `config` and `test` exist only to run the suite on its own.
  defp package do
    [
      licenses: ["Apache-2.0"],
      maintainers: ["Shahryar Tavakkoli"],
      files: ~w(lib .formatter.exs mix.exs LICENSE README* CHANGELOG.md),
      links: %{
        "Mishka Automation" => "https://mishka.tools/cms/extensions/automation",
        "GitHub" => @source_url,
        "Sponsor" => "https://github.com/sponsors/mishka-group",
        "Contributors" => "#{@source_url}/graphs/contributors"
      }
    ]
  end

  def cli, do: [preferred_envs: [ci: :test, "mishka_automation.credence": :test]]

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {MishkaAutomation.Application, []},
      # The engine's Oban queues (`MishkaAutomation.Engine`, "Queues"): the housekeeping that keeps
      # time (ticks, wait expiry, alerts, exports, signal delivery, every scheduler job), a run's
      # steps, and the branches of a group, so a slow step only ever slows other steps. The CMS
      # adds every extension's declared queues to its own Oban config
      # (`MishkaCmsCore.Runtime.Handlers.BootHandler.extension_queues/2`), so its AshOban
      # triggers have their queue without the host naming Automation; the host's own entry wins.
      env: [oban_queues: [automation: 10, automation_runs: 10, automation_branches: 10]]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:lua, "~> 1.0 and >= 1.0.2"},
      {:ash_lua, "~> 0.2.3"},
      # Jido asks whether OpenTelemetry is there at every Durable checkpoint; with no module the
      # code server searches every code path each time (87 times per run). The API alone, with no
      # SDK, answers at once and records nothing (ADR 0005).
      {:opentelemetry_api, "~> 1.5 and >= 1.5.1"},
      # The AI and agent line is Jido 3 (ADR 0002). Jido 3 is one package (actions, signals, AI)
      # in beta, so it comes from main at a pinned commit, ahead of the one ash_jido's release/v3
      # names: the engine needs Jido.Durable as it is on main (ADR 0004). A pin moves only in its
      # own commit, after the suite passes. `override` makes this pin the one Mix uses.
      {:jido,
       github: "agentjido/jido", ref: "0436cbafc94057e0a6e94149ac30a3b9b9ca21b4", override: true},
      # Ash resources and actions as Jido actions, for Jido 3. Its Hex 3.0.0-beta.1 pins zoi 0.18.7
      # and cannot sit beside Jido 3, so the release/v3 branch.
      {:ash_jido, github: "agentjido/ash_jido", branch: "release/v3"},
      # CMS actions as tools for agents and MCP, vectors for memory.
      {:ash_ai, "~> 1.5.6"},
      {:ash_authentication_oauth2_server, "~> 0.5.0"},
      # Every resource, action and rule (Ash), its Postgres data layer and its LiveView forms.
      {:ash, "~> 3.42 and >= 3.42.1"},
      {:ash_postgres, "~> 2.16"},
      {:ash_phoenix, "~> 2.3 and >= 2.3.27"},
      {:ash_state_machine, "~> 0.3.1"},
      # The engine's host: it starts, resumes and recovers the pieces of a run (ADR 0004).
      {:oban, "~> 2.24 and >= 2.24.3"},
      {:ash_oban, "~> 0.10.3"},
      # Every struct and map-shaped value, inside a resource or outside it.
      mishka_dep(:guarded_struct, "~> 0.1.12", override: true),
      # A schedule trigger's cron line is checked when the workflow is saved.
      {:crontab, "~> 1.2 and >= 1.2.1"},
      # Step types reach other servers through it (`MishkaAutomation.StepType.Net`).
      {:req, "~> 0.7.5"},
      # Every outside request and every publish is a span a host can watch and a test can wait on.
      {:telemetry, "~> 1.4 and >= 1.4.3"},
      # LiveView tests read the page through it.
      {:lazy_html, "~> 0.1.17", only: :test},
      {:toml, "~> 0.7.0", only: :test},
      # The CMS this extension runs in: `MishkaCmsCore.ExtensionRouter`, the sidebar, the admin
      # LiveView base and the extension provision.
      mishka_dep(:mishka_cms_core, "~> 0.0.9"),
      # Every link, page and setup step is a plugin on one of its events.
      mishka_dep(:mishka_installer, "~> 0.1.19"),
      # Every admin table and form.
      mishka_dep(:mishka_gervaz, "~> 0.0.15"),
      # The slug of a project, for its address.
      mishka_dep(:mishka_slug, "~> 0.0.5"),
      # The workflow builder is a kind of its editor (`MishkaAutomationWeb.Builder.WorkflowKind`).
      # Optional: a host without the builder has no workflow builder, and nothing else changes.
      mishka_dep(:mishka_cms_builder, "~> 0.0.4", optional: true),
      {:igniter, "~> 0.8.6", only: [:dev, :test]},
      {:credo, "~> 1.7 and >= 1.7.19", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.20.0", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1 and >= 2.1.5", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "~> 0.7.1", only: [:dev, :test], runtime: false},
      {:ex_slop, "~> 0.4.5", only: [:dev, :test], runtime: false},
      {:ex_dna, "~> 1.6", only: [:dev, :test], runtime: false},
      # `mix mishka_automation.credence` (test/support/mix/tasks) runs its pattern rules.
      {:credence, "~> 0.8.1", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4 and >= 1.4.9", only: [:dev, :test], runtime: false}
    ]
  end

  # A Mishka package is its sibling checkout `../<name>` when there is one, and its Hex release
  # otherwise. Only a git checkout counts, so the copy Mix fetched into a host's `deps/` never does,
  # and a `hex.*` task (`mix hex.build`, `mix hex.publish`) always takes Hex, as a package must.
  defp mishka_dep(name, requirement, opts \\ []) do
    sibling? =
      File.dir?(Path.expand("../#{name}/.git", __DIR__)) and
        not Enum.any?(System.argv(), &String.starts_with?(&1, "hex."))

    case sibling? do
      true -> {name, [path: "../#{name}"] ++ opts}
      false -> {name, requirement, opts}
    end
  end

  defp aliases do
    [
      # The suite's database is made from the resources it reaches, the core's included
      # (`mix ash.codegen` writes the gitignored migrations; `ash.setup` runs them).
      test: ["ash.setup --quiet", "test"],
      # The DSL of agent rules (`MishkaAutomation.Hub.AgentRules`): its formatter entry and its
      # cheat sheet are written by Spark and checked in `ci`.
      "spark.formatter": "spark.formatter --extensions MishkaAutomation.Hub.AgentRules",
      "spark.cheat_sheets": "spark.cheat_sheets --extensions MishkaAutomation.Hub.AgentRules",
      ci: [
        # First: after `compile` Mix has pruned the code path and the Hex archive's task is gone.
        "hex.audit",
        "compile --warnings-as-errors",
        "format --check-formatted",
        "spark.formatter --check --extensions MishkaAutomation.Hub.AgentRules",
        "spark.cheat_sheets --check --extensions MishkaAutomation.Hub.AgentRules",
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
