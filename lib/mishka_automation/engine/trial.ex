# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Trial do
  @moduledoc """
  A trial (#330): a sandbox run that an eval suite makes to grade one of a workflow's examples
  (`MishkaAutomation.Evals.Trial`), `trial_of_id` on the `MishkaAutomation.Run`. The engine walks it as
  any run; only what answers a step differs, and here alone (`stand_in/2`, which
  `MishkaAutomation.Engine.Walk.stand_in/2` and so the chunk lane ask):

    * a step the example answers (`given`, or a page it keeps) answers that;
    * a step with a model asks it for real, since the model's answer is what is graded;
    * a step that only reads something outside its own type's word (a page fetched, a tool that
      reads) runs for real, once: the example keeps its answer for the tries after it
      (`MishkaAutomation.Evals.Trial.reads/2`);
    * a step that changes something, here or elsewhere, is always written down, also one whose
      author picked "Run it for real"; the answer its author gave the sandbox stays its answer;
    * a step that asks a person is answered by the sandbox, or as its author said;
    * a wait goes on at once.

  In the step's context `:trial` holds the id of the workflow that is tried, so a step type may ask
  whether it runs for a trial.
  """

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Trust.Gate

  @doc "The workflow whose suite tries an example with `run`; nil for every other run."
  @spec of(map()) :: String.t() | nil
  def of(%{trial_of_id: id}), do: id
  def of(_run), do: nil

  @doc "What a trial does with `step`, see the moduledoc; nil leaves it to the sandbox."
  @spec stand_in(map(), map()) :: map() | nil
  def stand_in(%{stand_ins: given}, %{"id" => id}) when is_map_key(given, id), do: given[id]

  def stand_in(run, step) do
    case Plugins.fetch(:step_types, step["type"]) do
      {:ok, module} -> module |> Plugins.values() |> instead(step, run.site_id)
      :error -> nil
    end
  end

  defp instead(%{kind: kind}, _step, _site_id) when kind in [:ai, :agent], do: %{"mode" => "run"}
  defp instead(%{kind: :auto, waits: true} = info, _step, _site_id), do: gone_by(info)

  defp instead(_info, step, site_id),
    do: if(reads?(step, site_id), do: %{"mode" => "read"}, else: answer(step["sandbox"]))

  defp gone_by(%{outcomes: [outcome | _rest]}), do: %{"outcome" => outcome, "output" => %{}}

  @doc """
  Whether `step` only reads, though its type can change something: a web request that gets a page, a
  tool that reads. What it reads is not the workflow's own, so an example keeps it. One query for a
  tool of an outside server.
  """
  @spec reads?(map(), String.t()) :: boolean()
  def reads?(%{"type" => type} = step, site_id) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        Plugins.values(module).effect != :none and Gate.of(step, site_id).effect == :none

      :error ->
        false
    end
  end

  defp answer(%{"mode" => "answer"} = choice),
    do: %{"outcome" => choice["outcome"], "output" => choice["output"] || %{}}

  defp answer(_written_down), do: nil
end
