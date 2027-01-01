# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Recover do
  @moduledoc """
  The card a failed group's `ask` fallback stops on (`MishkaAutomation.Fallback.Ask`): a person
  answers `again` (the group runs again), `carry_on` (the run goes on, handing the failure on)
  or `stop` (the run fails with the person's note). Nobody answering in time fails the run.
  """

  use MishkaAutomation.StepType,
    key: "recover",
    label: "Ask what to do with a failed group",
    summary: "A person chooses: try the group again, carry on, or stop the run.",
    kind: :human,
    waits: true,
    effect: :none,
    repeat: :harmless,
    outcomes: ["again", "carry_on"],
    settings: MishkaAutomation.StepType.Human

  alias MishkaAutomation.StepType.Human

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "error, retry, try again, fallback, catch"

  @impl MishkaAutomation.StepType
  @doc "Nobody answering in time fails the step."
  def timeout_outcome(_settings), do: :error

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(_params, %{resume: %{"answer" => answer} = resume})
      when answer in ["again", "carry_on"],
      do: {:ok, %{outcome: answer, output: Map.take(resume, ["answer", "note", "by"])}}

  def run(_params, %{resume: %{"answer" => "stop"} = resume}),
    do: {:error, resume["note"] || gettext("A person stopped the run.")}

  def run(_params, %{resume: %{"timeout" => true}}), do: {:error, Human.timed_out()}

  def run(_params, %{resume: _other}),
    do: {:error, gettext("The answer is not again, carry_on or stop.")}

  def run(%{settings: settings} = params, context),
    do:
      {:ok,
       %{wait: %{decision: Human.decision("recover", settings, Map.get(params, :input), context)}}}
end
