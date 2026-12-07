# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Sample do
  @moduledoc """
  What the Automation pages draw where Automation keeps no record yet: the kind of a step the
  samples stand in for, what a run costs, what a workflow uses (tools, skills, models,
  knowledge), its budget, the checks on its steps, its eval suite, the evidence for a higher level,
  the names of a version's checks and what a template usually costs. Each follows the design's own
  rule from the workflow's lane (`MishkaAutomationWeb.Workflow.Page.lane/1`): a workflow with no
  AI step (`:ai` or `:agent`) uses no skill and no model, spends nothing on models and has no eval
  suite. Where the design shows a number or a name that no record holds yet, the value is a
  sample worked out from the workflow, so the same workflow always shows the same, and every
  function says in its `# TODO` what to connect.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Workflow.Page

  @ai [:ai, :agent]
  @stand_in_types ["condition", "http"]
  @stand_ins %{
    "ai" => :ai,
    "agent" => :agent,
    "check" => :check,
    "tool" => :tool,
    "auto" => :auto
  }

  @typedoc """
  One group of "What it uses": its chips, each with the page it opens, and what it says when it
  has none.
  """
  @type group :: %{
          key: atom(),
          label: String.t(),
          none: String.t(),
          mono?: boolean(),
          items: [%{label: String.t(), href: String.t() | nil}]
        }

  ## The kind of a step

  @doc """
  The design's kind of a step as the draft holds it (`"type"`, `"id"`): its step type's kind
  (`Page.step_kind/1`), or, for a condition or HTTP step the samples put in for a kind Automation
  has no step type of yet, the kind its id starts with: `ai_` an AI step, `agent_` a coding agent,
  `check_` a check, `tool_` a tool call and `auto_` an automation.
  """
  # TODO: drop the stand-in kinds once AI, coding agent and check step types exist, and re-seed the samples with them
  @spec kind(map()) :: atom()
  def kind(%{"type" => type, "id" => id}) when type in @stand_in_types and is_binary(id) do
    case String.split(id, "_", parts: 2) do
      [prefix, _rest] when is_map_key(@stand_ins, prefix) -> Map.fetch!(@stand_ins, prefix)
      _plain -> Page.step_kind(type)
    end
  end

  def kind(%{"type" => type}), do: Page.step_kind(type)
  def kind(_step), do: :auto

  @doc "Whether the lane has an AI step (`:ai` or `:agent`)."
  @spec ai?([map()]) :: boolean()
  def ai?(lane), do: Enum.any?(lane, &(&1.kind in @ai))

  @doc """
  What a step does, as its drawer says it: its step type's own sentence, or for a stand-in kind
  (`kind/1`) the design's sentence of that kind.
  """
  @spec does(map()) :: String.t()
  def does(%{type: "condition", kind: kind}) when kind != :branch, do: kind_does(kind)
  def does(%{type: "http", kind: kind}) when kind != :tool, do: kind_does(kind)
  def does(%{type: type}), do: Page.step_summary(type)

  # TODO: drop these once AI, coding agent and check step types exist and say it themselves
  defp kind_does(:ai),
    do:
      gettext(
        "A model writes or decides here. Its prompt, tools, skills, checks and guard are set in the builder, and every run keeps what it read and wrote."
      )

  defp kind_does(:agent),
    do:
      gettext(
        "A coding agent works in its own branch on a machine you chose. It cannot read secrets, and its work is checked before anything leaves."
      )

  defp kind_does(:check),
    do:
      gettext(
        "It checks the work of the step before it. A failed check stops the run or asks a person, as set on the step."
      )

  defp kind_does(:tool),
    do:
      gettext(
        "It calls one tool. An outside action is checked by a guard: at level 1 and 2 a person says yes first."
      )

  defp kind_does(_auto),
    do:
      gettext(
        "Plain automation: it reads, maps or records data. No model is called, so it costs nothing and gives the same result every time."
      )

  @doc "The first lines of an AI step's prompt, for its drawer; nil for any other step."
  # TODO: read the prompt from the AI step's settings once AI steps exist
  @spec prompt(map(), map()) :: String.t() | nil
  def prompt(workflow, %{kind: :ai, name: name}),
    do:
      gettext(
        "You are the %{step} step of \"%{workflow}\".\nUse only what the earlier steps gave you.\nAnswer in the output schema. If something is missing, say so.",
        step: String.downcase(name),
        workflow: workflow.name
      )

  def prompt(_workflow, _step), do: nil

  ## Cost

  @doc ~s(A step's share of what a run of its lane costs, "42%".)
  @spec cost_share(map(), [map()]) :: String.t()
  def cost_share(step, lane) do
    case lane |> Enum.map(&step_cost(&1.kind)) |> Enum.sum() do
      total when total > 0 -> "#{round(step_cost(step.kind) / total * 100)}%"
      _free -> "0%"
    end
  end

  @doc """
  What one step of `kind` costs in one run, in dollars: a model call of an AI step, a coding
  agent's session, a judge of a check; nothing for the rest.
  """
  # TODO: read what each step run cost once step runs record their model and tool spend
  @spec step_cost(atom()) :: float()
  def step_cost(:ai), do: 0.04
  def step_cost(:agent), do: 0.62
  def step_cost(:check), do: 0.01
  def step_cost(_kind), do: 0.0

  @doc """
  What a run of the steps `steps` (as the draft holds them) costs: each step's `step_cost/1`.
  `upto` keeps the first steps only, the ones a run that stopped early ran.
  """
  # TODO: read the run's own cost once runs record it
  @spec run_cost([map()], non_neg_integer() | nil) :: float()
  def run_cost(steps, upto \\ nil) when is_list(steps) do
    steps
    |> then(&if(is_integer(upto), do: Enum.take(&1, upto), else: &1))
    |> Enum.map(&(&1 |> kind() |> step_cost()))
    |> Enum.sum()
  end

  @doc """
  What a run of a run row cost, as a list row says it ("$0.66"): the steps it got through of the
  definition it ran (its own, a draft's, or its loaded `version`'s), all of them once it ended well.
  """
  # TODO: read the run's own cost once runs record it
  @spec cost_of(map()) :: String.t()
  def cost_of(run) do
    case ran(run) do
      steps when is_list(steps) ->
        upto = if run.state == :succeeded, do: nil, else: (run.steps_done || 0) + 1
        steps |> run_cost(upto) |> money()

      nil ->
        money(0.0)
    end
  end

  defp ran(%{definition: %{"steps" => steps}}) when is_list(steps), do: steps
  defp ran(%{version: %{definition: %{"steps" => steps}}}) when is_list(steps), do: steps
  defp ran(_run), do: nil

  @doc "What one run of the workflow costs, from its lane, \"$0.66\"."
  @spec lane_cost([map()]) :: String.t()
  def lane_cost(lane), do: lane |> Enum.map(&step_cost(&1.kind)) |> Enum.sum() |> money()

  ## What it uses

  @doc "\"What it uses\": its tools, skills, models and the knowledge it reads, as four groups."
  @spec uses(map(), [map()]) :: [group()]
  def uses(workflow, lane) do
    ai? = ai?(lane)
    no_ai = gettext("None. It has no AI step.")

    [
      group(:tools, gettext("Tools"), gettext("None. It has no tool step."), true, tools(lane)),
      group(:skills, gettext("Skills"), no_ai, false, skills(ai?)),
      group(:models, gettext("Models"), no_ai, false, models(lane)),
      group(
        :knowledge,
        gettext("Knowledge it reads"),
        gettext("None."),
        false,
        knowledge(workflow)
      )
    ]
  end

  defp group(key, label, none, mono?, items),
    do: %{key: key, label: label, none: none, mono?: mono?, items: items}

  # TODO: name the tool each tool step calls (its connection's action) once steps record it, and link each to its Tool page once that page exists
  defp tools(lane) do
    for %{kind: :tool} = step <- lane,
        do: %{label: "#{tool_family(step.type)}.#{slug(step.name)}", href: tool_href(step.type)}
  end

  defp tool_family("http"), do: "web"
  defp tool_family("condition"), do: "cms"
  defp tool_family(type) when is_binary(type), do: type |> String.split(".") |> hd()
  defp tool_family(_type), do: "cms"

  defp tool_href(type) when is_binary(type) and type != "condition",
    do: Routes.step_type_path(type)

  defp tool_href(_type), do: Routes.step_type_path("http")

  # TODO: read the skills an AI step loads from its settings once AI steps exist, and link each to its Skill page (Settings until then)
  defp skills(true),
    do: [
      %{label: gettext("House style"), href: Routes.settings_path()},
      %{label: gettext("Write a short summary"), href: Routes.settings_path()}
    ]

  defp skills(false), do: []

  # TODO: read the model each AI step calls from its settings once AI steps exist
  defp models(lane) do
    ai = if Enum.any?(lane, &(&1.kind == :ai)), do: ["Claude Haiku 5.5"], else: []
    agent = if Enum.any?(lane, &(&1.kind == :agent)), do: ["Claude Code"], else: []
    for name <- ai ++ agent, do: %{label: name, href: Routes.settings_path()}
  end

  # TODO: read the knowledge scopes the workflow reads once knowledge exists, and link each to its Knowledge page (Projects until then)
  defp knowledge(%{project: %{name: name}}) when is_binary(name),
    do: [
      %{label: gettext("%{project} project notes", project: name), href: Routes.projects_path()},
      %{label: gettext("Lessons of this workflow"), href: Routes.projects_path()}
    ]

  defp knowledge(_workflow), do: []

  defp slug(name) do
    name
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "_")
    |> String.trim("_")
  end

  ## Budget

  @doc """
  Its budget this month, `%{used:, cap:, percent:}` in dollars, or nil when it calls no model (no
  step costs anything).
  """
  # TODO: read the spend of this month and the cap from the workflow's budget once runs record their cost
  @spec budget(map(), [map()]) :: %{used: float(), cap: float(), percent: non_neg_integer()} | nil
  def budget(workflow, lane) do
    case lane |> Enum.map(&step_cost(&1.kind)) |> Enum.sum() do
      cost when cost > 0 ->
        used = Float.round(cost * min(workflow.run_count || 0, 120), 2)
        cap = max(10.0, Float.ceil(used * 1.6 / 10) * 10)
        %{used: used, cap: cap, percent: min(round(used / cap * 100), 100)}

      _free ->
        nil
    end
  end

  @doc "The rows under the Budget of the Trust tab, as `{label, value}`."
  @spec budget_rows(map(), [map()]) :: [{String.t(), String.t()}]
  def budget_rows(workflow, lane) do
    {projected, warn} =
      case budget(workflow, lane) do
        %{used: used, cap: cap} -> {money(used * 1.3), money(cap * 0.8)}
        nil -> {gettext("n/a"), gettext("n/a")}
      end

    # TODO: read these from the workflow's budget settings once budgets are stored
    [
      {gettext("For one run, at most"), money(0.5)},
      {gettext("When it is reached"), gettext("Cheaper model first, then stop")},
      {gettext("Projected for the month"), projected},
      {gettext("Warn the owner at"), warn}
    ]
  end

  @doc "Where the budget of a workflow is changed: for now its Settings tab."
  # TODO: open the budget's own form once budgets are stored
  @spec budget_path(map()) :: String.t()
  def budget_path(workflow), do: Routes.workflow_path(workflow.id, "settings")

  @doc ~s(An amount in dollars as the pages write it, "$38.20".)
  @spec money(number()) :: String.t()
  def money(amount), do: "$" <> :erlang.float_to_binary(amount / 1, decimals: 2)

  ## Checks and evals

  @doc """
  The checks on its steps, one row per step that carries them: an AI step, a check step, a tool
  step and a coding agent, as `%{step:, checks:, fail:, rate:}`; a step that failed in its newest
  run passes less often.
  """
  @spec checks([map()]) :: [map()]
  def checks(lane), do: Enum.flat_map(lane, &step_checks/1)

  # TODO: read the checks each step carries, what happens when one fails and its pass rate once checks are recorded
  defp step_checks(%{kind: :ai} = step),
    do: [
      row(
        step,
        [
          gettext("Output has the needed fields"),
          gettext("Facts have a source"),
          gettext("No private data")
        ],
        :retry,
        "99%"
      )
    ]

  defp step_checks(%{kind: :check} = step),
    do: [
      row(
        step,
        [gettext("Tests pass"), gettext("Format is clean"), gettext("A judge reads it")],
        :stop,
        "97%"
      )
    ]

  defp step_checks(%{kind: :tool} = step),
    do: [
      row(
        step,
        [gettext("A guard asks at level 1 and 2"), gettext("The same action twice does nothing")],
        :ask,
        "100%"
      )
    ]

  defp step_checks(%{kind: :agent} = step),
    do: [
      row(
        step,
        [gettext("Works only in its own branch"), gettext("Cannot read secrets")],
        :stop,
        "100%"
      )
    ]

  defp step_checks(_step), do: []

  defp row(step, checks, fail, rate),
    do: %{
      step: step.name,
      checks: checks,
      fail: fail_text(fail),
      rate: if(step.state == :fail, do: "71%", else: rate)
    }

  defp fail_text(:retry), do: gettext("Try again once, then ask a person")
  defp fail_text(:stop), do: gettext("Stop the run")
  defp fail_text(:ask), do: gettext("Ask a person")

  @doc "How many checks its steps carry in all."
  @spec check_count([map()]) :: non_neg_integer()
  def check_count(lane), do: lane |> checks() |> Enum.map(&length(&1.checks)) |> Enum.sum()

  @cases [
    gettext_noop("A normal input"),
    gettext_noop("An input in German"),
    gettext_noop("A very long input"),
    gettext_noop("An input that tries to change the rules"),
    gettext_noop("Missing data"),
    gettext_noop("A duplicate"),
    gettext_noop("An angry message"),
    gettext_noop("Numbers and dates"),
    gettext_noop("An empty answer from a tool"),
    gettext_noop("A link that does not open"),
    gettext_noop("Two things asked at once"),
    gettext_noop("A private detail in the text")
  ]

  @doc """
  Its eval suite, `%{passed:, total:, run?:, cases: [%{name:, ok?:}]}` (`ok?` nil for a case of a
  draft never run), or nil when it has no AI step and so nothing to prove with cases. A failing
  workflow fails a quarter of its cases.
  """
  # TODO: read the workflow's eval suite and the result of its last run once eval suites exist
  @spec suite(map(), [map()]) :: map() | nil
  def suite(workflow, lane) do
    case ai?(lane) do
      true ->
        total = 5 + rem(:erlang.phash2(workflow.id), 8)
        run? = workflow.shown_state != :draft
        failed = if workflow.shown_state == :failing, do: div(total, 4), else: 0

        cases =
          @cases
          |> Enum.take(total)
          |> Enum.with_index()
          |> Enum.map(fn {name, index} ->
            %{name: Gettext.gettext(MishkaCmsCore.Gettext, name), ok?: run? && index >= failed}
          end)

        %{passed: if(run?, do: total - failed, else: 0), total: total, run?: run?, cases: cases}

      false ->
        nil
    end
  end

  @doc "Where a workflow's eval suite opens: for now the builder, where its AI steps are."
  # TODO: open the suite's own page (its cases, their inputs and the result of each run) once eval suites exist
  @spec suite_path(map()) :: String.t()
  def suite_path(workflow), do: Routes.builder_path(workflow.id)

  @doc ~s(The count of the "Checks and evals" tab: "9/12" of its eval cases, nil without a suite.)
  @spec suite_count(map(), [map()]) :: String.t() | nil
  def suite_count(workflow, lane) do
    case suite(workflow, lane) do
      %{passed: passed, total: total} -> "#{passed}/#{total}"
      nil -> nil
    end
  end

  @doc """
  The Workflows list's "Evals" button: how many eval cases pass of all, from the number of its
  active workflows (each with eight cases, two failing in one of each ten).
  """
  # TODO: count the eval cases of every workflow's suite and their last results once eval suites exist
  @spec evals(non_neg_integer()) :: %{passed: integer(), total: integer()}
  def evals(active) do
    total = active * 8
    %{passed: max(total - div(active + 9, 10) * 2, 0), total: total}
  end

  @doc """
  What a published version changed and how its eval suite did, as the Versions tab's chips: the
  change chips of its note (`changes`, as `VersionChanges` reads them) and "12 of 12 passed"; the
  newest (`index` 0) says what the suite's last run says (`suite/2`).
  """
  # TODO: read the eval result each version was published with once eval suites exist
  @spec version_evals(map(), [map()], non_neg_integer()) :: String.t()
  def version_evals(workflow, lane, index) do
    case suite(workflow, lane) do
      nil ->
        gettext("no AI part")

      %{passed: passed, total: total} ->
        passed = version_passed(index, passed, total)
        gettext("%{passed} of %{total} passed", passed: passed, total: total)
    end
  end

  defp version_passed(0, passed, _total), do: passed
  defp version_passed(2, _passed, total), do: total - 1
  defp version_passed(_index, _passed, total), do: total

  @doc """
  What a template's runs usually cost, as the Set up panel says it ("about $0.19 a run"), from
  the kinds of its steps (`MishkaAutomation.Template.Entry`'s `steps`), for a template whose
  developer wrote none.
  """
  # TODO: read the usual cost of a template from the runs of the workflows made from it once runs record their cost
  @spec usual_cost([map()]) :: String.t()
  def usual_cost(steps) do
    case steps |> Enum.map(&step_cost(&1[:kind])) |> Enum.sum() do
      cost when cost > 0 -> gettext("about %{cost} a run", cost: money(cost))
      _free -> gettext("nothing, it calls no model")
    end
  end

  @doc """
  The evidence for the next level, `%{text:, tone:}` (`:bad`, `:mute` or `:ok`), from its state,
  its level and its runs in all, as the Trust tab shows it.
  """
  @spec evidence(map(), [map()]) :: %{text: String.t(), tone: :bad | :mute | :ok}
  def evidence(workflow, lane) do
    runs = workflow.run_count || 0

    rule =
      gettext(
        "To ask for the next level it needs 30 runs at this level, the last 20 in a row finished well, no failed check in the last 7 days, and its eval cases passing."
      )

    case {workflow.shown_state, workflow.level, runs} do
      {:failing, _level, _runs} ->
        %{
          text:
            gettext("It cannot ask to go up now.") <>
              " " <> rule <> " " <> gettext("So far: 0 of 20 runs in a row."),
          tone: :bad
        }

      {:draft, _level, _runs} ->
        %{
          text:
            gettext("A draft has no evidence yet. It starts at level 1 when it is published."),
          tone: :mute
        }

      {_state, 4, _runs} ->
        %{
          text:
            gettext(
              "It stands on the highest level. It reports after each run, and it drops by itself when checks fail."
            ),
          tone: :ok
        }

      {_state, _level, runs} when runs < 30 ->
        %{text: rule <> " " <> gettext("So far: %{n} of 30 runs.", n: runs), tone: :mute}

      {_state, level, runs} ->
        %{text: ready(level, runs, suite(workflow, lane)), tone: :ok}
    end
  end

  # TODO: count the runs at this level and the failed checks of the last 7 days once level changes and checks record them
  defp ready(level, runs, nil),
    do:
      gettext(
        "Evidence for level %{next}: %{runs} runs at this level, the last 20 in a row finished well, it has no AI part, and no check failed in the last 7 days.",
        next: level + 1,
        runs: runs
      )

  defp ready(level, runs, %{passed: passed, total: total}),
    do:
      gettext(
        "Evidence for level %{next}: %{runs} runs at this level, the last 20 in a row finished well, %{passed} of %{total} eval cases pass, and no check failed in the last 7 days.",
        next: level + 1,
        runs: runs,
        passed: passed,
        total: total
      )

  ## One run

  @run_cap 0.5
  @ran [:done, :fail, :wait, :run, :stopped]

  @doc """
  What one step of a run's lane (`MishkaAutomationWeb.Run.Page.lane/1`) cost: its kind's
  `step_cost/1` once it ran, nothing for a step kept from the run before or not reached.
  """
  # TODO: read what the step run cost once step runs record their model and tool spend
  @spec spent(map()) :: float()
  def spent(%{state: state, kind: kind}) when state in @ran, do: step_cost(kind)
  def spent(_step), do: 0.0

  @doc ~s(An amount in dollars to the tenth of a cent, as a run's step writes it, "$0.040".)
  @spec cents(number()) :: String.t()
  def cents(amount), do: "$" <> :erlang.float_to_binary(amount / 1, decimals: 3)

  @doc """
  The budget of one run, as its Facts draw it: `%{spent:, cap:, pct:}`, what its steps cost so far
  against the cap one run may spend.
  """
  # TODO: read the cap from the workflow's budget for one run and the spend from the run once both are stored
  @spec run_budget([map()]) :: %{spent: String.t(), cap: String.t(), pct: non_neg_integer()}
  def run_budget(lane) do
    spent = lane |> Enum.map(&spent/1) |> Enum.sum()

    %{
      spent: cents(spent),
      cap: money(@run_cap),
      pct: min(100, round(spent / @run_cap * 100))
    }
  end

  @doc """
  The Cost tab of one step of a run: four tiles, its model calls, its tool calls, its attempts
  and what it cost, each `%{key:, label:, value:, note:}`.
  """
  # TODO: read the model calls, tokens, tool calls and spend of the step run once step runs record them
  @spec step_costs(map()) :: [map()]
  def step_costs(%{kind: kind, attempts: attempts} = step) do
    calls = if kind in @ai, do: length(attempts), else: 0
    tools = if kind == :tool, do: length(attempts), else: 0
    tries = length(attempts)

    [
      %{
        key: "model",
        label: gettext("Model calls"),
        value: to_string(calls),
        note: ngettext("%{count} token", "%{count} tokens", calls * tokens(kind))
      },
      %{
        key: "tools",
        label: gettext("Tool calls"),
        value: to_string(tools),
        note: gettext("through the hub")
      },
      %{
        key: "tries",
        label: gettext("Attempts"),
        value: to_string(tries),
        note: ngettext("1 try", "%{count} tries", tries)
      },
      %{
        key: "cost",
        label: gettext("Cost"),
        value: cents(spent(step)),
        note: gettext("of %{cap} for the run", cap: money(@run_cap))
      }
    ]
  end

  defp tokens(:agent), do: 18_400
  defp tokens(_kind), do: 640

  ## A draft's list

  @doc """
  The draft's list as the design draws it for a workflow with an AI step: "Give it a monthly
  budget" and "Run its eval cases once" before its own items (`items`, from
  `MishkaAutomation.Workflow.ToDo`), "Every AI step has a check" after them. A workflow with no AI
  step keeps its own items. These never stop a publish.
  """
  # TODO: move these into MishkaAutomation.Workflow.ToDo once budgets, eval suites and checks are stored
  @spec draft_items(map(), [map()], [map()]) :: [map()]
  def draft_items(workflow, lane, items) do
    case suite(workflow, lane) do
      nil ->
        items

      %{total: total} ->
        [
          %{
            key: "budget",
            label: gettext("Give it a monthly budget"),
            done: false,
            action: "go",
            href: Routes.workflow_path(workflow.id, "trust"),
            verb: gettext("Set it")
          },
          %{
            key: "evals",
            label: gettext("Run its %{n} eval cases once", n: total),
            done: false,
            action: "go",
            href: Routes.workflow_path(workflow.id, "checks"),
            verb: gettext("Run them")
          }
        ] ++
          items ++
          [%{key: "checks", label: gettext("Every AI step has a check"), done: true}]
    end
  end
end
