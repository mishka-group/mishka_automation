# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Question do
  @moduledoc """
  Stops until a person fills in a form, then follows `answered` with the answer as its output.
  The form is an admin-made `MishkaAutomation.Schema`, and the answer is checked by it: the
  Decisions page checks with the same shape before it sends, and the step checks again, since an
  answer can come from the API too. With no answer in time it follows `timed_out`, or fails when
  `on_timeout` is `fail`. A person who rejects the card (`"answer" => "rejected"`, with their
  words) follows `rejected`, as an approval does, and is not asked again. `timed_out` and
  `rejected` are its failures: a pipe on them is a failure path.

  Its Setup in the Builder (`MishkaAutomation.Builder.AskSetup`) builds the form field by field,
  and a new question starts with one required text field, `answer` (`seed/0`).
  """

  use MishkaAutomation.StepType,
    key: "question",
    label: "Ask a question",
    summary: "Stops until a person fills in a form.",
    kind: :human,
    waits: true,
    effect: :none,
    repeat: :harmless,
    outcomes: ["answered", "timed_out", "rejected"],
    failures: ["timed_out", "rejected"],
    settings: MishkaAutomation.StepType.Human

  alias MishkaAutomation.Schema
  alias MishkaAutomation.StepType.Human
  alias MishkaAutomation.Tools.Handed

  # The kind of a form field's answer; every other type of field answers a text.
  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "form, input, human check, ask a person"

  @kinds %{
    "integer" => "number",
    "float" => "number",
    "boolean" => "true | false",
    "multi_select" => "[…]",
    "list" => "[…]",
    "group" => "{…}"
  }

  @impl MishkaAutomation.StepType
  @doc "Its Setup picks who answers from the site's people (`MishkaAutomation.Builder.AskSetup`)."
  def setup_form, do: MishkaAutomation.Builder.AskSetup

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields: the prompt and the card's own words."
  def labels, do: Human.labels()

  @impl MishkaAutomation.StepType
  def seed do
    %{
      "form" => %{
        "fields" => [
          %{
            "name" => "answer",
            "label" => gettext("Answer"),
            "type" => "text",
            "required" => true
          }
        ]
      }
    }
  end

  @impl MishkaAutomation.StepType
  @doc "A question needs a form with at least one field."
  @spec check_settings(Human.t()) :: :ok | {:error, String.t()}
  def check_settings(%{form: %{fields: [_ | _]}, on_timeout: on_timeout})
      when on_timeout in ["reject", "fail"],
      do: :ok

  def check_settings(%{form: %{fields: [_ | _]}}),
    do: {:error, gettext("A question cannot approve on its own; it times out or fails.")}

  def check_settings(_settings),
    do: {:error, gettext("A question needs a form with at least one field.")}

  @impl MishkaAutomation.StepType
  @doc "Nobody answering in time follows `timed_out`, or fails when `on_timeout` is `fail`."
  def timeout_outcome(%{on_timeout: "fail"}), do: :error
  def timeout_outcome(_settings), do: "timed_out"

  @impl MishkaAutomation.StepType
  @doc "The fields of its form, by name, and what a person who rejects it wrote."
  def outputs_of(%{"form" => %{"fields" => [_ | _] = fields}}) do
    asked =
      for %{"name" => name} = field <- fields, is_binary(name) and name != "" do
        %{name: name, kind: Map.get(@kinds, field["type"], "text"), doc: field["label"]}
      end

    asked ++
      [
        %{name: "note", kind: "text", doc: gettext("On rejected: what they wrote.")},
        %{name: "reason_kind", kind: "text", doc: gettext("On rejected: the reason they picked.")}
      ]
  end

  def outputs_of(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "What the person answered, never who refused or why."
  def card_values(output),
    do: output |> Map.drop(["note", "reason_kind", "by", "timeout"]) |> Handed.ordered()

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings}, %{resume: %{"answer" => answer}}) when is_map(answer) do
    case Schema.cast(settings.form, answer) do
      {:ok, value} -> {:ok, %{outcome: "answered", output: value}}
      {:error, errors} -> {:error, {:invalid_answer, errors}}
    end
  end

  def run(_params, %{resume: %{"answer" => "rejected"} = resume}),
    do: {:ok, %{outcome: "rejected", output: Map.take(resume, ["note", "reason_kind"])}}

  def run(%{settings: %{on_timeout: "fail"}}, %{resume: %{"timeout" => true}}),
    do: {:error, Human.timed_out()}

  def run(_params, %{resume: %{"timeout" => true}}),
    do: {:ok, %{outcome: "timed_out", output: %{}}}

  def run(_params, %{resume: _resume}),
    do: {:error, gettext("The answer is not a filled-in form.")}

  def run(%{settings: settings} = params, context),
    do:
      {:ok,
       %{
         wait: %{decision: Human.decision("question", settings, Map.get(params, :input), context)}
       }}
end
