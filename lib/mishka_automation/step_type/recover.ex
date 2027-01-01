# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Recover do
  @moduledoc """
  The card a failed group's `ask` fallback stops on (`MishkaAutomation.Fallback.Ask`): a person
  answers `again` (the group runs again), `carry_on` (the run goes on, handing the failure on)
  or `stop` (the run fails with the person's note). Nobody answering in time fails the run.

  A card of this kind (`decision["kind"]` is `"recover"`) is answered with one of `ways/0` and nothing
  else (`MishkaAutomation.Resources.Validations.AnswerShape`): never approved or rejected. `label/1`
  and `then_line/1` say each way where the card is answered and read.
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

  @ways ~w(again carry_on stop)

  @doc "The answers a card of a failed group takes, as its buttons stand."
  @spec ways() :: [String.t()]
  def ways, do: @ways

  @doc "Whether `decision` is the card of a failed group, which is answered with one of `ways/0`."
  @spec card?(map() | nil) :: boolean()
  def card?(decision), do: is_map(decision) and decision["kind"] == "recover"

  @doc "The way a person answered the card `card`, nil for any other card or one not answered."
  @spec answered(map()) :: String.t() | nil
  def answered(%{decision: %{"kind" => "recover"}, answer: %{"answer" => way}}) when way in @ways,
    do: way

  def answered(_card), do: nil

  @doc "The words of the button of `way`."
  @spec label(String.t()) :: String.t()
  def label("again"), do: gettext("Try it again")
  def label("carry_on"), do: gettext("Carry on")
  def label("stop"), do: gettext("Stop the run")

  @doc "What followed the answer `way`, without the last period."
  @spec then_line(String.t()) :: String.t()
  def then_line("again"), do: gettext("The group is tried again")
  def then_line("carry_on"), do: gettext("The run goes on without the group")
  def then_line("stop"), do: gettext("The run is stopped")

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
