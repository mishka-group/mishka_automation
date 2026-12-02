# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.DurableCleanup do
  @moduledoc """
  Deletes the `Jido.Durable` records of a run's pieces once the run has ended (ADR 0005, 0006).
  Jido deletes these itself when it hosts the work (an Agent); when the application hosts it, as
  Automation does, the application must. Nothing starts a piece of an ended run, so no id is asked
  for again; after the delete, starting the same id would run its step again.

  **This calls a Jido internal.** Jido `14424fe4` has no public call to delete a finished
  execution, so this uses `Jido.Persistence.ContinuationStore.register/4` and `collect/3`
  (`@moduledoc false` in Jido), the calls Jido's own Agent host makes. The owner asked the Jido
  author for a public one; swap it in here when it exists. `durable_cleanup_test.exs` fails if
  either call disappears or changes its arity, so a Jido update cannot break this silently.

  ## Telemetry

  `[:mishka_cms, :automation_durable, :deleted]` once per run, with `:site_id` and `:run_id`;
  measurements `:pieces` (how many executions were deleted) and `:failed` (how many Jido
  refused).
  """

  alias Jido.Persistence.ContinuationStore
  alias MishkaAutomation.Engine

  @doc "The Jido internals this module calls, as `{module, function, arity}`."
  @spec internals() :: [{module(), atom(), non_neg_integer()}]
  def internals,
    do: [{ContinuationStore, :register, 4}, {ContinuationStore, :collect, 3}]

  @doc "Deletes the Durable records of `execution_ids` (the `execution_id` of each step run)."
  @spec delete(MishkaAutomation.Run.t(), [String.t()]) :: :ok
  def delete(run, execution_ids) do
    :ok = Engine.ensure_started()
    instance = Engine.instance()
    {:ok, config} = Jido.Persistence.resolve_config(:inherit, instance)
    results = Enum.map(execution_ids, &collect(instance, config, &1))
    failed = Enum.count(results, &(&1 != :ok))

    :telemetry.execute(
      [:mishka_cms, :automation_durable, :deleted],
      %{pieces: length(results) - failed, failed: failed},
      %{site_id: run.site_id, run_id: run.id}
    )

    :ok
  end

  defp collect(instance, config, id) do
    {:ok, ref} = Jido.Durable.ref(instance, id)
    execution = Jido.Durable.Ref.execution_id(ref)
    me = self()
    tag = make_ref()

    with :ok <- ContinuationStore.register(instance, execution, config),
         :ok <- ContinuationStore.collect(instance, execution, fn -> send(me, tag) end) do
      receive do
        ^tag -> :ok
      after
        30_000 -> {:error, :timeout}
      end
    end
  end
end
