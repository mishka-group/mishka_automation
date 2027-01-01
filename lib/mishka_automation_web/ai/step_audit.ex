# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.StepAudit do
  @moduledoc """
  What the workflow editor's Audit says about AI steps (#266), and about a step that asks a person whom
  nobody can answer, added on `builder:audit:checks` by `MishkaAutomation.AI.Hooks.Audit`. Each is a
  warning on its step:

  | Rule | About |
  |---|---|
  | `ai_no_key` | one of a comparison's candidates, or its judge, has no model that answers (`MishkaAutomation.AI.Unanswered`), and the step goes on without it. A step that would stop the run is the to-do item of the same rule, which holds the publish (`MishkaAutomation.AI.Hooks.ToDo`) |
  | `ai_judge` | a comparison whose judge would grade its own work (`MishkaAutomation.AI.Judge.apart/2`): a candidate on the judge's model or fallback, or on the judge's own job |
  | `ai_not_given` | a step that works on something given (it reads fields, sorts or compares) whose prompt holds no `{{path}}` of the run (`{{text}}` is none), so the model gets the same words in every run. The instructions are sent as written, so a path there gives it nothing either. A step that writes, or an agent with its tools, may well need nothing, so neither is judged |
  | `ai_no_cap` | an agent step with no most cost, held only by the site's budgets |
  | `ai_no_price` | an agent step whose model has no known price: neither its most cost nor a budget can count it, only its rounds and tool calls stop it (said instead of `ai_no_cap`, which a price would not help) |
  | `ai_over_rounds` | an agent step whose "Most rounds" is over the site's limit (`MishkaAutomation.Settings.SiteLimits.agent_rounds/1`), which stops it first |
  | `ai_nobody_answers` | an agent step with a tool that always asks, whose "Who approves its tools" names nobody who is there: accounts that are not of this site, roles nobody of the workflow's project may answer with |
  | `nobody_can_answer` | an approval or a question, no AI step, that names only people, itself or as the workflow does for it (`MishkaAutomation.Workflow.Answerers`), and none of them can open Decisions: its cards wait for a full admin. A role or a permission it names counts as somebody |
  | `ai_never_allowed` | an agent step that names a tool the site never allows in a workflow, at any level (`MishkaAutomation.BlockRule`): its model never sees it and no approval changes it. Said once a step, each tool named |
  | `ai_tool_stopped` | an agent step that names a tool the site turned off or set to Never in the Library: its model never sees it, so the agent works without it. Read from the settings' memory, no query |
  | `ai_not_for_owner` | an agent step that names a tool the workflow's owner may not use (`MishkaAutomation.Builder.OwnerReach`): a run that acts as them goes on without it, or ends `no_tools`. A run another person starts has that person's rights, and the words say so |
  | `model_left_out` | a step on a job whose second model did not pass Safety (`MishkaAutomation.Evals.Safety.left_out/2`): that one answers nothing, and the publish goes on. Where the site stops there it is the to-do item `model_unsafe` instead |
  | `ai_skill_kept` | a step names a skill its site keeps for other workflows (`MishkaAutomation.Skills.Access`), as its live version does: it goes on using it. A step that newly names one is the to-do item of the same rule, which holds the publish |
  | `skill_off` | a step, a coding agent's too, names a skill that is turned off: its runs go on without the rules. Holds nothing |
  | `ai_outside_changes` | an agent step a start from outside reaches, with tools that change something and ask nobody, each named. "Ask before them" (`ask_before/1`) puts them in the step's `ask_before` |
  | `ai_outside_words` | an agent step with tools that reads words from outside the site (`MishkaAutomation.Guard.Ahead`). Such a step asks a person before each tool that changes something or reaches outside (`MishkaAutomation.Guard.Floor`), so it is said in place of `ai_outside_changes` |
  | `ai_no_budget` | a start from outside reaches an AI step, and no budget holds the workflow: none of its own, its project's or the site's (`MishkaAutomation.Budget`). Said once, on the first such step |

  A tool always asks when the step says so, when a rule of the site or its choice in the Library
  does (`MishkaAutomation.Hub.Rules.verdict/4`), or when the workflow's level makes every call of
  its kind wait (`MishkaAutomation.Trust.Gate.cells/1`), as the step's own fence reads it
  (`MishkaAutomation.AI.StepType.Agent.Tools.decide/2`). A step that names nobody is answered by the person
  its run acts as, and one that names a permission by whoever holds it, so neither is judged.

  A start is from outside when neither a person nor the clock makes it: a webhook, a CMS event (an
  event does not say who caused it, so a visitor's comment and an editor's post read the same), a
  signal, or an extension's own. Somebody else then writes what the model reads, and the run acts
  as the workflow's owner. A schedule brings no text, so it is not one.

  A draft with no AI step reads nothing but the people its approvals and questions name (one query, the
  same one as for those the agent steps name). Comparisons read their models once (at most four queries)
  and two more each for their judge; agent steps read the site's providers and jobs once (five
  queries), and up to two for the people they name (one of accounts, one of the project's members).
  The tools and their rules are read once (one query, the site's outside servers), and only when
  nobody is found or a start from outside reaches an agent with tools. What the site never allows is
  asked for when an agent names a tool, and is in memory (`MishkaAutomation.Hub.Rules.Kept.never/1`);
  then the workflow's owner is read too (one query, and theirs when the viewer is somebody else).
  A start from outside that reaches an AI step asks once whether a budget holds it (one query).
  Safety's word is asked once (one query, two more once a model of a job failed).
  A step that names a skill asks once whether one is turned off or kept for some workflows (one query, and the
  workflow with its live version for a kept one).
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.AI.{Judge, Unanswered}
  alias MishkaAutomation.AI.StepType.Compare
  alias MishkaAutomation.{Budget, Decisions, Plugins, ProjectMember}
  alias MishkaAutomation.Builder.OwnerReach
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Guard.{Ahead, Said, Trusted, Words}
  alias MishkaAutomation.Hub.{Catalog, Rules}
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Settings.{Providers, SiteLimits, StandIns}
  alias MishkaAutomation.Skills.Access
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.{Answerers, Definition, Draft}
  alias MishkaAutomationWeb.AI.StepInspector
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCore.Accounts.User

  # The step types that work on something given.
  @on_given ["ai.extract", "ai.classify", "ai.compare"]

  # What a path of the run starts with; the last two inside a for-each.
  @roots ["input", "steps", "trigger", "run", "item", "index"]

  @kinds %{read: "read", change: "undo", outside: "outside", permanent: "permanent"}

  @doc "The findings on the AI steps of the workflow `document` for the editor's `ctx`, see the moduledoc."
  @spec findings(map(), map()) :: [map()]
  def findings(document, ctx) do
    draft = document |> Document.to_draft() |> Answerers.put()

    steps =
      for step <- List.wrap(draft["steps"]),
          {:ok, module} <- [Plugins.fetch(:step_types, step["type"])],
          %{kind: kind} = info when kind in [:ai, :human] <- [Plugins.values(module)],
          do: %{
            id: step["id"],
            kind: kind,
            step: step,
            group: step["group"],
            settings: step["settings"] || %{},
            agent?: StepInspector.agent?(info.settings)
          }

    {asking, ai} = Enum.split_with(steps, &(&1.kind == :human))

    site_id = Document.site_of(ctx)

    ai
    |> outside(draft)
    |> reading(draft, site_id, ctx[:id])
    |> judged(Enum.filter(asking, &people_only?/1), site_id, ctx)
    |> Kernel.++(skills(List.wrap(draft["steps"]), site_id, ctx))
    |> Enum.map(&Map.merge(&1, %{level: :warning, editors: [WorkflowKind.key()], priority: 200}))
  end

  # The people of the agents and of the steps that ask a person are read at once.
  defp judged(ai, asking, site_id, ctx) when is_binary(site_id) do
    people = people(with_answerers(ai) ++ asking, site_id)
    found(ai, people, site_id, ctx) ++ nobody_can(asking, people)
  end

  defp judged(_ai, _asking, _no_site, _ctx), do: []

  defp found([_step | _more] = steps, people, site_id, ctx) do
    agents = Enum.filter(steps, & &1.agent?)
    with_tools = Enum.filter(agents, &(picked(&1.settings) != []))

    Enum.flat_map(steps, &not_given/1) ++
      no_key(steps, site_id) ++
      left_out(steps, site_id) ++
      Enum.flat_map(steps, &judge(&1, site_id)) ++
      caps(agents, site_id) ++
      over_rounds(agents, SiteLimits.agent_rounds(site_id)) ++
      never_allowed(with_tools, site_id, ctx) ++
      stopped(with_tools, site_id) ++
      not_for_owner(with_tools, site_id, ctx) ++
      outside_words(with_tools) ++
      tools(agents, people, site_id, ctx) ++
      no_budget(Enum.find(steps, & &1.outside?), site_id, ctx[:id])
  end

  defp found(_no_step, _people, _site_id, _ctx), do: []

  ## The steps a start from outside reaches

  # Each step with whether a run nobody of the site started may reach it, along every pipe.
  defp outside([], _draft), do: []

  defp outside(steps, draft) do
    groups = List.wrap(draft["groups"])
    pairs = for pipe <- List.wrap(draft["pipes"]), do: {pipe["from"], pipe["to"]}

    entries =
      for %{trigger: trigger, group: group} <- Draft.starts(draft),
          group != nil and from_outside?(trigger),
          do: group

    reached = Definition.reach(pairs, entries)

    Enum.map(steps, fn step ->
      held_by = Draft.filled(groups, [%{"group" => step.group}])
      Map.put(step, :outside?, not MapSet.disjoint?(held_by, reached))
    end)
  end

  # Each step with the marks of a stranger's words it will read.
  defp reading([], _draft, _site_id, _workflow_id), do: []

  defp reading(steps, draft, site_id, workflow_id) do
    read = Ahead.read(draft, site_id, Trusted.of(draft, site_id, workflow_id))
    Enum.map(steps, &Map.put(&1, :words, read |> Map.get(&1.id, []) |> Words.strangers()))
  end

  defp from_outside?(trigger) do
    case Plugins.fetch(:trigger_types, trigger["type"]) do
      {:ok, module} -> Plugins.values(module).started_by not in [:person, :schedule]
      :error -> false
    end
  end

  ## A prompt that gives the model nothing to work on

  defp not_given(%{id: id, step: %{"type" => type}, settings: %{"prompt" => prompt}})
       when type in @on_given and is_binary(prompt) do
    case String.trim(prompt) == "" or Enum.any?(Helpers.placeholders(prompt), &from_run?/1) do
      true ->
        []

      false ->
        [
          %{
            key: "ai-not-given-#{id}",
            rule: "ai_not_given",
            group: gettext("Steps"),
            node: id,
            field: "prompt",
            message:
              gettext("The model is not given the text: nothing from the run is in this prompt"),
            detail:
              gettext(
                "It gets only the words typed here, the same in every run. A value written in the instructions is not read either: they are sent as written."
              ),
            suggestion:
              gettext(
                "Press \"+ Value from a step\" under its Prompt and pick what the model should read."
              ),
            fixes: []
          }
        ]
    end
  end

  defp not_given(_step), do: []

  defp from_run?(path), do: path |> String.split(".") |> hd() |> Kernel.in(@roots)

  ## A comparison that goes on without one of its models

  defp no_key(steps, site_id) do
    comparisons =
      for %{settings: %{"candidates" => [_one | _more]}, step: step} <- steps, do: step

    for %{stops?: false} = found <- Unanswered.steps(comparisons, site_id) do
      Map.merge(Unanswered.words(), %{
        key: "ai-no-key-#{found.id}",
        rule: "ai_no_key",
        group: gettext("Steps"),
        node: found.id,
        field: "model",
        detail: found.why,
        fixes: []
      })
    end
  end

  ## A job whose second model did not pass Safety

  defp left_out(steps, site_id) do
    for out <- steps |> Enum.map(& &1.step) |> Safety.left_out(site_id) do
      %{
        key: "model-left-out-#{out.step}-#{out.job}",
        rule: "model_left_out",
        group: gettext("Steps"),
        node: out.step,
        field: "model",
        message: out.title,
        detail: out.why,
        suggestion: out.mend,
        fixes: []
      }
    end
  end

  defp named(settings), do: settings |> Offers.named() |> Offers.of()

  ## A skill that is turned off, and one kept for other workflows that its live version uses already

  # Of every step that takes skills, a coding agent's too.
  defp skills(_steps, site_id, _ctx) when not is_binary(site_id), do: []

  defp skills(steps, site_id, ctx) do
    %{off: off, shut: shut} = Access.judged(steps, ctx[:id], site_id, ctx[:actor])
    off_skills(off) ++ kept_skills(shut)
  end

  defp off_skills(off) do
    for skill <- off do
      %{
        key: "skill-off-#{skill.step}-#{skill.slug}",
        rule: "skill_off",
        group: gettext("Steps"),
        node: skill.step,
        field: "skills",
        message:
          gettext("Its skill \"{$title}\" is turned off, so it works without those rules",
            title: skill.title
          ),
        detail:
          gettext(
            "The step does not fail. Every run goes on without the rules of this skill until somebody turns it on again."
          ),
        suggestion: gettext("Turn the skill on in the Library, or take it off the step."),
        fixes: []
      }
    end
  end

  defp kept_skills(shut) do
    for %{live?: true} = kept <- shut do
      %{
        key: "ai-skill-kept-#{kept.step}-#{kept.slug}",
        rule: "ai_skill_kept",
        group: gettext("Steps"),
        node: kept.step,
        field: "skills",
        message:
          gettext("It uses \"{$title}\", which is now kept for other workflows",
            title: kept.title
          ),
        detail:
          gettext(
            "Its \"Who may use it\" leaves this workflow out. The live version uses it already, so the step goes on with it, and so does a new version."
          ),
        suggestion:
          gettext(
            "Nothing has to change. Take it off the step when its rules are no longer meant for this work."
          ),
        fixes: []
      }
    end
  end

  ## A judge that grades its own work

  defp judge(%{id: id, settings: %{"candidates" => [_one | _more] = picked} = settings}, site_id) do
    candidates =
      for candidate <- picked,
          named = named(candidate),
          do: %{job: named["job"], model_id: named["model_id"]}

    with {:refused, sentence} <- Judge.apart(site_id, candidates),
         false <- own_check?(sentence, settings) do
      [
        %{
          key: "ai-judge-#{id}",
          rule: "ai_judge",
          group: gettext("Steps"),
          node: id,
          field: "candidates",
          message: gettext("Its judge would grade its own work"),
          detail: sentence,
          suggestion:
            gettext(
              "Compare other models, or give the judge's job another model in Settings, Models and providers."
            ),
          fixes: []
        }
      ]
    else
      _apart_no_judge_or_said -> []
    end
  end

  defp judge(_step, _site_id), do: []

  # The step type refuses the judge's own job itself, an error the Audit lists once the rest of
  # its settings build; until then nothing else says it.
  defp own_check?(sentence, settings),
    do: sentence == Judge.own_job() and match?({:ok, _built}, Compare.Settings.builder(settings))

  ## An agent nothing stops by its cost

  defp caps([], _site_id), do: []

  defp caps(agents, site_id) do
    providers = Providers.list(site_id)
    jobs = Map.new(Providers.jobs(site_id, providers), &{&1.id, &1})
    Enum.flat_map(agents, &cap(&1, providers, jobs))
  end

  defp cap(step, providers, jobs) do
    case unpriced(named(step.settings), providers, jobs) do
      nil -> no_cap(step)
      model -> [no_price(step.id, model)]
    end
  end

  # The id of the model a step asks when no price is known for it.
  defp unpriced(%{"job" => key}, providers, jobs),
    do: unpriced(%{"model_id" => jobs[key][:model]}, providers, jobs)

  defp unpriced(%{"model_id" => id}, providers, _jobs) do
    Enum.find_value(providers, fn provider ->
      Enum.find_value(
        provider.models,
        &(&1.key == id and not Providers.priced?(provider, &1) and &1.id)
      )
    end)
  end

  defp no_price(id, model),
    do: %{
      key: "ai-no-price-#{id}",
      rule: "ai_no_price",
      group: gettext("Steps"),
      node: id,
      field: "max_cost",
      message: gettext("Its cost cannot be counted"),
      detail:
        gettext(
          "No price is known for {$model}, so neither Most cost nor a budget stops this step, unless its provider reports what a call cost. Most rounds and Most tool calls still stop it.",
          model: model
        ),
      suggestion: gettext("Set the model's price in Settings, Models and providers."),
      fixes: []
    }

  defp no_cap(%{settings: %{"max_cost" => cost}}) when is_number(cost), do: []

  defp no_cap(%{id: id}),
    do: [
      %{
        key: "ai-no-cap-#{id}",
        rule: "ai_no_cap",
        group: gettext("Steps"),
        node: id,
        field: "max_cost",
        message: gettext("Its model has no most cost"),
        detail:
          gettext("Nothing but the site's budgets stops what one run of this step may spend."),
        suggestion: gettext("Set Most cost on its Prompt."),
        fixes: []
      }
    ]

  ## More rounds than the site allows

  defp over_rounds(agents, most) do
    for %{id: id, settings: %{"rounds" => rounds}} <- agents,
        is_integer(rounds) and rounds > most,
        do: %{
          key: "ai-over-rounds-#{id}",
          rule: "ai_over_rounds",
          group: gettext("Steps"),
          node: id,
          field: "rounds",
          message: gettext("It asks for more rounds than this site allows"),
          detail:
            gettext(
              "Its Most rounds is {$rounds}, and the site stops every agent step after {$most}.",
              rounds: rounds,
              most: most
            ),
          suggestion:
            gettext(
              "Lower Most rounds on its Prompt, or raise Rounds in one AI agent step under Settings, Limits."
            ),
          fixes: []
        }
  end

  ## Money nobody holds

  defp no_budget(nil, _site_id, _workflow_id), do: []

  defp no_budget(%{id: id}, site_id, workflow_id) do
    case budgeted?(site_id, workflow_id) do
      true ->
        []

      false ->
        [
          %{
            key: "ai-no-budget",
            rule: "ai_no_budget",
            group: gettext("Before you publish"),
            node: id,
            message: gettext("No budget holds what it spends"),
            detail:
              gettext(
                "A start from outside reaches its AI steps, so somebody else decides how often they are paid for. No budget of this workflow, its project or this site stops them."
              ),
            suggestion:
              gettext("Set one with New budget in Trust and budgets: a day's and a month's cap."),
            fixes: []
          }
        ]
    end
  end

  defp budgeted?(site_id, workflow_id) do
    Budget
    |> holding(workflow_id)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  # A workflow not saved yet is held by the site's budget only.
  defp holding(query, nil), do: Ash.Query.filter(query, scope == :site)

  defp holding(query, id),
    do:
      Ash.Query.filter(
        query,
        scope == :site or (scope == :workflow and scope_id == ^id) or
          (scope == :project and exists(project.workflows, id == ^id))
      )

  ## A tool no workflow may use

  defp never_allowed([], _site_id, _ctx), do: []

  defp never_allowed(agents, site_id, ctx) do
    rules = Rules.of(site_id, {:workflow, ctx[:actor]})

    for step <- agents,
        [_one | _more] = tools <- [
          Enum.filter(
            picked(step.settings),
            &match?(%{line: "" <> _why}, Rules.never_allowed(rules, %{name: &1}))
          )
        ],
        do: %{
          key: "ai-never-allowed-#{step.id}",
          rule: "ai_never_allowed",
          group: gettext("Steps"),
          node: step.id,
          field: "tools",
          message: gettext("It names a tool this site never allows"),
          detail:
            gettext(
              "A rule under Never allowed, at any level, keeps this from every workflow: {$tools}. Its model never sees it, and no approval changes that.",
              tools: Enum.join(tools, ", ")
            ),
          suggestion:
            gettext(
              "Take it off the step, or lift the rule under Autonomy levels, Never allowed."
            ),
          fixes: []
        }
  end

  ## A tool the site turned off or set to Never

  defp stopped([], _site_id), do: []

  defp stopped(agents, site_id) do
    off = StandIns.tools_off(site_id)
    policies = StandIns.tool_policies(site_id)

    for step <- agents,
        [_one | _more] = tools <- [
          Enum.filter(picked(step.settings), &(&1 in off or policies[&1] == :never))
        ],
        do: %{
          key: "ai-tool-stopped-#{step.id}",
          rule: "ai_tool_stopped",
          group: gettext("Steps"),
          node: step.id,
          field: "tools",
          message: gettext("It names a tool that is off or set to Never"),
          detail:
            gettext("Its model never sees these, so it works without them: {$tools}.",
              tools: Enum.join(tools, ", ")
            ),
          suggestion:
            gettext(
              "Take it off the step, or change it on the tool's own page in Library, Tools."
            ),
          fixes: []
        }
  end

  ## A tool the workflow's owner may not use

  defp not_for_owner(agents, site_id, ctx) do
    beyond =
      agents
      |> Enum.flat_map(&picked(&1.settings))
      |> Enum.uniq()
      |> OwnerReach.not_for_owner(ctx[:id], site_id, ctx[:actor])

    for step <- agents,
        [_one | _more] = tools <- [Enum.filter(picked(step.settings), &(&1 in beyond))],
        do: %{
          key: "ai-not-for-owner-#{step.id}",
          rule: "ai_not_for_owner",
          group: gettext("Steps"),
          node: step.id,
          field: "tools",
          message:
            gettext(
              ".input {$count :number}\n.match $count\none {{The workflow's owner may not use one of its tools}}\n* {{The workflow's owner may not use {$count} of its tools}}",
              count: length(tools)
            ),
          detail:
            gettext(
              "A schedule, an event or a webhook runs it as the owner, who has no right to: {$tools}. Then it goes on without them, or ends when none is left. A run another person starts has that person's rights, so it may differ.",
              tools: Enum.join(tools, ", ")
            ),
          suggestion:
            gettext(
              ".input {$count :number}\n.match $count\none {{Give the owner the right to use it, or take it off the step.}}\n* {{Give the owner the right to use them, or take them off the step.}}",
              count: length(tools)
            ),
          fixes: []
        }
  end

  ## Words from outside handed to an agent with tools

  defp outside_words(agents) do
    for %{id: id, words: [_one | _more] = marks} <- agents,
        do: %{
          key: "ai-outside-words-#{id}",
          rule: "ai_outside_words",
          group: gettext("Steps"),
          node: id,
          field: "tools",
          message: gettext("This step gives a stranger's words to an agent with tools"),
          detail:
            gettext(
              "It reads words from outside the site ({$doors}). So a person is asked before each of its tools that changes something or reaches outside, at every level. When those words start the run, its tools read only what a signed-out visitor may.",
              doors: Said.doors(marks)
            ),
          suggestion:
            gettext(
              "Sort the words first with a step that has no tools, such as Classify, and give the agent its answer. Or take off the tools it does not need."
            ),
          fixes: []
        }
  end

  ## What an agent's tools do

  defp tools(agents, people, site_id, ctx) do
    unanswered = nobody_there(agents, people, site_id, ctx)
    outside = Enum.filter(agents, &(&1.outside? and &1.words == [] and picked(&1.settings) != []))
    known = known(unanswered ++ outside, site_id, ctx)
    level = level(ctx)

    for(
      step <- unanswered,
      tool = always_asks(step.settings, known, level),
      do: nobody_finding(step.id, tool)
    ) ++
      for step <- outside,
          [_one | _more] = tools <- [changes_alone(step.settings, known, level)],
          do: outside_finding(step.id, tools)
  end

  defp picked(settings), do: List.wrap(settings["tools"])

  # The tools the steps name, by name, with what they do and what the site decides of a call.
  defp known([], _site_id, _ctx), do: %{}

  defp known(steps, site_id, ctx) do
    rules = Rules.of(site_id, {:workflow, ctx[:actor]})
    named = steps |> Enum.flat_map(&picked(&1.settings)) |> MapSet.new()

    for tool <- Catalog.site_library(site_id),
        MapSet.member?(named, tool.name),
        into: %{},
        do:
          {tool.name,
           %{risk: tool.risk, cap: Rules.verdict(rules, tool, {:workflow, ctx[:actor]}).cap}}
  end

  # The first tool of the step that waits for a person at every call, or nil.
  defp always_asks(settings, known, level),
    do: Enum.find(picked(settings), &asks?(&1, known[&1], settings, level))

  # The tools of the step that change something with nobody asked.
  defp changes_alone(settings, known, level) do
    Enum.filter(picked(settings), fn name ->
      entry = known[name]

      match?(%{cap: :alone}, entry) and entry.risk != :read and
        not asks?(name, entry, settings, level)
    end)
  end

  defp asks?(name, entry, settings, level) do
    name in List.wrap(settings["ask_before"]) or
      (entry != nil and
         (entry.cap == :ask or
            Enum.at(Gate.cells(@kinds[entry.risk] || "read"), level - 1) in [:wait, :unsure]))
  end

  defp outside_finding(id, tools),
    do: %{
      key: "ai-outside-changes-#{id}",
      rule: "ai_outside_changes",
      group: gettext("Steps"),
      node: id,
      field: "tools",
      alone: tools,
      message: gettext("Someone outside may steer what it changes"),
      detail:
        gettext(
          "A start from outside reaches it, so somebody else may write what its model reads. The run acts as the workflow's owner, and these tools change something with nobody asked: {$tools}.",
          tools: Enum.join(tools, ", ")
        ),
      suggestion:
        gettext("Ask a person before them, or take off the ones the step does not need."),
      fixes: [
        %{fix: "ask_before", label: gettext("Ask before them"), run: {__MODULE__, :ask_before}}
      ]
    }

  @doc """
  Runs "Ask before them": every tool the pressed `ai_outside_changes` findings name joins its
  step's `ask_before`, as one History row; a sentence when none stands now. Handed what the
  Audit hands a finding's own fix (`MishkaCmsBuilderWeb.Live.KindAudit.fix/2`).
  """
  @spec ask_before(map()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def ask_before(%{targets: targets, document: document, ctx: ctx}) do
    standing =
      for %{rule: "ai_outside_changes", node: id, alone: tools} <- findings(document, ctx),
          {:node, id} in targets,
          into: %{},
          do: {id, tools}

    ops =
      for %{"id" => id, "settings" => settings} <- Document.to_draft(document)["steps"],
          tools = standing[id],
          do: %{
            kind: :set_data,
            id: id,
            path: ["settings", "ask_before"],
            value: List.wrap(settings["ask_before"]) ++ tools
          }

    case ops do
      [] ->
        {:error, gettext("This is fixed already.")}

      ops ->
        {:ops, ops,
         gettext(
           ".input {$count :number}\n.match $count\none {{Fixed: a step asks before its tools change something}}\n* {{Fixed: {$count} steps ask before their tools change something}}",
           count: length(ops)
         )}
    end
  end

  ## A tool card nobody answers

  # The agent steps whose named answerers are not there.
  defp nobody_there(agents, people, site_id, ctx) do
    asking = with_answerers(agents)
    roles = roles(asking, site_id, ctx[:id])
    Enum.reject(asking, &answered?(&1, people, roles))
  end

  # The agent steps with tools that name who answers their cards.
  defp with_answerers(steps) do
    for %{
          agent?: true,
          settings: %{"tools" => [_one | _more], "answered_by" => [_name | _names]}
        } = step <- steps,
        do: step
  end

  defp answered?(%{settings: %{"answered_by" => names}}, people, roles) do
    Enum.any?(names, fn
      "user:" <> id -> MapSet.member?(people, id)
      "role:" <> role -> MapSet.member?(roles, role)
      _permission -> true
    end)
  end

  ## A card nobody can answer

  # Whether a step that asks a person names people alone: a role or a permission counts as somebody.
  defp people_only?(%{settings: %{"answered_by" => [_name | _names] = names}}),
    do: Enum.all?(names, &match?("user:" <> _id, &1))

  defp people_only?(_names_nobody), do: false

  defp nobody_can(asking, people) do
    for step <- asking, not answered?(step, people, MapSet.new()) do
      %{
        key: "nobody-can-answer-#{step.id}",
        rule: "nobody_can_answer",
        group: gettext("People"),
        node: step.id,
        field: "answered_by",
        message: gettext("Nobody it names can answer"),
        detail:
          gettext(
            "The people under Who answers its cards cannot open Decisions now, so its cards wait for a full admin."
          ),
        suggestion: gettext("Name someone who can open Decisions."),
        fixes: []
      }
    end
  end

  # The accounts named that are of this site, or masters, and can open Decisions to answer.
  defp people(steps, site_id) do
    ids = for "user:" <> id <- names(steps), {:ok, id} <- [Ecto.UUID.cast(id)], do: id

    case ids do
      [] ->
        MapSet.new()

      ids ->
        User
        |> Ash.Query.filter(
          id in ^ids and (site_id == ^site_id or is_nil(site_id)) and
            ^Decisions.People.opens_decisions()
        )
        |> Ash.Query.select([:id])
        |> Ash.read!(authorize?: false, tenant: nil)
        |> MapSet.new(& &1.id)
    end
  end

  # The roles named that a member of the workflow's project answers a card with, asked at once: a
  # role name nobody knows counts as publisher, as a card reads it.
  defp roles(steps, site_id, workflow_id) do
    named = for "role:" <> role <- names(steps), do: role

    case {named, workflow_id} do
      {[], _workflow_id} ->
        MapSet.new()

      {named, id} when is_binary(id) ->
        members =
          ProjectMember
          |> Ash.Query.filter(may_answer == true and exists(project.workflows, id == ^id))
          |> Ash.Query.select([:role])
          |> Ash.read!(tenant: site_id, authorize?: false, page: false)
          |> Enum.map(& &1.role)
          |> Enum.uniq()

        for role <- named,
            answering = ProjectRole.answering(level_of(role), site_id),
            Enum.any?(members, &(&1 in answering)),
            into: MapSet.new(),
            do: role

      # A workflow not saved yet has no project to ask.
      {named, _not_saved} ->
        MapSet.new(named)
    end
  end

  defp level_of(role), do: Enum.find(ProjectRole.roles(), :publisher, &(to_string(&1) == role))

  defp names(steps), do: steps |> Enum.flat_map(& &1.settings["answered_by"]) |> Enum.uniq()

  # The workflow's level, as its session read it.
  defp level(%{token: token}) when is_binary(token) do
    case DocumentSession.fetch(token) do
      {:ok, %{meta: %{level: level}}} when level in 1..4 -> level
      _none -> 2
    end
  end

  defp level(_ctx), do: 2

  defp nobody_finding(id, tool),
    do: %{
      key: "ai-nobody-answers-#{id}",
      rule: "ai_nobody_answers",
      group: gettext("People"),
      node: id,
      field: "answered_by",
      message: gettext("Nobody may approve its tools"),
      detail:
        gettext(
          "{$tool} asks a person at every call, and nobody it names under Who approves its tools can answer.",
          tool: tool
        ),
      suggestion:
        gettext(
          "Name someone of this site who can open Decisions, or leave it empty so the person the run acts as answers."
        ),
      fixes: []
    }
end
