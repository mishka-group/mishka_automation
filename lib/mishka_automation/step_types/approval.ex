# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Approval do
  @moduledoc """
  Stops until a person approves or rejects, then follows `approved` or `rejected`. The engine
  resumes it with `%{"answer" => "approved" | "rejected"}`, or `%{"timeout" => true}` when nobody
  answered in time, which ends as `on_timeout` says.
  """

  use MishkaAutomation.StepType,
    key: "approval",
    kind: :human,
    waits: true,
    effect: :none,
    outcomes: ["approved", "rejected"],
    settings: MishkaAutomation.StepTypes.Human

  alias MishkaAutomation.StepTypes.Human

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
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The person's answer."
  def output, do: Output

  @impl MishkaAutomation.StepType
  def label, do: gettext("Ask for approval")

  @impl MishkaAutomation.StepType
  def summary, do: gettext("Stops until a person approves or rejects.")

  @impl MishkaAutomation.StepType
  @doc "An approval asks yes or no, so it carries no form."
  @spec check_settings(Human.t()) :: :ok | {:error, String.t()}
  def check_settings(%{form: nil}), do: :ok
  def check_settings(_settings), do: {:error, gettext("An approval has no form; use a question.")}

  @impl Jido.Action
  def run(%{settings: settings}, %{resume: resume}), do: answer(resume, settings)

  def run(%{settings: settings}, context),
    do: {:ok, %{wait: %{decision: Human.decision("approval", settings, context)}}}

  defp answer(%{"answer" => answer} = resume, _settings) when answer in ["approved", "rejected"],
    do: {:ok, %{outcome: answer, output: Map.take(resume, ["answer", "note", "by"])}}

  defp answer(%{"timeout" => true}, %{on_timeout: "approve"}),
    do: {:ok, %{outcome: "approved", output: %{"timeout" => true}}}

  defp answer(%{"timeout" => true}, %{on_timeout: "reject"}),
    do: {:ok, %{outcome: "rejected", output: %{"timeout" => true}}}

  defp answer(%{"timeout" => true}, _settings), do: {:error, Human.timed_out()}

  defp answer(_resume, _settings),
    do: {:error, gettext("The answer is not approved or rejected.")}
end
