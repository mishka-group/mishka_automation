# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Data do
  @moduledoc """
  What a step reads of its run, in one place. A join keeps a reference to its gate as its output
  (`%{"$branches" => gate_id, "total" => …}`), so the run's row stays small however many items a
  group had (ADR 0005); `resolve/2` puts the merged list in its place, one read per join, so the
  next step maps from it like from any output: one entry per branch or item, in fan-out order,
  each with `key`, `status` (`ok`, `failed`, `skipped`), `output` and `error`. A step a loop kept
  the rounds of (`rounds`) has each round's join reference resolved the same way.

  Beside `input` and `steps`, a step reads `trigger` (`trigger/2`): `trigger.start`, the key of
  the start its run began at, and `trigger.type`, that start's trigger type, so a Choose a path can
  go one way per trigger. It also reads `run` (`run/1`): `run.number`, the run's number in its
  site, which makes a value of this run no other run has (a slug, a file's name).
  """

  alias MishkaAutomation.Branch

  @branches "$branches"

  @doc """
  What a step reads under `trigger` for a run that began at the start `start_key` of
  `definition`: `"start"`, the key, and `"type"`, its trigger's type.
  """
  @spec trigger(MishkaAutomation.Workflow.Definition.t(), String.t()) :: map()
  def trigger(definition, start_key) do
    trigger = MishkaAutomation.Workflow.Definition.trigger(definition, start_key)
    %{"start" => start_key, "type" => trigger && trigger.type}
  end

  @doc "What a step reads under `run`: `\"number\"`, the run's number in its site, counted from 1; 0 for a trial."
  @spec run(MishkaAutomation.Run.t()) :: map()
  def run(%{number: number}), do: %{"number" => number || 0}

  @doc "The key of a join's reference to its gate."
  @spec branches() :: String.t()
  def branches, do: @branches

  @doc "The steps' outcomes as a step reads them: every join's reference resolved to its list."
  @spec resolve(map(), keyword()) :: map()
  def resolve(steps, opts) do
    Map.new(steps, fn {id, step} -> {id, resolved(step, opts)} end)
  end

  # A join's answer, and each round a loop kept of it, read as their lists: the last round is the
  # step's own answer, so each gate is read once.
  defp resolved(%{"rounds" => [_ | _] = rounds} = step, opts) do
    read = Enum.map(rounds, &resolved(&1, opts))
    %{step | "rounds" => read, "output" => List.last(read)["output"]}
  end

  defp resolved(%{"output" => %{@branches => gate_id}} = step, opts),
    do: Map.put(step, "output", merged(gate_id, opts))

  defp resolved(step, _opts), do: step

  @doc "A gate's branches as the join's list."
  @spec merged(String.t(), keyword()) :: [map()]
  def merged(gate_id, opts) do
    Branch
    |> Ash.Query.for_read(:of_gate, %{gate_id: gate_id}, opts)
    |> Ash.read!()
    |> Enum.flat_map(&entries/1)
  end

  defp entries(%{chunk: true, output: %{"items" => items}}), do: items

  defp entries(%{chunk: true, item: %{"values" => values, "from" => from}} = branch) do
    for {_value, index} <- Enum.with_index(values, from),
        do: %{
          "key" => Integer.to_string(index),
          "status" => status(branch.state),
          "output" => nil,
          "error" => nil
        }
  end

  defp entries(branch) do
    [
      %{
        "key" => branch.key,
        "status" => status(branch.state),
        "output" => branch.output,
        "error" => branch.error
      }
    ]
  end

  defp status(:succeeded), do: "ok"
  defp status(:failed), do: "failed"
  defp status(_open_or_skipped), do: "skipped"
end
