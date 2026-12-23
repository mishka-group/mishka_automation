# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Gates do
  @moduledoc """
  Asks the gates of a suite (`MishkaAutomation.Evals.Gate`) what a run means, and lets each act on
  its answer (#328). Only a run that finished opens or stops anything: what a gate says of one that
  was stopped, that ended early or could not run is kept as `:not_checked`, with how far it came,
  and so is what a gate that failed did not say. A gate with no change that waits keeps nothing.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{EvalRun, Evals, Events, Plugins}
  alias MishkaAutomation.Helpers.Chain

  @said [:open, :warn, :stop, :not_checked]

  @doc "What each gate of `subject` says of `run`, in the shape a run keeps it."
  @spec decide(EvalRun.t(), String.t()) :: %{String.t() => map()}
  def decide(run, subject) do
    for gate <- Evals.parts(:eval_gates, subject),
        {said, why} <- [asked(gate, run)],
        into: %{},
        do: {Plugins.key(gate), %{"said" => to_string(said), "why" => why}}
  end

  defp asked(gate, run) do
    case Chain.attempt(Events.eval_gates(), gate, fn -> gate.decide(run) end, &answer?/1) do
      {:ok, :not_mine} -> :not_mine
      {:ok, {said, why}} -> held(run, said, why)
      :failed -> {:not_checked, failed(gate)}
    end
  end

  defp answer?(:not_mine), do: true
  defp answer?({said, why}), do: said in @said and is_binary(why)
  defp answer?(_other), do: false

  defp held(%{state: :done}, said, why), do: {said, why}
  defp held(run, _said, _why), do: {:not_checked, how_far(run)}

  defp failed(gate),
    do:
      plain("default", gettext_noop("Not checked: the gate {$gate} failed."), gate: inspect(gate))

  @doc "How far `run`, which did not finish, came, in one sentence."
  @spec how_far(EvalRun.t()) :: String.t()
  def how_far(%{done: done, cases: cases, failure: failure}) do
    [
      plain("default", gettext_noop("Not checked: it ended after {$done} of {$cases}."),
        done: done,
        cases: cases
      ),
      failure
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  @doc "Lets each gate that said something of `run`, a run as it is kept, act on it."
  @spec settle(EvalRun.t(), String.t()) :: :ok
  def settle(run, subject) do
    for gate <- Evals.parts(:eval_gates, subject),
        %{"said" => said, "why" => why} <- [run.gates[Plugins.key(gate)]],
        function_exported?(gate, :settle, 2) do
      act = fn -> gate.settle(run, {Enum.find(@said, &(to_string(&1) == said)), why}) end
      Chain.attempt(Events.eval_gates(), gate, act, fn _answer -> true end)
    end

    :ok
  end
end
