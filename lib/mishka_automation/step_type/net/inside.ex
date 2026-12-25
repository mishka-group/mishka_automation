# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Net.Inside do
  @moduledoc """
  The steps of a draft whose own address is plainly inside this network
  (`MishkaAutomation.StepType.Net.fixed_address/1`): a "Call a web address" step and a "Check a web
  address" step at `localhost` or at a private number. Every real run is refused there, so the
  builder's Audit says it on the step (`MishkaAutomationWeb.Builder.Audit`, `inside_address`) and a
  publish is refused with the run's own sentence (`MishkaAutomation.Resources.Changes.Publish`). A
  try is not: it shows what the step answers.

  An address read from the step's data, or one only DNS can answer, is a matter of the run.
  """

  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.StepType.Net

  @typedoc "One step: its `id`, its `name` when it has one, and the sentence the run gives."
  @type found :: %{id: String.t() | nil, name: String.t() | nil, message: String.t()}

  @doc "The steps of `draft` whose address every run would refuse, in their order."
  @spec steps(map() | nil) :: [found()]
  def steps(draft) do
    for %{} = step <- draft |> Draft.get(["steps"]) |> List.wrap(),
        {:error, message} <- [step |> own_address() |> Net.fixed_address()] do
      %{id: Draft.get(step, ["id"]), name: Draft.get(step, ["name"]), message: message}
    end
  end

  defp own_address(step) do
    case {Draft.get(step, ["type"]), Draft.get(step, ["settings", "url_from"])} do
      {"http", _none} -> Draft.get(step, ["settings", "url"])
      {"health_check", from} when from in [nil, ""] -> Draft.get(step, ["settings", "url"])
      _reads_none -> nil
    end
  end
end
