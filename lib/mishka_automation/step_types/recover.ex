# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Recover do
  @moduledoc """
  The card a failed group's `ask` fallback stops on (`MishkaAutomation.Fallbacks.Ask`): a person
  answers `again` (the group runs again), `carry_on` (the run goes on, handing the failure on)
  or `stop` (the run fails with the person's note). Nobody answering in time fails the run.
  """

  use MishkaAutomation.StepType,
    key: "recover",
    kind: :human,
    waits: true,
    effect: :none,
    outcomes: ["again", "carry_on"],
    settings: MishkaAutomation.StepTypes.Human

  alias MishkaAutomation.StepTypes.Human

  @impl MishkaAutomation.StepType
  def label, do: gettext("Ask what to do with a failed group")

  @impl MishkaAutomation.StepType
  def summary, do: gettext("A person chooses: try the group again, carry on, or stop the run.")

  @impl Jido.Action
  def run(_params, %{resume: %{"answer" => answer} = resume})
      when answer in ["again", "carry_on"],
      do: {:ok, %{outcome: answer, output: Map.take(resume, ["answer", "note", "by"])}}

  def run(_params, %{resume: %{"answer" => "stop"} = resume}),
    do: {:error, resume["note"] || gettext("A person stopped the run.")}

  def run(_params, %{resume: %{"timeout" => true}}), do: {:error, Human.timed_out()}

  def run(_params, %{resume: _other}),
    do: {:error, gettext("The answer is not again, carry_on or stop.")}

  def run(%{settings: settings}, context),
    do: {:ok, %{wait: %{decision: Human.decision("recover", settings, context)}}}
end
