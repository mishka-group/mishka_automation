# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.WriteEffects do
  @moduledoc """
  The outbox half of `MishkaAutomation.StepRun`'s `:settle_with_effects` (#140): after the step
  run is settled, in the same transaction, writes each effect its step answered
  (`MishkaAutomation.Effect`), and each a plugin after the step asked for
  (`MishkaAutomation.Engine.Hooks`), under the step's key (`:<n>` added from the second), in one insert,
  of the kind it names, else its step's own type,
  and queues the `:deliver` job of each row that is new. A row whose key is already there (the
  step ran again after a crash) is not written again and gets no second job.
  """

  use Ash.Resource.Change

  require Ash.Expr

  import Ash.Expr, only: [expr: 1]

  @written [:mishka_cms, :automation_effect, :written]
  @engine %{private: %{ash_oban?: true}}

  @impl true
  def change(changeset, _opts, context) do
    effects = Ash.Changeset.get_argument(changeset, :effects) || []

    Ash.Changeset.after_action(changeset, fn _changeset, step_run ->
      with :ok <- write(step_run, effects, context.actor), do: {:ok, step_run}
    end)
  end

  defp write(_step_run, [], _actor), do: :ok

  defp write(step_run, effects, actor) do
    effects
    |> Enum.with_index()
    |> Enum.map(fn {effect, index} ->
      %{
        run_id: step_run.run_id,
        step_run_id: step_run.id,
        kind: Map.get(effect, :kind) || step_run.type,
        key: key(step_run.key, index),
        payload: payload(effect)
      }
    end)
    |> Ash.bulk_create(MishkaAutomation.Effect, :write,
      tenant: step_run.site_id,
      context: @engine,
      upsert?: true,
      upsert_identity: :one_per_key,
      upsert_fields: [],
      upsert_condition: expr(false),
      return_records?: true,
      return_errors?: true,
      stop_on_error?: true,
      sorted?: true,
      transaction: false
    )
    |> queued(step_run, actor)
  end

  defp key(key, 0), do: key
  defp key(key, index), do: "#{key}:#{index + 1}"

  defp payload(%{payload: payload}), do: payload
  defp payload(%{"payload" => payload}), do: payload

  defp queued(%Ash.BulkResult{status: :success, records: written}, step_run, actor) do
    Enum.each(written, &AshOban.run_trigger(&1, :deliver, actor: actor))

    :telemetry.execute(@written, %{count: length(written)}, %{
      site_id: step_run.site_id,
      run_id: step_run.run_id,
      step_run_id: step_run.id,
      kind: step_run.type
    })
  end

  defp queued(%Ash.BulkResult{errors: [error | _rest]}, _step_run, _actor), do: {:error, error}
end
