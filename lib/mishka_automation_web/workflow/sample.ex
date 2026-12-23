# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Sample do
  @moduledoc """
  What the Automation pages draw where Automation keeps no record yet: the kind of a step the
  samples stand in for, what a workflow uses (tools, skills, models, knowledge), the checks on its
  steps, the evals of a published version, the evidence for a higher level and the names of a version's checks. Each follows the design's own
  rule from the workflow's lane (`MishkaAutomationWeb.Workflow.Page.lane/1`): a workflow with no
  AI step (`:ai` or `:agent`) uses no skill and no model. Where the design
  shows a number or a name that no record holds yet, the value is a sample worked out from the workflow, so the same workflow always shows the same, and every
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
  # TODO: drop the AI stand-in once the dev samples use AI steps, the others once their step types exist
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

  # TODO: drop these with the stand-in kinds of `kind/1`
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

  @doc "What an AI step asks (its goal, for an agent step), for its drawer; nil for any other step."
  @spec prompt(map(), map()) :: String.t() | nil
  def prompt(_workflow, %{ai: %{"prompt" => prompt}}) when is_binary(prompt) and prompt != "",
    do: prompt

  def prompt(_workflow, _step), do: nil

  ## What it uses

  @doc """
  "What it uses": its tools, skills, models and the knowledge it reads, as four groups; the
  knowledge and the models are the ones the page read
  (`MishkaAutomationWeb.Workflow.Page.knowledge_reads/2`, `MishkaAutomationWeb.Workflow.Page.ai_models/2`).
  """
  @spec uses([map()], [item], [item]) :: [group()]
        when item: %{label: String.t(), href: String.t()}
  def uses(lane, knowledge, models) do
    no_ai = gettext("None. It has no AI step.")
    no_skill = if ai?(lane), do: gettext("None. Its AI steps load no skill."), else: no_ai

    [
      group(:tools, gettext("Tools"), gettext("None. It has no tool step."), true, tools(lane)),
      group(:skills, gettext("Skills"), no_skill, true, skills(lane)),
      group(:models, gettext("Models"), no_ai, false, models(lane, models)),
      group(
        :knowledge,
        gettext("Knowledge it reads"),
        gettext("None. It has no Search Knowledge step."),
        false,
        knowledge
      )
    ]
  end

  defp group(key, label, none, mono?, items),
    do: %{key: key, label: label, none: none, mono?: mono?, items: items}

  # A "Use a CMS tool" step names the Library tool it calls and an agent every tool its model may
  # use, each linked to its Tool page; any other tool step (an HTTP call, an email) names its step
  # type's page.
  defp tools(lane), do: lane |> Enum.flat_map(&tools_of/1) |> Enum.uniq()

  defp tools_of(%{kind: :tool, tool: tool}) when is_binary(tool), do: [library_tool(tool)]

  defp tools_of(%{kind: :tool} = step),
    do: [%{label: "#{tool_family(step.type)}.#{slug(step.name)}", href: tool_href(step.type)}]

  defp tools_of(%{ai: %{"tools" => tools}}) when is_list(tools),
    do: Enum.map(tools, &library_tool/1)

  defp tools_of(_step), do: []

  defp library_tool(name), do: %{label: name, href: Routes.tool_path(name)}

  defp tool_family("http"), do: "web"
  defp tool_family("condition"), do: "cms"
  defp tool_family(type) when is_binary(type), do: type |> String.split(".") |> hd()
  defp tool_family(_type), do: "cms"

  defp tool_href(type) when is_binary(type) and type != "condition",
    do: Routes.step_type_path(type)

  defp tool_href(_type), do: Routes.step_type_path("http")

  # The skills its AI steps may load, by name, each opening its page.
  defp skills(lane) do
    for %{ai: %{"skills" => skills}} <- lane,
        slug <- List.wrap(skills),
        uniq: true,
        do: %{label: slug, href: Routes.skill_path(slug)}
  end

  # The models its AI steps ask, read by the tab, with what a coding agent runs on.
  # TODO: name the coding agent a step runs on once coding agent steps exist
  defp models(lane, models) do
    case Enum.any?(lane, &(&1.kind == :agent)) do
      true -> models ++ [%{label: "Claude Code", href: Routes.settings_path()}]
      false -> models
    end
  end

  defp slug(name) do
    name
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "_")
    |> String.trim("_")
  end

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
  def check_count(lane), do: lane |> checks() |> Enum.sum_by(&length(&1.checks))

  @doc "What the \"Sample\" chip over the checks and the eval suite says makes them real."
  @spec why() :: String.t()
  def why, do: gettext("A sample until the checks on a step keep their results.")

  @doc """
  How the evals of a published version went, as the Versions tab's chip: a sample, "12 of 12 passed".
  """
  # TODO: read the eval result each version was published with once a publish runs them (#332)
  @spec version_evals(map(), [map()], non_neg_integer()) :: String.t()
  def version_evals(workflow, lane, index) do
    case ai?(lane) do
      false ->
        gettext("no AI part")

      true ->
        total = 5 + rem(:erlang.phash2(workflow.id), 8)
        passed = if(index == 2, do: total - 1, else: total)
        gettext("{$passed} of {$total} passed", passed: passed, total: total)
    end
  end

  ## A draft's list

  @doc """
  The draft's list as the design draws it for a workflow with an AI step: "Every AI step has a check"
  after `items`, marked `sample?: true`: a Sample chip and no part of the count, since no check runs
  on a step yet. A workflow with no AI step keeps `items` alone.
  """
  # TODO: move it into MishkaAutomation.Workflow.ToDo once checks are stored (#41)
  @spec draft_items([map()], [map()]) :: [map()]
  def draft_items(lane, items) do
    case ai?(lane) do
      true ->
        items ++
          [
            %{
              key: "checks",
              label: gettext("Every AI step has a check"),
              done: false,
              sample?: true
            }
          ]

      false ->
        items
    end
  end
end
