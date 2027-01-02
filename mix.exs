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
      usage_rules: usage_rules(),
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
          "usage-rules.md",
          "docs/plugin-in-one-page.md",
          "docs/testing-plugins.md",
          "docs/hub-plugins.md",
          "docs/knowledge-plugins.md",
          "docs/evals-plugins.md",
          "docs/receipts.md",
          "documentation/dsls/DSL-MishkaAutomation.Hub.AgentRules.md",
          "docs/when-a-step-runs-twice.md",
          "CHANGELOG.md",
          LICENSE: [title: "License"]
        ],
        source_url: @source_url,
        groups_for_modules: [
          Public: [
            MishkaAutomation,
            ~r/^MishkaAutomation\.API(\.Card)?$/,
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
          "Knowledge SDK": [
            MishkaAutomation.Knowledge,
            ~r/^MishkaAutomation\.Knowledge\.(Source|Parser|Cleaner|Chunker|Enricher|Embedder|Retriever|Reranker|System|Question|Reader|Tokens|Capture|Eval)$/,
            MishkaAutomation.Knowledge.Chunker.Settings,
            MishkaAutomation.Knowledge.System.Filter,
            MishkaAutomation.Knowledge.Eval.Case,
            ~r/^MishkaAutomation\.Test\.Knowledge[A-Za-z]*$/
          ],
          "Evals SDK": [
            MishkaAutomation.Evals,
            ~r/^MishkaAutomation\.Evals\.(Subject|Source|Grader|Packs?|Report|Gate|Verdict|Example|Example\.Expected|Comparison|Numbers|Sentences)$/
          ],
          "Themes SDK": [MishkaAutomation.Theme, MishkaAutomation.Theme.Part],
          SDK: [
            ~r/^MishkaAutomation\.(StepType|GroupMode|JoinRule|FailureRule|Fallback|StepFamily|CardClass|ConnectionKind|TriggerType|Template|PipeKind|WaitReason)(\.[A-Za-z]+)?$/,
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
      files: ~w(lib .formatter.exs mix.exs LICENSE README* CHANGELOG.md usage-rules.md),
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
      extra_applications: [:logger, :xmerl],
      mod: {MishkaAutomation.Application, []},
      # The engine's Oban queues (`MishkaAutomation.Engine`, "Queues"): the housekeeping that keeps
      # time (ticks, wait expiry, alerts, exports, signal delivery, every scheduler job), a run's
      # steps, and the branches of a group, so a slow step only ever slows other steps. The CMS
      # adds every extension's declared queues to its own Oban config
      # (`MishkaCmsCore.Runtime.Handlers.BootHandler.extension_queues/2`), so its AshOban
      # triggers have their queue without the host naming Automation; the host's own entry wins.
      # `knowledge_index` parses and cuts Knowledge's items (`MishkaAutomation.Knowledge.Index`);
      # `knowledge_capture` runs the sources that capture by themselves, a crawl, a feed or a
      # folder, each a job that fetches (`MishkaAutomation.Knowledge.Sources`);
      # `knowledge_embed` embeds their pieces, one batch of one site a job, and deletes a retired
      # space's vectors (`MishkaAutomation.Knowledge.Embedding`); their schedulers stay on
      # `automation`. Its limit is the write limit. `knowledge_eval` runs Knowledge's eval suites
      # (`MishkaAutomation.Knowledge.Eval`), one job a suite, so a long suite never holds a slot
      # an index or an embedding needs, and the looks of the prompts in shadow.
      # Knowledge's pieces and vectors need pgvector: a host's repo installs what every extension
      # declares here (`MishkaCmsCore.Runtime.Handlers.BootHandler.postgres_extensions/2`).
      # `runner_release` is the version of the runner people download, nil while none is released
      # (`MishkaAutomation.Coding.Machines.Download`).
      env: [
        oban_queues: [
          automation: 10,
          automation_runs: 10,
          automation_branches: 10,
          automation_calls: 50,
          knowledge_index: 5,
          knowledge_capture: 2,
          knowledge_embed: 3,
          knowledge_eval: 2
        ],
        postgres_extensions: [MishkaAutomation.Knowledge.Pgvector],
        runner_release: "0.0.1"
      ]
    ]
  end

  defp deps do
    [
      {:yaml_elixir, "~> 2.13"},
      {:lua, "~> 1.0"},
      {:ash_lua, "~> 0.2.3"},
      {:opentelemetry_api, "~> 1.5"},
      # TODO: drop override after ash_jido allows jido 1173f0cc
      {:jido,
       github: "agentjido/jido", ref: "1173f0cc256ca8b6e49e5640d021c92f23f8c620", override: true},
      {:ash_jido, github: "agentjido/ash_jido", ref: "26078580a101b299ce640c96f6e252112fd161ef"},
      {:ash_ai, "~> 1.5.6"},
      {:ash_authentication, "~> 5.0.0-rc.22"},
      {:ash_authentication_oauth2_server, "~> 0.5.0"},
      {:ash, "~> 3.43"},
      {:ash_postgres, "~> 2.16"},
      {:ash_phoenix, "~> 2.3"},
      {:ash_state_machine, "~> 0.3.1"},
      {:oban, "~> 2.24"},
      {:ash_oban, "~> 0.10.3"},
      mishka_dep(:guarded_struct, "~> 0.1.12", override: true),
      {:crontab, "~> 1.2"},
      {:req, "~> 0.7.5"},
      {:mint_web_socket, "~> 1.0"},
      {:telemetry, "~> 1.4"},
      {:lazy_html, "~> 0.1.17"},
      {:mdex, "~> 0.16"},
      {:mdex_pure, "~> 0.1"},
      {:mdex_native, "~> 0.5", optional: true},
      {:nimble_csv, "~> 1.3"},
      {:toml, "~> 0.7.0"},
      {:jsv, "~> 0.29.1"},
      {:igniter_js, "~> 0.5"},
      mishka_dep(:mishka_cms_core, "~> 0.0.11-alpha.5"),
      mishka_dep(:mishka_installer, "~> 0.1.19"),
      mishka_dep(:mishka_gervaz, "~> 0.0.18-alpha.1"),
      mishka_dep(:mishka_slug, "~> 0.0.5"),
      mishka_dep(:mishka_cms_builder, "~> 0.0.6-alpha.4", optional: true),
      {:igniter, "~> 0.9", optional: true},
      # TODO: drop override after ash_authentication allows bcrypt_elixir ~> 4.0
      {:bcrypt_elixir, "~> 4.0", override: true},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.20.0", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "~> 0.7.1", only: [:dev, :test], runtime: false},
      {:ex_slop, "~> 0.4.5", only: [:dev, :test], runtime: false},
      {:ex_dna, "~> 1.6", only: [:dev, :test], runtime: false},
      {:credence, "~> 0.8.1", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:usage_rules, "~> 1.3", only: [:dev]}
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

  # `mix usage_rules.sync` writes, between its markers, a link to the usage rules of every
  # dependency that ships them, so an agent reads how a library is meant to be used before using it.
  defp usage_rules do
    [
      file: "docs/agents/usage-rules.md",
      usage_rules: [
        {~r/.*/, link: :markdown}
      ]
    ]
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
