# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Approval do
  @moduledoc """
  Stops until a person approves or rejects, then follows `approved` or `rejected`. The engine
  resumes it with `%{"answer" => "approved" | "rejected"}`, or `%{"timeout" => true}` when nobody
  answered in time, which ends as `on_timeout` says. A person who asks for changes answers
  `%{"answer" => "changes", "back_to" => step_id, "note" => …}`: the step follows `changes`, and
  with no pipe on it the engine sends the run back to that step with the note in the card's output
  (`MishkaAutomation.Engine.Walk`), at most `loops.default` rounds.
  """

  use MishkaAutomation.StepType,
    key: "approval",
    label: "Ask for approval",
    summary: "Stops until a person approves or rejects.",
    kind: :human,
    waits: true,
    effect: :none,
    repeat: :harmless,
    outcomes: ["approved", "rejected", "changes"],
    failures: ["rejected"],
    settings: MishkaAutomation.StepType.Human

  alias MishkaAutomation.StepType.Human

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "review, confirm, human check, sign off, permission"

  defmodule Output do
    @moduledoc "What an approval hands on: the person's answer."
    use GuardedStruct

    guardedstruct do
      field :answer, String.t(),
        derives: "validate(optional=[enum=String[approved::rejected]])",
        doc: "approved or rejected."

      field :note, String.t(), derives: "validate(optional=[string])", doc: "What they wrote."
      field :by, String.t(), derives: "validate(optional=[string])", doc: "Who answered."

      field :timeout, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "True when nobody answered in time."

      field :back_to, String.t(),
        derives: "validate(optional=[string])",
        doc: "On `changes`: the step the run goes back to."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The person's answer."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "Its Setup picks who answers from the site's people (`MishkaAutomation.Builder.AskSetup`)."
  def setup_form, do: MishkaAutomation.Builder.AskSetup

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields: the prompt and the card's own words."
  def labels, do: Human.labels()

  @impl MishkaAutomation.StepType
  @doc """
  An approval is approve or reject, so it asks no fields: with no form, or a form with none, it is
  set up. A form with fields belongs to Ask a question.
  """
  @spec check_settings(Human.t()) :: :ok | {:error, String.t()}
  def check_settings(%{form: %{fields: [_ | _]}}),
    do:
      {:error,
       gettext(
         "An approval is approve or reject and asks no fields; to ask for fields, use Ask a question."
       )}

  def check_settings(_settings), do: :ok

  @impl MishkaAutomation.StepType
  @doc "Nobody answering in time approves, rejects or fails, as `on_timeout` says (`run/2`)."
  def timeout_outcome(%{on_timeout: "approve"}), do: "approved"
  def timeout_outcome(%{on_timeout: "fail"}), do: :error
  def timeout_outcome(_settings), do: "rejected"

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings}, %{resume: resume}), do: answer(resume, settings)

  def run(%{settings: settings} = params, context),
    do:
      {:ok,
       %{
         wait: %{decision: Human.decision("approval", settings, Map.get(params, :input), context)}
       }}

  defp answer(%{"answer" => answer} = resume, _settings) when answer in ["approved", "rejected"],
    do: {:ok, %{outcome: answer, output: Map.take(resume, ["answer", "note", "by"])}}

  defp answer(%{"answer" => "changes", "back_to" => to} = resume, _settings) when is_binary(to),
    do: {:ok, %{outcome: "changes", output: Map.take(resume, ["back_to", "note", "by"])}}

  defp answer(%{"timeout" => true}, %{on_timeout: "approve"}),
    do: {:ok, %{outcome: "approved", output: %{"timeout" => true}}}

  defp answer(%{"timeout" => true}, %{on_timeout: "reject"}),
    do: {:ok, %{outcome: "rejected", output: %{"timeout" => true}}}

  defp answer(%{"timeout" => true}, _settings), do: {:error, Human.timed_out()}

  defp answer(_resume, _settings),
    do: {:error, gettext("The answer is not approved or rejected.")}
end
