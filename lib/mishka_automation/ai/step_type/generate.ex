# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Generate do
  @moduledoc """
  Generate (`ai.generate`, #259): one call to the model of the step's job, or of the
  model it names, with its instructions first and its prompt, filled from the run, last
  (`MishkaAutomation.AI.Prompt`), and the `picture` it looks at before that, when it names one
  (`MishkaAutomation.AI.Picture`). It goes on as `ok` with the model's `text`, or as `refused`
  when the model refused and the job's fallback did too.

  Its output: `text`, `model` (the one that answered), `fell_back` (nil, or the model it fell
  back from and why), `usage` (tokens and cost) and `card` (what a decision card after it shows).
  A later step reads `{{steps.<id>.output.text}}`; a Lua script `input().steps.<id>.output.text`.

  It changes nothing (`effect: :none`) but spends, so a sandbox run writes it down with a sample
  answer unless its author picked "Run it for real". It sends the step's key
  (`repeat: :keyed`): it runs as a Durable piece, and a crash after the call reads the saved
  answer instead of calling again. A provider that asks it to slow down puts it in a timer wait
  (`waits: true`). `MishkaAutomation.AI.Step` says how each answer is read.
  """

  use MishkaAutomation.StepType,
    key: "ai.generate",
    label: "Generate",
    summary: "Asks a model to write: a draft, a summary, a reply.",
    kind: :ai,
    effect: :none,
    repeat: :keyed,
    waits: true,
    lane: :call,
    family: "ai",
    outcomes: ["ok", "refused"],
    failures: ["refused"],
    settings: MishkaAutomation.AI.StepType.Generate.Settings

  alias MishkaAutomation.AI.{Call, Picture, Prompt, Step}

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by,
    do:
      "LLM, GPT, Claude, prompt, write, summarize, translate, rewrite, chat, describe a picture, alt text"

  defmodule Settings do
    @moduledoc """
    What a Generate step asks (`MishkaAutomation.AI.StepType.CallFields`): its job or
    model, effort, instructions, prompt, output cap and skills.
    """
    use GuardedStruct,
      fragments: [
        MishkaAutomation.AI.StepType.CallFields,
        MishkaAutomation.AI.StepType.OwnAgentFields,
        MishkaAutomation.AI.StepType.PictureFields,
        MishkaAutomation.AI.StepType.PromptFields
      ]

    guardedstruct authorized_fields: true do
    end
  end

  defmodule Output do
    @moduledoc "What a Generate step hands on."
    use GuardedStruct

    guardedstruct do
      field :text, String.t(), derives: "validate(string)", doc: "What the model wrote."
      field :model, String.t(), derives: "validate(string)", doc: "The model that answered."

      field :fell_back, map(),
        derives: "validate(optional=[map])",
        doc: "nil, or the model it fell back from (`from`) and why (`why`)."

      field :usage, map(),
        derives: "validate(map)",
        doc: "tokens_in, tokens_out, cache_read, cache_write, reasoning and cost (US dollars)."

      field :card, map(),
        derives: "validate(optional=[map])",
        doc: "The chips, evidence and \"Look at it\" a decision card after it shows."

      field :files_read, list(String.t()),
        derives: "validate(optional=[list])",
        doc: "The files of its skills the model asked for, when it asked for one."

      field :refused, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "True when the model refused to answer."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "On `refused`: why, in the provider's words."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "A model of the site."
  def need, do: MishkaAutomation.AI.Template.ModelKey.need()

  @impl MishkaAutomation.StepType
  @doc "What it writes and what the call cost."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "Its Prompt in the Builder."
  def setup_form, do: MishkaAutomation.AI.Builder.PromptSetup

  @impl MishkaAutomation.StepType
  @doc "Its Prompt, Tools, Skills and Checks in the Builder."
  def inspector, do: MishkaAutomationWeb.AI.StepInspector

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: Step.labels()

  @impl MishkaAutomation.StepType
  @doc "A new step asks the Default job, a thousand tokens at most."
  def seed, do: %{"job" => "default", "max_tokens" => 1024}

  @impl MishkaAutomation.StepType
  @doc "A picture it looks at goes to a model of the site, never to a coding agent."
  defdelegate check_settings(settings), to: Picture, as: :check

  @impl MishkaAutomation.StepType
  @doc "The prompt as it would be sent: the model it names, the system prompt and the filled prompt."
  def preview(settings, context),
    do: Step.preview(settings, context, Prompt.system(settings, nil))

  @impl MishkaAutomation.StepType
  @doc "A like-real answer, so the steps after it read its text in the sandbox."
  def sample(_settings, _context),
    do: %{
      "text" => gettext("A sample answer: the model writes here in a real run."),
      "model" => "sample",
      "fell_back" => nil,
      "usage" => %{"tokens_in" => 0, "tokens_out" => 0, "cost" => nil}
    }

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "Run it for real calls the model and spends."
  def sandbox_warnings(_settings, context), do: Step.sandbox_warnings(context)

  @impl MishkaAutomation.StepType
  @doc "Its run goes on without it, so an own agent's task is stopped."
  defdelegate outside_closed(task_id, site_id), to: MishkaAutomation.Coding.Step.Job, as: :drop

  @impl MishkaAutomation.StepType
  @doc "Which machine has an own agent's task, and the task's page."
  defdelegate outside_told(task_ids, site_id), to: MishkaAutomation.Coding.Step.Job, as: :told

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with :call <- Step.sandbox(__MODULE__, settings, data, context, "ok"),
         request = Step.request(settings, data, context, Prompt.system(settings, nil)),
         {:ok, request} <- Picture.put(request, settings, data, context) do
      request
      |> Step.ask(&Call.text/1, Step.kept(context), [])
      |> written()
      |> Step.finish(context)
    end
  end

  defp written({:ok, answer}) do
    card =
      Step.card([answer], [], [], %{
        "label" => gettext("What it wrote"),
        "text" => long(answer.text)
      })

    {:done, "ok", %{"text" => answer.text}, [answer], card}
  end

  defp written(other), do: other

  defp long(text), do: String.slice(text, 0, 20_000)
end
