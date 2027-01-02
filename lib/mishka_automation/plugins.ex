# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins do
  @moduledoc """
  Every kind of plugin another extension may add (step types, group rules, step families, pipe
  kinds, connection kinds, trigger types, templates, card classes, risk classes, reasons to wait,
  script languages), each a contract found the same way: the core's modules first, then every module a
  plugin hands back on the kind's mishka_installer event. A module that does not use the kind's
  contract is dropped, and when two have one key the first one wins. Nothing is cached, so turning
  a plugin off removes its modules at once. While mishka_installer recompiles a plugin its event
  answers the data it was handed, so the core's modules never vanish for that moment.

  | Kind | Event | Behaviour | Core keys |
  |---|---|---|---|
  | `:step_types` | `"automation:step_types"` | `MishkaAutomation.StepType` | `http`, `health_check`, `delay`, `condition`, `approval`, `question`, `fan_out`, `for_each`, `join`, `caught`, `recover`, `signal`, `script.lua`, `flow.log`, `flow.answer`, `cms.notify` |
  | `:group_modes` | `"automation:group_modes"` | `MishkaAutomation.GroupMode` | `in_order`, `together`, `for_each` |
  | `:join_rules` | `"automation:join_rules"` | `MishkaAutomation.JoinRule` | `all`, `count`, `approvals`, `script` |
  | `:failure_rules` | `"automation:failure_rules"` | `MishkaAutomation.FailureRule` | `fail`, `continue` |
  | `:fallbacks` | `"automation:fallbacks"` | `MishkaAutomation.Fallback` | `pipe`, `carry_on`, `fail`, `ask` |
  | `:step_families` | `"automation:step_families"` | `MishkaAutomation.StepFamily` | `triggers`, `ai`, `logic`, `actions`, `messages`, `people` |
  | `:card_classes` | `"automation:card_classes"` | `MishkaAutomation.CardClass` | `ask`, `risk`, `out`, `pub`, `approval`, `level`, `alert` |
  | `:connection_kinds` | `"automation:connection_kinds"` | `MishkaAutomation.ConnectionKind` | `api_key`, `bearer`, `basic`, `webhook_secret` |
  | `:trigger_types` | `"automation:trigger_types"` | `MishkaAutomation.TriggerType` | `manual`, `schedule`, `webhook`, `event`, `signal` |
  | `:templates` | `"automation:templates"` | `MishkaAutomation.Template` | `MishkaAutomation.Template.Core.templates/0` |
  | `:pipe_kinds` | `"automation:pipe_kinds"` | `MishkaAutomation.PipeKind` | `always`, `condition`, `success`, `failure`, `loop`, `script_loop`, `meet`, `split` |
  | `:pipe_colours` | `"automation:pipe_colours"` | `MishkaAutomation.PipeColour` | `plain`, `ok`, `no`, `blue`, `purple`, `teal`, `pink`, `loop` |
  | `:risk_classes` | `"automation:risk_classes"` | `MishkaAutomation.RiskClass` | `sign_in`, `payments`, `migrations`, `production`, `delete` |
  | `:wait_reasons` | `"automation:wait_reasons"` | `MishkaAutomation.WaitReason` | `tool`, `connection`, `answer`, `workflow` |
  | `:script_languages` | `"automation:script_languages"` | `MishkaAutomation.ScriptLanguage` | `lua` |
  | `:knowledge_sources` | `"knowledge:sources"` | `MishkaAutomation.Knowledge.Source` | the capturing `text`, `link`, `file`, `chat_message`; an extension links its records or adds a capturing source (a plain map in `maps` for a package that must not depend on Automation) |
  | `:knowledge_parsers` | `"knowledge:parsers"` | `MishkaAutomation.Knowledge.Parser` | `text`, `markdown`, `html`, `csv`, `pdf`; the AI part adds `recording` |
  | `:knowledge_cleaners` | `"knowledge:cleaners"` | `MishkaAutomation.Knowledge.Cleaner` | `broken`, `frame_words`, `every_page`, `licence` |
  | `:knowledge_chunkers` | `"knowledge:chunkers"` | `MishkaAutomation.Knowledge.Chunker` | `structure`, `fixed` |
  | `:knowledge_enrichers` | `"knowledge:enrichers"` | `MishkaAutomation.Knowledge.Enricher` | `lead_summary`, `language`, `private_shapes` |
  | `:knowledge_retrievers` | `"knowledge:retrievers"` | `MishkaAutomation.Knowledge.Retriever` | `words`, `meaning` |
  | `:knowledge_embedders` | `"knowledge:embedders"` | `MishkaAutomation.Knowledge.Embedder` | `req_llm` |
  | `:knowledge_rerankers` | `"knowledge:rerankers"` | `MishkaAutomation.Knowledge.Reranker` | `req_llm` (off until a site picks a model) |
  | `:eval_subjects` | `"automation:eval:subjects"` | `MishkaAutomation.Evals.Subject` | `knowledge.search` |
  | `:eval_sources` | `"automation:eval:sources"` | `MishkaAutomation.Evals.Source` | `knowledge.shipped`, `automation.shipped`, `workflow.runs`, `workflow.answers`, `workflow.repairs`, `judge.marked` |
  | `:checks` | `"automation:checks"` | `MishkaAutomation.Evals.Grader` | `knowledge.found_within`, `cms.receipt`, `text.links`, `text.spelling`, `text.alt_text`, `text.secrets`, the `rule.*` ones |
  | `:check_packs` | `"automation:checks:packs"` | `MishkaAutomation.Evals.Pack` | `content`, `cms`, `elixir`, `js` |
  | `:eval_cleaners` | `"automation:eval:clean"` | `MishkaAutomation.Evals.Cleaner` | `eval.keys`, `eval.emails`, `eval.profiles`, `eval.numbers`, `eval.phones`, `eval.names` |
    | `:eval_reports` | `"automation:eval:reports"` | `MishkaAutomation.Evals.Report` | `range`, `comparison`, `publish`, `knowledge.ranks` |
  | `:eval_gates` | `"automation:eval:gates"` | `MishkaAutomation.Evals.Gate` | `knowledge.space`, `publish.must_pass`, `publish.proven_drop`, `publish.checked`, `publish.looks_worse`, `model.safe` |
    | `:proofreaders` | `"automation:eval:proofreaders"` | `MishkaAutomation.Evals.Proofreader` | `en` |
  | `:theme_parts` | `"automation:theme_parts"` | `MishkaAutomation.Theme.Part` | `stylesheets`, `js_hooks`, `components`, `layouts`, `error_pages`, `head_code`, `redirects`, `translations`, `pages` |
  | `:memory_systems` | `"automation:memory"` | `MishkaAutomation.Knowledge.System` | `built_in` (Postgres) |
  | `:model_providers` | `"automation:models"` | `MishkaAutomation.AI.Provider` | `anthropic`, `openai`, `google`, `local`, `openai_compatible` |
  | `:model_jobs` | `"automation:model_jobs"` | `MishkaAutomation.AI.Job` | `default`, `fast_cheap`, `writing`, `hardest`, `judge`, `assistant`, `what_changed`, `lesson_writer` |
  | `:platforms` | `"automation:channel:platforms"` | `MishkaAutomation.Channels.Platform` | none: a chat platform is always an extension's or a folder's own |
  | `:coding_agents` | `"automation:coding:agents"` | `MishkaAutomation.Coding.Agent` | `claude_code`, `codex`, `opencode` |
  | `:coding_boxes` | `"automation:coding:boxes"` | `MishkaAutomation.Coding.Box` | `container`, `gvisor`, `microvm` |
  | `:coding_checks` | `"automation:coding:checks"` | `MishkaAutomation.Coding.Check` | `format`, `compile`, `test`, `credo`, `sobelow`, `dialyzer`, the `js.*` ones |
  | `:coding_hosts` | `"automation:coding:hosts"` | `MishkaAutomation.Coding.Host` | `github` |
  | `:ai_conformance` | `"automation:ai:conformance"` | `MishkaAutomation.AI.Conformance.Check` | `text`, `usage`, `session_header`, `stream`, `typed_output`, `tool_call`, `thinking`, `prompt_cache`, `tool_search`, `refusal` |

  A plugin is handed the list, the core modules first, and answers the one to use: it adds its
  own, replaces a core one with a module of the same key, or drops one:

      defmodule MyExtension.AutomationJoinRules do
        use MishkaInstaller.Event.Hook, event: "automation:join_rules", initial: %{priority: 50}

        @impl true
        def call(%{modules: modules} = data) do
          new_modules =
            modules
            |> Enum.reject(&(MishkaAutomation.Plugins.key(&1) == "count"))
            |> Kernel.++([MyExtension.JoinRule.Majority])

          {:reply, %{data | modules: new_modules}}
        end
      end

  A pipe kind may also bring its own tone and colours, its own menu and History words, the role
  of a pipe back and the outcomes its Pipe tab offers (`MishkaAutomation.PipeKind`); the Builder
  reads them from the kind and never asks for a core kind by its key.

  An extension's key starts with its own name and a dot (`"my_extension.majority"`). Every kind is
  a contract (`GuardedStruct.Contract`): a module of it is `use Kind, key: ..., label: ...`, its
  values checked when it compiles, and `info/0` returns them with `key`, `label` and `summary`
  (translated) and `settings` (the guarded_struct module of its own options, or nil), so a page
  draws its choice and its form from `infos/1` alone.

  Another extension reads them through the domain: `MishkaAutomation.plugins/1`,
  `MishkaAutomation.plugin/2` and `MishkaAutomation.plugin_infos/1`. A plugin is tested with
  Automation's test kit (`MishkaAutomation.Test.Case`, `docs/testing-plugins.md`).

  The events' names are `MishkaAutomation.Events`'s (`event/1` reads them from there). A plugin is
  a module of one of these kinds; the extension's own `use MishkaInstaller.Event.Hook` modules
  (its pages' parts, settings, seed and builder entries) are hooks (`MishkaAutomation.Hooks.*`).
  """

  alias MishkaAutomation.AI.{Auth, Conformance, Job, Provider}

  alias MishkaAutomation.AI.Hooks.{
    Asks,
    AssistantMends,
    AssistantTab,
    Audit,
    BudgetGate,
    BudgetStart,
    CardClasses,
    Drafter,
    EvalChecks,
    EvalSources,
    EvalSubjects,
    KeyCheck,
    KnowledgeEnrichers,
    KnowledgeParsers,
    Library,
    ProviderTest,
    RunPage,
    Skills,
    StepTypes,
    Templates,
    ToDo
  }

  alias MishkaAutomation.Channels.Platform
  alias MishkaAutomation.Coding.{Agent, Box, Checks, Host}
  alias MishkaAutomation.Coding.Hosts.GitHub
  alias MishkaAutomation.Evals.{Check, Clean, Gate, Grader, Pack, Proofreader, Report, Subject}
  alias MishkaAutomation.Evals.Source.{Answers, Repairs, Runs}

  alias MishkaAutomation.{CardClass, ConnectionKind, Events, FailureRule, Fallback, GroupMode}

  alias MishkaAutomation.{
    JoinRule,
    PipeColour,
    PipeKind,
    RiskClass,
    StepFamily,
    StepType,
    Template
  }

  alias MishkaAutomation.Knowledge.{
    Chunker,
    Cleaner,
    Embedder,
    Enricher,
    Eval,
    Parser,
    Reranker,
    Retriever
  }

  alias MishkaAutomation.Knowledge.Source
  alias MishkaAutomation.Knowledge.System, as: MemorySystem
  alias MishkaAutomation.{ScriptLanguage, TriggerType, WaitReason}
  alias MishkaAutomation.Theme.Parts

  @kinds %{
    step_types: %{
      event: Events.step_types(),
      behaviour: StepType,
      core: [
        StepType.Http,
        StepType.HealthCheck,
        StepType.Delay,
        StepType.Condition,
        StepType.Approval,
        StepType.Question,
        StepType.FanOut,
        StepType.ForEach,
        StepType.Join,
        StepType.Caught,
        StepType.Recover,
        StepType.Signal,
        StepType.Script,
        StepType.Log,
        StepType.Answer,
        StepType.Subflow,
        StepType.Notify,
        StepType.Transform,
        StepType.SendEmail,
        StepType.SendMessage,
        StepType.ToolCall,
        GitHub.PullRequest,
        GitHub.OpenWork,
        GitHub.Issue,
        GitHub.NewIssue,
        GitHub.HeldIssues,
        GitHub.PullNews,
        GitHub.FlakyTests
      ]
    },
    group_modes: %{
      event: Events.group_modes(),
      behaviour: GroupMode,
      core: [GroupMode.InOrder, GroupMode.Together, GroupMode.ForEach]
    },
    join_rules: %{
      event: Events.join_rules(),
      behaviour: JoinRule,
      core: [JoinRule.All, JoinRule.Count, JoinRule.Approvals, JoinRule.Script]
    },
    failure_rules: %{
      event: Events.failure_rules(),
      behaviour: FailureRule,
      core: [FailureRule.Fail, FailureRule.Continue]
    },
    fallbacks: %{
      event: Events.fallbacks(),
      behaviour: Fallback,
      core: [Fallback.Pipe, Fallback.CarryOn, Fallback.Fail, Fallback.Ask]
    },
    step_families: %{
      event: Events.step_families(),
      behaviour: StepFamily,
      core: [
        StepFamily.Triggers,
        StepFamily.Ai,
        StepFamily.Logic,
        StepFamily.Actions,
        StepFamily.Messages,
        StepFamily.People
      ]
    },
    card_classes: %{
      event: Events.card_classes(),
      behaviour: CardClass,
      core: [
        CardClass.Ask,
        CardClass.Risk,
        CardClass.Pub,
        CardClass.Out,
        CardClass.Approval,
        CardClass.Level,
        CardClass.Alert,
        CardClass.Hub,
        CardClass.Share,
        CardClass.Extension,
        CardClass.Cap
      ]
    },
    connection_kinds: %{
      event: Events.connection_kinds(),
      behaviour: ConnectionKind,
      core: [
        ConnectionKind.ApiKey,
        ConnectionKind.Bearer,
        ConnectionKind.Basic,
        ConnectionKind.WebhookSecret,
        GitHub.Token
      ]
    },
    trigger_types: %{
      event: Events.trigger_types(),
      behaviour: TriggerType,
      core: [
        TriggerType.Manual,
        TriggerType.Schedule,
        TriggerType.Webhook,
        TriggerType.Event,
        TriggerType.Signal
      ]
    },
    templates: %{
      event: Events.templates(),
      behaviour: Template,
      core: Template.Core.templates()
    },
    pipe_kinds: %{
      event: Events.pipe_kinds(),
      behaviour: PipeKind,
      core: [
        PipeKind.Always,
        PipeKind.Condition,
        PipeKind.Success,
        PipeKind.Failure,
        PipeKind.Loop,
        PipeKind.ScriptLoop,
        PipeKind.Meet,
        PipeKind.Split
      ]
    },
    pipe_colours: %{
      event: Events.pipe_colours(),
      behaviour: PipeColour,
      core: [
        PipeColour.Grey,
        PipeColour.Green,
        PipeColour.Red,
        PipeColour.Blue,
        PipeColour.Purple,
        PipeColour.Teal,
        PipeColour.Pink,
        PipeColour.Amber
      ]
    },
    risk_classes: %{
      event: Events.risk_classes(),
      behaviour: RiskClass,
      core: [
        RiskClass.SignIn,
        RiskClass.Payments,
        RiskClass.Migrations,
        RiskClass.Production,
        RiskClass.Delete
      ]
    },
    wait_reasons: %{
      event: Events.wait_reasons(),
      behaviour: WaitReason,
      core: [WaitReason.Tool, WaitReason.Connection, WaitReason.Answer, WaitReason.Workflow]
    },
    script_languages: %{
      event: Events.script_languages(),
      behaviour: ScriptLanguage,
      core: [ScriptLanguage.Lua]
    },
    knowledge_sources: %{
      event: Events.knowledge_sources(),
      behaviour: Source,
      core: [
        Source.Text,
        Source.Link,
        Source.File,
        Source.ChatMessage,
        Source.Crawl,
        Source.Feed,
        Source.Folder
      ]
    },
    knowledge_parsers: %{
      event: Events.knowledge_parsers(),
      behaviour: Parser,
      core: [Parser.Text, Parser.Markdown, Parser.Html, Parser.Csv, Parser.Pdf]
    },
    knowledge_cleaners: %{
      event: Events.knowledge_cleaners(),
      behaviour: Cleaner,
      core: [Cleaner.Broken, Cleaner.FrameWords, Cleaner.EveryPage, Cleaner.Licence]
    },
    knowledge_chunkers: %{
      event: Events.knowledge_chunkers(),
      behaviour: Chunker,
      core: [Chunker.Structure, Chunker.Fixed]
    },
    knowledge_enrichers: %{
      event: Events.knowledge_enrichers(),
      behaviour: Enricher,
      core: [Enricher.LeadSummary, Enricher.Language, Enricher.PrivateShapes]
    },
    knowledge_retrievers: %{
      event: Events.knowledge_retrievers(),
      behaviour: Retriever,
      core: [Retriever.Words, Retriever.Meaning]
    },
    knowledge_embedders: %{
      event: Events.knowledge_embedders(),
      behaviour: Embedder,
      core: [Embedder.ReqLlm]
    },
    knowledge_rerankers: %{
      event: Events.knowledge_rerankers(),
      behaviour: Reranker,
      core: [Reranker.ReqLlm]
    },
    eval_subjects: %{
      event: Events.eval_subjects(),
      behaviour: Subject,
      core: [Eval.Subject, MishkaAutomation.Coding.Eval.Subject]
    },
    eval_sources: %{
      event: Events.eval_sources(),
      behaviour: MishkaAutomation.Evals.Source,
      core: [Eval.Source, Runs, Answers, Repairs]
    },
    eval_cleaners: %{
      event: Events.eval_clean(),
      behaviour: MishkaAutomation.Evals.Cleaner,
      core: [Clean.Keys, Clean.Emails, Clean.Profiles, Clean.Numbers, Clean.Phones, Clean.Names]
    },
    checks: %{
      event: Events.checks(),
      behaviour: Grader,
      core: [
        Eval.FoundWithin,
        Check.Value,
        Check.Holds,
        Check.HoldsNone,
        Check.OneOf,
        Check.Length,
        Check.Shape,
        Check.AnswerShape,
        Check.Called,
        Check.Accepts,
        Check.Links,
        Check.Spelling,
        Check.AltText,
        Check.Secrets,
        Check.Used,
        Check.Held,
        Check.OwnSite,
        Check.InCaps,
        MishkaAutomation.Receipts.Check,
        MishkaAutomation.Coding.Eval.Solved,
        MishkaAutomation.Coding.Eval.OnlyIn
      ]
    },
    check_packs: %{
      event: Events.check_packs(),
      behaviour: Pack,
      core: [
        Pack.Content,
        Pack.Cms,
        MishkaAutomation.Coding.Pack.Elixir,
        MishkaAutomation.Coding.Pack.Js
      ]
    },
    eval_reports: %{
      event: Events.eval_reports(),
      behaviour: Report,
      core: [Report.Range, Report.Comparison, Report.Publish, Eval.Ranks]
    },
    proofreaders: %{
      event: Events.proofreaders(),
      behaviour: Proofreader,
      core: [Proofreader.English]
    },
    eval_gates: %{
      event: Events.eval_gates(),
      behaviour: Gate,
      core: [
        Eval.SpaceGate,
        Gate.MustPass,
        Gate.ProvenDrop,
        Gate.Checked,
        Gate.LooksWorse,
        Gate.SafeModel
      ]
    },
    theme_parts: %{
      event: Events.theme_parts(),
      behaviour: MishkaAutomation.Theme.Part,
      core: [
        Parts.Stylesheets,
        Parts.JsHooks,
        Parts.Components,
        Parts.Layouts,
        Parts.ErrorPages,
        Parts.HeadCode,
        Parts.Redirects,
        Parts.Translations,
        Parts.Pages
      ]
    },
    memory_systems: %{
      event: Events.memory_systems(),
      behaviour: MemorySystem,
      core: [MemorySystem.Postgres]
    },
    model_providers: %{
      event: Events.models(),
      behaviour: Provider,
      core: [
        Provider.Anthropic,
        Provider.OpenAi,
        Provider.Google,
        Provider.Local,
        Provider.OpenAiCompatible
      ]
    },
    model_jobs: %{
      event: Events.model_jobs(),
      behaviour: Job,
      core: [
        Job.Default,
        Job.FastCheap,
        Job.Writing,
        Job.Hardest,
        Job.Judge,
        Job.Assistant,
        Job.WhatChanged,
        Job.LessonWriter
      ]
    },
    ai_conformance: %{
      event: Events.ai_conformance(),
      behaviour: Conformance.Check,
      core: [
        Conformance.Text,
        Conformance.Usage,
        Conformance.SessionHeader,
        Conformance.Stream,
        Conformance.TypedOutput,
        Conformance.ToolCall,
        Conformance.Thinking,
        Conformance.PromptCache,
        Conformance.ToolSearch,
        Conformance.Refusal
      ]
    },
    platforms: %{
      event: Events.channel_platforms(),
      behaviour: Platform,
      core: []
    },
    coding_agents: %{
      event: Events.coding_agents(),
      behaviour: Agent,
      core: [Agent.ClaudeCode, Agent.Codex, Agent.OpenCode]
    },
    coding_boxes: %{
      event: Events.coding_boxes(),
      behaviour: Box,
      core: [Box.Container, Box.Gvisor, Box.MicroVm]
    },
    coding_checks: %{
      event: Events.coding_checks(),
      behaviour: MishkaAutomation.Coding.Check,
      core: [
        Checks.Format,
        Checks.Compile,
        Checks.Tests,
        Checks.Credo,
        Checks.Sobelow,
        Checks.Dialyzer,
        Checks.JsFormat,
        Checks.JsTypes,
        Checks.JsTests,
        Checks.JsLint,
        Checks.JsBundle
      ]
    },
    coding_hosts: %{
      event: Events.coding_hosts(),
      behaviour: Host,
      core: [GitHub]
    }
  }

  @typedoc "A kind of plugin."
  @type kind ::
          :step_types
          | :group_modes
          | :join_rules
          | :failure_rules
          | :fallbacks
          | :step_families
          | :card_classes
          | :connection_kinds
          | :trigger_types
          | :templates
          | :pipe_kinds
          | :pipe_colours
          | :risk_classes
          | :script_languages
          | :knowledge_sources
          | :knowledge_parsers
          | :knowledge_cleaners
          | :knowledge_chunkers
          | :knowledge_enrichers
          | :knowledge_retrievers
          | :knowledge_embedders
          | :knowledge_rerankers
          | :eval_subjects
          | :eval_sources
          | :eval_cleaners
          | :checks
          | :check_packs
          | :eval_reports
          | :eval_gates
          | :proofreaders
          | :theme_parts
          | :memory_systems
          | :model_providers
          | :model_jobs
          | :ai_conformance
          | :platforms
          | :coding_agents
          | :coding_boxes
          | :coding_checks
          | :coding_hosts

  @typedoc "What `infos/1` says about one module."
  @type info :: %{
          key: String.t(),
          label: String.t(),
          summary: String.t(),
          settings: module() | nil,
          module: module()
        }

  @doc """
  The hooks of the AI folder (`MishkaAutomation.AI`), started with Automation's own
  (`MishkaAutomation.Application.plugins/0`) and named only here, so the rest of Automation never
  names an AI module: the budget gate on `"automation:ai:before_call"`, its release on
  `"automation:spend:recorded"` (#258) and its check of a start on
  `"automation:run:before_start"` (#272), the AI steps on `"automation:step_types"` (#259, the
  agent #260), the conformance test on `"automation:models:test"` (#263), the check of a typed key
  on `"automation:models:key_check"` (#264), the agent's Tool review
  card class on `"automation:card_classes"` and its Turns tab on One run (`"dashboard:page_parts"`), and the
  AI steps' findings in the workflow editor's Audit (`"builder:audit:checks"`), the model each of
  them needs before a publish (`"automation:workflow:to_do"`), the Tools and Skills tabs of its
  Library (`"builder:components"`), the assistant and its tab (`"builder:rails"`, #324), the templates with
  AI steps on `"automation:templates"`, the skills they use on `"automation:skills"` and who answers
  `MishkaAutomation.ask/1` on `"automation:ask"` (#269), the eval suite of a workflow's AI steps on
  `"automation:eval:subjects"` (#329) and the check a judge reads on `"automation:checks"` (#331), and the summary and tags of a captured
  note on `"knowledge:enrichers"` (#312).
  """
  @spec ai_hooks() :: [module()]
  def ai_hooks,
    do: [
      BudgetGate,
      BudgetGate.Release,
      BudgetStart,
      StepTypes,
      ProviderTest,
      KeyCheck,
      CardClasses,
      RunPage,
      Audit,
      Library,
      AssistantTab,
      AssistantMends,
      Templates,
      Skills,
      Asks,
      Drafter,
      EvalSubjects,
      EvalSources,
      EvalChecks,
      KnowledgeEnrichers,
      KnowledgeParsers,
      ToDo
    ]

  @doc """
  The processes of the AI folder, started first in Automation's supervision tree
  (`MishkaAutomation.Application`) and named only here: the heir of the key table
  (`MishkaAutomation.AI.Auth.Heir`), up before any call can put a key in it (#256).
  """
  @spec ai_children() :: [module()]
  def ai_children, do: [Auth.Heir]

  @doc """
  A hook's reply that adds `more` to the list the event carries as `key`, and leaves an event
  that carries none as it is.
  """
  @spec append(map(), atom(), list()) :: {:reply, map()}
  def append(data, key, more) do
    case data do
      %{^key => list} when is_list(list) -> {:reply, %{data | key => list ++ more}}
      _other -> {:reply, data}
    end
  end

  @doc "Every kind of plugin (the table above), by name."
  @spec kinds() :: [kind()]
  def kinds, do: @kinds |> Map.keys() |> Enum.sort()

  @doc "The mishka_installer event of `kind`."
  @spec event(kind()) :: String.t()
  def event(kind), do: @kinds[kind].event

  @doc "The core modules of `kind`: the list its event starts from."
  @spec core(kind()) :: [module()]
  def core(kind), do: @kinds[kind].core

  @doc """
  Every module of `kind`, one per key. The kind's event is handed the core modules and answers
  the final list, so a plugin adds a module, replaces a core one (same key, its own module) or
  drops one; when two modules have one key the first one wins.
  """
  @spec all(kind()) :: [module()]
  def all(kind) do
    {modules, _reply} = answer(kind, %{})
    modules
  end

  @doc """
  What the event of `kind` answers when it is handed `state` with the core modules in `modules`:
  the modules to use, as `all/1` gives them, and the whole reply, for a kind whose event state
  carries more than modules (the templates' `entries` and `context`, `MishkaAutomation.Template`).
  """
  @spec answer(kind(), map()) :: {[module()], term()}
  def answer(kind, state) do
    %{event: event, behaviour: behaviour, core: core} = @kinds[kind]
    reply = MishkaInstaller.Event.Hook.call(event, Map.put(state, :modules, core))

    modules =
      reply
      |> modules(core)
      |> Enum.filter(&(behaviour in behaviours(&1)))
      |> Enum.uniq_by(&key/1)

    {modules, reply}
  end

  defp modules(%{modules: modules}, _core) when is_list(modules), do: modules
  defp modules(_reply, core), do: core

  @doc "Whether `module` is a module of `kind`: it uses the kind's contract."
  @spec kind?(kind(), term()) :: boolean()
  def kind?(kind, module), do: @kinds[kind].behaviour in behaviours(module)

  defp behaviours(module) when is_atom(module) do
    case Code.ensure_loaded?(module) do
      true -> module.module_info(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()
      false -> []
    end
  end

  defp behaviours(_module), do: []

  @doc """
  The values a module of any kind declared, as written: no gettext runs, so code that only reads
  a key, a flag or a settings module stays cheap. A page that shows its words calls `info/0`.
  """
  @spec values(module()) :: struct()
  def values(module), do: module.__contract_values__()

  @doc "The key of a module of any kind (`values/1`)."
  @spec key(module()) :: String.t()
  def key(module), do: values(module).key

  @doc """
  The words people ask for a module by that its label and summary do not say: its key, and its
  `asked_by/0` when it has one (a step type, a trigger type).
  """
  @spec asked_by(module()) :: String.t()
  def asked_by(module) do
    case function_exported?(module, :asked_by, 0) do
      true -> key(module) <> ", " <> module.asked_by()
      false -> key(module)
    end
  end

  @doc "The module of `kind` with `key`, after the kind's plugins had their say."
  @spec fetch(kind(), String.t()) :: {:ok, module()} | :error
  def fetch(kind, key) when is_binary(key) do
    case Enum.find(all(kind), &(key(&1) == key)) do
      nil -> :error
      module -> {:ok, module}
    end
  end

  def fetch(_kind, _key), do: :error

  @doc """
  The key of `kind` most like `key`, for a sentence that says what was meant, or nil when none is.

      Plugins.nearest(:step_types, "core.conditon")
      #=> "core.condition"
  """
  @spec nearest(kind(), String.t()) :: String.t() | nil
  def nearest(kind, key) do
    kind
    |> all()
    |> Enum.map(&key/1)
    |> Enum.map(&{String.jaro_distance(&1, key), &1})
    |> Enum.max(fn -> {0.0, nil} end)
    |> case do
      {alike, near} when alike >= 0.7 -> near
      _nothing_like_it -> nil
    end
  end

  @doc "What a page shows for every module of `kind`."
  @spec infos(kind()) :: [info()]
  def infos(kind) do
    Enum.map(all(kind), fn module ->
      info = module.info()

      %{
        key: info.key,
        label: info.label,
        summary: info.summary,
        settings: info.settings,
        module: module
      }
    end)
  end
end
