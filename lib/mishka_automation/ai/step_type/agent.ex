# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent do
  @moduledoc """
  Agent (`ai.agent`, #260): a model works toward the step's goal with the MCP
  hub's tools the step names, round after round, as the person who started the run and on the
  run's site, until it answers, a cap stops it, or a person says no and it ends.

  The loop is Ash AI's own (`AshAi.ToolLoop`, the #7 spike); the step runs it one piece a turn
  (`MishkaAutomation.AI.StepType.Agent.Turn`), and each turn is a row
  (`MishkaAutomation.AgentTurn`), so a long task is one step whose turns survive a deploy, a
  restart or a card that waits for days (ADR 0043). Each model call is an Automation call
  (`MishkaAutomation.AI.Call.turn/2`): the job's model and its fallback, the budget gate, the
  site's keys and one usage row a turn, by the turn's key, so a turn run again is never counted
  twice.

  ## Tools and who approves them

  `MishkaAutomation.AI.StepType.Agent.Tools` offers the tools and fences each call: the hub's
  rules, the run's level, the step's `ask_before` and the plugins of
  `"automation:ai:tool:before_call"`. A call that asks waits on a Tool review card
  (`MishkaAutomation.AI.StepType.Agent.Review`); the run waits durably, the job ends, and the
  answer goes on with the same conversation: approved, the call runs once, as the run's person;
  rejected, the model is told no and goes on.

  The step itself changes nothing (`effect: :none`): from level 2 on the level gate does not stop
  it as a whole, and gates each of its calls by the tool's effect instead. At level 1 a person says
  yes before the step begins. `effect_of/1` says the widest effect
  its tools may have, for a page that shows it.

  ## Outcomes

  `ok`, `refused` (the model refused), `capped` (a cap stopped it: rounds, tool calls, time or
  cost), `stopped` (a person said no and the model ended) and `no_tools` (the run may use none of
  the tools the step names, so its model was not asked). See
  `MishkaAutomation.AI.StepType.Agent.Turn` for its output.

  In a sandbox try it writes down a sample answer, unless its author picked "Run it for real":
  then it calls the model, and only its read tools run.
  """

  use MishkaAutomation.StepType,
    key: "ai.agent",
    label: "Agent",
    summary: "A model works toward a goal with the tools you pick, asking you when it should.",
    kind: :ai,
    effect: :none,
    repeat: :keyed,
    waits: true,
    lane: :call,
    family: "ai",
    outcomes: ["ok", "refused", "capped", "stopped", "no_tools"],
    failures: ["refused", "capped", "stopped", "no_tools"],
    settings: MishkaAutomation.AI.StepType.Agent.Settings

  alias MishkaAutomation.AI.{Prompt, Step}
  alias MishkaAutomation.AI.StepType.Agent.Turn
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Trust.Gate

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "LLM, assistant, autonomous, tools, MCP"

  defmodule Output do
    @moduledoc "What an Agent step hands on."
    use GuardedStruct

    guardedstruct do
      field :text, String.t(),
        derives: "validate(optional=[string])",
        doc: "What the model wrote last."

      field :turns, integer(), derives: "validate(integer)", doc: "How many turns it took."

      field :tool_calls, integer(),
        derives: "validate(integer)",
        doc: "How many tool calls its model asked for."

      field :capped, String.t(),
        derives: "validate(optional=[string])",
        doc:
          "nil, or the cap that stopped it: rounds, site_rounds (the site's limit was the lower one), tool_calls, time or cost."

      field :answer, map(),
        derives: "validate(optional=[map])",
        doc: "With fields set, the answer it gave, each field also by its own name."

      field :model, String.t(), derives: "validate(optional=[string])", doc: "The model."

      field :fell_back, map(),
        derives: "validate(optional=[map])",
        doc: "nil, or the model it fell back from (`from`) and why (`why`)."

      field :usage, map(),
        derives: "validate(map)",
        doc: "Every turn's tokens and cost, summed."

      field :card, map(),
        derives: "validate(optional=[map])",
        doc: "The chips, evidence and \"Look at it\" a decision card after it shows."

      field :refused, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "True when the model refused to answer."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc:
          "On `refused`: why, in the provider's words. On `no_tools`: which tools were left out, and why."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "A model of the site."
  def need, do: MishkaAutomation.AI.Template.ModelKey.need()

  @impl MishkaAutomation.StepType
  @doc "What it ends with and what its turns cost."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The fields of its answer, each by its own name."
  def outputs_of(settings), do: Helpers.field_values(settings["fields"])

  @impl MishkaAutomation.StepType
  @doc "The fields of its answer, a line each, else the text it ended with."
  def note_text(output), do: Step.note_lines(output["answer"]) || output["text"]

  @impl MishkaAutomation.StepType
  @doc "Which cap stopped it, or why it had no tool."
  def ended_text("capped", %{"capped" => cap}) when is_binary(cap), do: Turn.capped_text(cap)
  def ended_text("no_tools", %{"why" => why}) when is_binary(why), do: why
  def ended_text(_outcome, _output), do: nil

  @impl MishkaAutomation.StepType
  @doc "Its Prompt in the Builder."
  def setup_form, do: MishkaAutomation.AI.Builder.PromptSetup

  @impl MishkaAutomation.StepType
  @doc "Its Prompt, Tools, Skills and Checks in the Builder."
  def inspector, do: MishkaAutomationWeb.AI.StepInspector

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do:
      Map.merge(Step.labels(), %{
        prompt: gettext("The goal"),
        tools: gettext("Tools it may use"),
        ask_before: gettext("Ask me before these tools"),
        rounds: gettext("Most rounds"),
        max_tool_calls: gettext("Most tool calls"),
        max_minutes: gettext("Most minutes"),
        max_cost: gettext("Most cost (US dollars)"),
        answered_by: gettext("Who approves its tools"),
        timeout_hours: gettext("How long a tool card waits (hours)"),
        fields: gettext("The shape of its answer")
      })

  @impl MishkaAutomation.StepType
  @doc "A new step asks the Default job, six rounds at most."
  def seed,
    do: %{
      "job" => "default",
      "max_tokens" => 1024,
      "rounds" => 6,
      "max_tool_calls" => 20,
      "max_minutes" => 10,
      "tools" => []
    }

  @impl MishkaAutomation.StepType
  @doc "Every tool it asks before must be one of its tools."
  def check_settings(%{tools: tools, ask_before: ask_before}) do
    case ask_before -- tools do
      [] -> :ok
      [name | _more] -> {:error, gettext("\"{$tool}\" is not one of its tools.", tool: name)}
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The goal as it would be sent, with the model it names and its tools."
  def preview(settings, context) do
    settings
    |> Step.preview(context, Prompt.system(settings, nil))
    |> Map.merge(%{"tools" => settings.tools, "rounds" => settings.rounds})
  end

  @impl MishkaAutomation.StepType
  @doc "A like-real answer, so the steps after it read its text in the sandbox."
  def sample(_settings, _context),
    do: %{
      "text" => gettext("A sample answer: the agent writes here in a real run."),
      "turns" => 0,
      "tool_calls" => 0,
      "capped" => nil,
      "model" => "sample",
      "fell_back" => nil,
      "usage" => %{"tokens_in" => 0, "tokens_out" => 0, "cost" => nil}
    }

  @impl MishkaAutomation.StepType
  @doc "Run it for real calls the model and spends; only its read tools run."
  def sandbox_warnings(_settings, %{sandbox: "run"} = context),
    do:
      Step.sandbox_warnings(context) ++
        [
          gettext(
            "In a sandbox try only its read tools run; a tool that changes something is told no."
          )
        ]

  def sandbox_warnings(_settings, context), do: Step.sandbox_warnings(context)

  @impl MishkaAutomation.StepType
  @doc """
  The widest effect its tools may have on `site_id` (`MishkaAutomation.Tools.of/2`): `:none` for
  reads only, else `:undoable`, `:outside` or `:permanent`. The step's own effect stays `:none`;
  each call is gated by its tool's.
  """
  def reach_of(settings, site_id) do
    settings
    |> tools()
    |> Enum.map(&Tools.of(&1, site_id))
    |> Enum.reject(& &1.missing?)
    |> Enum.map(&Tools.effect/1)
    |> Enum.reduce(:none, &Gate.widest/2)
  end

  defp tools(%{tools: names}), do: names || []
  defp tools(%{"tools" => names}), do: names || []
  defp tools(_none), do: []

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "From outside when it has a tool of an outside server: what that answered may be in its text."
  def words_of(settings, _answer) do
    case Enum.any?(tools(settings), &match?("outside:" <> _tool, &1)) do
      true -> :outside
      false -> :passes
    end
  end

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with :call <- Step.sandbox(__MODULE__, settings, data, context, "ok") do
      Turn.run(settings, data, context)
    end
  end
end
