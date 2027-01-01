# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Classify do
  @moduledoc """
  Classify (`ai.classify`, #259): one call that picks one of the step's `labels` (each a
  `key` and what it `means`), with why and how sure it is, as typed output whose `label` may only
  be one of the keys (and `unsure` when the step allows it). The step goes on by the label: each
  label is an outcome of its own (`c:MishkaAutomation.StepType.outcomes_of/1`), so the Builder
  offers one pipe per label and a workflow branches on it, beside `unsure` and `refused`.

  An answer whose label is not one of the keys, or whose sureness is not from 0 to 100, is asked
  once more with what was wrong; a second such answer takes `unsure` when the step allows it or reads
  words from outside (`MishkaAutomation.Guard.Reader`), and fails the step otherwise. When the provider asks to slow down on that second call, the first
  answer is kept over the wait and the woken step asks only the second
  (`MishkaAutomation.AI.Step.ask/4`).

  Its output: `label`, `why`, `confidence` (0 to 100), beside `model`, `fell_back`, `usage` and
  `card` (`MishkaAutomation.AI.Step`). It changes nothing, spends, sends its key and may wait on
  a slow-down, as Generate (`MishkaAutomation.AI.StepType.Generate`) does.
  """

  use MishkaAutomation.StepType,
    key: "ai.classify",
    label: "Classify",
    summary: "Asks a model which of your labels fits, and goes on by the label.",
    kind: :ai,
    effect: :none,
    repeat: :keyed,
    waits: true,
    lane: :call,
    family: "ai",
    outcomes: ["unsure", "refused"],
    failures: ["refused"],
    settings: MishkaAutomation.AI.StepType.Classify.Settings

  alias MishkaAutomation.AI.{Call, Picture, Prompt, Step}

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "LLM, label, sort, route, category, sentiment"

  @own ["unsure", "refused", "error"]

  defmodule Settings do
    @moduledoc """
    What a Classify step asks: the shared settings
    (`MishkaAutomation.AI.StepType.CallFields`), its `labels` and whether the model may answer
    `unsure`.
    """
    use GuardedStruct,
      fragments: [
        MishkaAutomation.AI.StepType.CallFields,
        MishkaAutomation.AI.StepType.OwnAgentFields,
        MishkaAutomation.AI.StepType.PictureFields,
        MishkaAutomation.AI.StepType.PromptFields
      ]

    guardedstruct authorized_fields: true do
      sub_field :labels, list(struct()), structs: true, authorized_fields: true do
        field :key, String.t(),
          enforce: true,
          derives:
            "sanitize(trim, downcase) validate(string, max_len=40, regex=^[a-z][a-z0-9_]*$)"

        field :means, String.t(),
          enforce: true,
          derives: "sanitize(trim) validate(string, not_empty, max_len=300)"
      end

      field :unsure, boolean(),
        default: true,
        derives: "validate(boolean)",
        doc: "Whether the model may answer `unsure` when no label fits."
    end
  end

  defmodule Answer do
    @moduledoc """
    The typed answer the model is asked for, read by `Jido.Joi.from/2`: a label, why, and how
    sure it is from 0 to 100. Which labels it may be is added to the schema per step.
    """
    use GuardedStruct

    guardedstruct do
      field :label, String.t(), enforce: true, derives: "validate(string)"
      field :why, String.t(), enforce: true, derives: "validate(string)"
      field :confidence, integer(), enforce: true, derives: "validate(integer)"
    end
  end

  defmodule Output do
    @moduledoc "What a Classify step hands on."
    use GuardedStruct

    guardedstruct do
      field :label, String.t(),
        derives: "validate(string)",
        doc: "The label it picked, or unsure."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why, in the model's words."

      field :confidence, integer(),
        derives: "validate(optional=[integer])",
        doc: "How sure it is, from 0 to 100."

      field :model, String.t(),
        derives: "validate(optional=[string])",
        doc: "The model that answered."

      field :fell_back, map(),
        derives: "validate(optional=[map])",
        doc: "nil, or the model it fell back from (`from`) and why (`why`)."

      field :usage, map(),
        derives: "validate(optional=[map])",
        doc: "tokens_in, tokens_out, cache_read, cache_write, reasoning and cost (US dollars)."

      field :card, map(),
        derives: "validate(optional=[map])",
        doc: "The chips, evidence and \"Look at it\" a decision card after it shows."

      field :refused, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "True when the model refused to answer."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "A model of the site."
  def need, do: MishkaAutomation.AI.Template.ModelKey.need()

  @impl MishkaAutomation.StepType
  @doc "The label, why and how sure, and what the call cost."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The label it picked, and why."
  def note_text(output),
    do: [output["label"], output["why"]] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join("\n")

  @impl MishkaAutomation.StepType
  @doc "One outcome per label, then `unsure` when it may answer so, then `refused`."
  def outcomes_of(settings) do
    settings
    |> keys()
    |> Kernel.++(if unsure?(settings), do: ["unsure"], else: [])
    |> Kernel.++(["refused"])
  end

  defp keys(%{labels: labels}) when is_list(labels), do: Enum.flat_map(labels, &key/1)
  defp keys(%{"labels" => labels}) when is_list(labels), do: Enum.flat_map(labels, &key/1)
  defp keys(_settings), do: []

  defp key(%{key: key}) when is_binary(key) and key != "", do: [key]
  defp key(%{"key" => key}) when is_binary(key) and key != "", do: [key]
  defp key(_label), do: []

  defp unsure?(%{unsure: false}), do: false
  defp unsure?(%{"unsure" => false}), do: false
  defp unsure?(_settings), do: true

  @impl MishkaAutomation.StepType
  @doc "What each of its `labels` must hold."
  def row_words do
    %{
      labels:
        gettext(
          "Each label needs a key of small letters, digits and _ that starts with a letter, at most 40 long. \"What it means\" is required too, at most 300 letters."
        )
    }
  end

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
        labels: gettext("The labels it picks from"),
        unsure: gettext("May answer unsure")
      })

  @impl MishkaAutomation.StepType
  @doc "A new step asks the Default job, a few hundred tokens at most."
  def seed, do: %{"job" => "default", "max_tokens" => 300}

  @impl MishkaAutomation.StepType
  @doc "Two labels at least, each key its own and none a name the step keeps for itself."
  def check_settings(settings) do
    keys = keys(settings)

    cond do
      Enum.count_until(keys, 2) < 2 ->
        {:error, gettext("Give it two labels at least.")}

      keys != Enum.uniq(keys) ->
        {:error, gettext("Each label has its own key.")}

      Enum.any?(keys, &(&1 in @own)) ->
        {:error, gettext("A label may not be named {$names}.", names: Enum.join(@own, ", "))}

      true ->
        Picture.check(settings)
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The prompt as it would be sent, with its labels."
  def preview(settings, context), do: Step.preview(settings, context, system(settings))

  @impl MishkaAutomation.StepType
  @doc "A like-real answer: its first label, so the sandbox follows that pipe."
  def sample(settings, _context),
    do: %{
      "label" => first(settings),
      "why" => gettext("A sample answer: the model says why here in a real run."),
      "confidence" => 80,
      "model" => "sample",
      "fell_back" => nil,
      "usage" => %{"tokens_in" => 0, "tokens_out" => 0, "cost" => nil}
    }

  defp first(settings) do
    case keys(settings) do
      [key | _rest] -> key
      [] -> "unsure"
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Run it for real calls the model and spends."
  def sandbox_warnings(_settings, context), do: Step.sandbox_warnings(context)

  @doc """
  The system prompt of a step with `settings`: the task, each label with what it means, then the
  step's instructions. It names no value of the run, so every run of the step sends it the same.
  """
  @spec system(struct()) :: String.t()
  def system(settings) do
    listed = Enum.map_join(settings.labels || [], "\n", &"- #{&1.key}: #{&1.means}")

    unsure =
      if settings.unsure,
        do: gettext("When no label fits, answer the label unsure."),
        else: gettext("Always pick one of the labels.")

    task =
      gettext(
        "Sort the user's message under one of these labels. Answer the label's key, why in one sentence, and how sure you are from 0 to 100."
      )

    Prompt.system(settings, Enum.join([task <> " " <> unsure, listed], "\n\n"))
  end

  @doc """
  The JSON schema of the answer of a step with `settings`: `Answer`, its label one of the keys.
  Its sureness is checked from 0 to 100 by `checked/2`, not in the schema: Anthropic's output
  format refuses `minimum` and `maximum` on an integer.
  """
  @spec schema(struct()) :: map()
  def schema(settings) do
    {:ok, read} = Jido.Joi.from(Jido.Joi.GuardedStruct, Answer)
    allowed = outcomes_of(settings) -- ["refused"]

    read
    |> Jido.Joi.to_json_schema()
    |> put_in([:properties, :label], %{type: :string, enum: allowed})
  end

  @doc """
  `object` (the model's answer) checked: `{:ok, answer}` with a label of the step and a sureness
  from 0 to 100, else `{:error, sentences}`.
  """
  @spec checked(map(), struct()) :: {:ok, map()} | {:error, [String.t()]}
  def checked(object, settings) do
    allowed = outcomes_of(settings) -- ["refused"]

    with {:ok, %Answer{} = answer} <- Step.built(Answer.builder(object)),
         true <-
           answer.label in allowed ||
             {:error,
              [gettext("label must be one of:") <> " " <> Enum.join(allowed, ", ") <> "."]},
         true <-
           answer.confidence in 0..100 ||
             {:error, [gettext("confidence must be from 0 to 100.")]} do
      {:ok, %{"label" => answer.label, "why" => answer.why, "confidence" => answer.confidence}}
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Its run goes on without it, so an own agent's task is stopped."
  defdelegate outside_closed(task_id, site_id), to: MishkaAutomation.Coding.Step.Job, as: :drop

  @impl MishkaAutomation.StepType
  @doc "Which machine has an own agent's task, and the task's page."
  defdelegate outside_told(task_ids, site_id), to: MishkaAutomation.Coding.Step.Job, as: :told

  @impl MishkaAutomation.StepType
  @doc "Its label, one of its own, and how sure it is."
  def typed(settings) do
    %{
      "label" => %{"label" => outcomes_of(settings) -- ["refused"]},
      "confidence" => %{"number" => [0, 100]}
    }
  end

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with :call <- Step.sandbox(__MODULE__, settings, data, context, first(settings)),
         request =
           Step.request(settings, data, context, system(settings), schema: schema(settings)),
         {:ok, request} <- Picture.put(request, settings, data, context) do
      kept = Step.kept(context)

      # A reader of words from outside may always say that it is not sure.
      unsure? = settings.unsure or request[:reader] == true

      request
      |> Step.ask(&Call.object/1, kept, [])
      |> sorted(request, %{settings | unsure: unsure?}, kept, [])
      |> Step.finish(context)
    end
  end

  defp sorted({:ok, answer}, request, settings, kept, before) do
    answers = before ++ [answer]
    object = Step.object_of(answer)

    case {checked(object, settings), before, settings.unsure} do
      {{:ok, picked}, _first, _unsure} ->
        {:done, picked["label"], picked, answers, answer_card(answers, picked)}

      {{:error, sentences}, [], _unsure} ->
        said = Enum.join([gettext("Your answer did not fit, answer again:") | sentences], " ")

        request
        |> Step.again(object, said)
        |> Step.ask(&Call.object/1, kept, answers)
        |> sorted(request, settings, kept, answers)

      {{:error, sentences}, _again, true} ->
        picked = %{"label" => "unsure", "why" => Enum.join(sentences, "; "), "confidence" => 0}
        {:done, "unsure", picked, answers, answer_card(answers, picked)}

      {{:error, sentences}, _again, false} ->
        {:error,
         gettext("The model's answer did not fit twice: {$errors}.",
           errors: Enum.join(sentences, "; ")
         )}
    end
  end

  defp sorted(other, _request, _settings, _kept, _before), do: other

  defp answer_card(answers, picked) do
    sure = gettext("{$n}% sure", n: picked["confidence"])
    tone = if picked["confidence"] >= 60, do: "ok", else: "warn"

    Step.card(
      answers,
      [picked["label"], sure],
      [%{"text" => gettext("Label"), "value" => Step.short(picked["label"]), "tone" => tone}],
      %{"label" => gettext("Why"), "text" => Step.short(picked["why"] || "", 20_000)}
    )
  end
end
