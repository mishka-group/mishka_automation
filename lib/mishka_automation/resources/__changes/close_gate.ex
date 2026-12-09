# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CloseGate do
  @moduledoc """
  After a gate counted a branch (`MishkaAutomation.StepRun :count_branch`, an atomic
  `UPDATE … RETURNING`), it asks the gate's rules what to do with the counts the database answered
  (`decide/2`): close the gate (`:close_gate`), or keep it open and free the ended branch's slot
  (`:slot_freed`), so the next pending branch of its window starts. The finisher holds the gate's
  row lock until its transaction ends, so the next one reads the counters fresh and sees
  `closed_at` set: exactly one finisher closes a gate.

  ## How the gate decides

  The gate keeps the keys of its join rule (`MishkaAutomation.JoinRule`) and failure rule
  (`MishkaAutomation.FailureRule`), found through `MishkaAutomation.Plugins`. With the counts
  `%{total, needed, ok, refused, failed, open}`:

  1. a branch failed and the failure rule's `on_failed/2` answers `:close`: closes as failed;
  2. the join rule's `met?/2`: closes as succeeded;
  3. no branch is open, or the join rule's `lost?/2` says it can never be met: closes as the join
     rule's `unmet/2` (`:succeeded` when it has none);
  4. otherwise it stays open.

  A rule no plugin offers any more (turned off mid-run) is replaced by `all` or `fail`.

  ## Telemetry

  `[:mishka_cms, :automation_gate, :rule_missing]` when that happens, with `:site_id`, `:gate_id`
  and the missing `:key`.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.{FailureRule, JoinRule, Plugins}

  alias MishkaAutomation.Engine.Signals

  @impl true
  def change(changeset, _opts, _context) do
    failed_now = Ash.Changeset.get_argument(changeset, :failed) > 0

    Ash.Changeset.after_action(changeset, fn changeset, gate ->
      gate
      |> decide(failed_now)
      |> then_close(gate, changeset)
    end)
  end

  @doc "How the gate closes now (`:succeeded` or `:failed`), or nil while it stays open."
  @spec decide(map(), boolean()) :: :succeeded | :failed | nil
  def decide(gate, failed_now) do
    counts = %{
      total: gate.branches_total,
      needed: gate.branches_needed,
      ok: gate.branches_ok,
      refused: gate.branches_refused,
      failed: gate.branches_failed,
      open: gate.branches_total - gate.branches_ok - gate.branches_failed
    }

    failure = rule(:failure_rules, gate.on_failure, FailureRule.Fail, gate)
    join = rule(:join_rules, gate.join, JoinRule.All, gate)
    join_options = options(gate, "join")

    cond do
      failed_now and failure.on_failed(counts, options(gate, "failure")) == :close -> :failed
      join.met?(counts, join_options) -> :succeeded
      counts.open <= 0 -> unmet(join, counts, join_options)
      lost?(join, counts, join_options) -> unmet(join, counts, join_options)
      true -> nil
    end
  end

  defp lost?(join, counts, options),
    do: function_exported?(join, :lost?, 2) and join.lost?(counts, options)

  defp options(%{rule_options: %{} = options}, key), do: Map.get(options, key) || %{}
  defp options(_gate, _key), do: %{}

  defp unmet(join, counts, options) do
    case function_exported?(join, :unmet, 2) do
      true -> join.unmet(counts, options)
      false -> :succeeded
    end
  end

  defp rule(kind, key, fallback, gate) do
    case Plugins.fetch(kind, key) do
      {:ok, module} ->
        module

      :error ->
        :telemetry.execute([:mishka_cms, :automation_gate, :rule_missing], %{}, %{
          site_id: gate.site_id,
          gate_id: gate.id,
          key: key
        })

        fallback
    end
  end

  defp then_close(_closed_as, %{closed_at: closed_at} = gate, _changeset)
       when not is_nil(closed_at),
       do: {:ok, gate}

  defp then_close(nil, gate, changeset) do
    with :ok <- Ash.Signals.emit(changeset, Signals, :slot_freed, %{gate_id: gate.id}) do
      {:ok, gate}
    end
  end

  defp then_close(closed_as, gate, _changeset) do
    gate
    |> Ash.Changeset.for_update(:close_gate, %{closed_as: closed_as, closed_reason: :rule},
      tenant: gate.site_id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.update()
  end
end
