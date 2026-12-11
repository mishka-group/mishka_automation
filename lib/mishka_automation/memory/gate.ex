# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Gate do
  @moduledoc """
  What a memory start needs to know of its site, resolved once and kept as one row a site
  (#142, ADR 0017), so a start reads one ETS row instead of the settings, the limits event and
  the blocklist:

    * `state`: `:off` until a master turned memory runs on for the site
      (`MishkaAutomation.Memory.sites_key/0`), then the site's own memory state, `:on`, `:paused`
      or `:durable` (`MishkaAutomation.Memory.Control.site_state/1`);
    * `at_once`, `per_second` and `node`: the caps of `MishkaAutomation.Settings.Defaults.memory/1`;
    * `max_run_ms`, `max_delay_ms` and `max_input_bytes`;
    * `heap_words`: the most a run's task may hold, from the site's `scripts.max_mb`, and
      `script_ms` and `script_mb`, a Lua script's own limits;
    * `blocks`: the patterns of the site's blocklist (`MishkaAutomation.BlockRule`), and `off`,
      the step types the site turned off (`MishkaAutomation.StepType.off_keys/1`): either refuses
      a start of a plan that holds such a step type;
    * `lua?`: whether Lua scripts are on for the site.

  `row/1` builds a site's row the first time (the settings come from their cache, the blocklist
  and the switched-off step types are a read each), and again 30 seconds later as a net for a change that announced nothing (a limit
  an `"automation:limits"` plugin gives): the one caller that wins the row's time with
  `:ets.select_replace/2` builds it, the others go on with the row they read, so a stale row is
  never built by many at once. A changed setting (`"setting:updated"`) drops a site's row at once
  (`drop/1`, from `MishkaAutomation.Memory.Keeper`); a row being built while a drop came is
  dropped as it is kept, so it never outlives the change it may have missed.

  The table is the Keeper's (`tables/0`).
  """

  alias MishkaAutomation.Settings.Defaults

  @table __MODULE__
  @ttl_ms 30_000

  @typedoc "A site's gate row."
  @type t :: %{
          state: :on | :off | :paused | :durable,
          at_once: pos_integer(),
          per_second: pos_integer(),
          node: pos_integer(),
          max_run_ms: pos_integer(),
          max_delay_ms: non_neg_integer(),
          max_input_bytes: pos_integer(),
          heap_words: pos_integer(),
          script_ms: pos_integer(),
          script_mb: pos_integer(),
          blocks: [String.t()],
          off: MapSet.t(String.t()),
          lua?: boolean()
        }

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ok
  end

  @doc "The gate row of `site_id`: kept, or built now (see the moduledoc)."
  @spec row(String.t()) :: t()
  def row(site_id) do
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(@table, site_id) do
      [{^site_id, row, until}] when until > now -> row
      [{^site_id, row, until}] -> renewed(site_id, row, until, now)
      [] -> put(site_id, now)
    end
  end

  # The one that moves the row's time on builds it; the others keep the row they read.
  defp renewed(site_id, row, until, now) do
    taken =
      :ets.select_replace(@table, [
        {{site_id, :"$1", until}, [], [{{site_id, :"$1", now + @ttl_ms}}]}
      ])

    case taken do
      1 -> put(site_id, now)
      0 -> row
    end
  end

  # A drop that came while the row was built may have been of what it read: the row is then
  # dropped again, so the next start builds it from the change.
  defp put(site_id, now) do
    seen = generation()
    row = build(site_id)
    :ets.insert(@table, {site_id, row, now + @ttl_ms})
    if generation() != seen, do: :ets.delete(@table, site_id)
    row
  end

  defp generation do
    case :ets.lookup(@table, :generation) do
      [{:generation, generation}] -> generation
      [] -> 0
    end
  end

  @doc "Builds the gate row of `site_id` from the settings and the blocklist (one read)."
  @spec build(String.t()) :: t()
  def build(site_id) do
    limits = Defaults.memory(site_id)
    scripts = Defaults.get(site_id).scripts
    mb = max(scripts.max_mb, 16)

    %{
      state: state(site_id),
      at_once: limits.at_once,
      per_second: limits.per_second,
      node: limits.node,
      max_run_ms: limits.max_run_ms,
      max_delay_ms: limits.max_delay_ms,
      max_input_bytes: limits.max_input_kb * 1024,
      heap_words: div(mb * 1_048_576, :erlang.system_info(:wordsize)),
      script_ms: scripts.max_ms,
      script_mb: scripts.max_mb,
      blocks: blocks(site_id),
      off: MapSet.new(MishkaAutomation.StepType.off_keys(site_id)),
      lua?: MishkaAutomation.Script.enabled?(site_id)
    }
  end

  defp state(site_id) do
    case MishkaAutomation.Memory.on?(site_id) do
      true -> MishkaAutomation.Memory.Control.site_state(site_id)
      false -> :off
    end
  end

  defp blocks(site_id) do
    MishkaAutomation.BlockRule
    |> Ash.Query.select([:pattern])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.pattern)
  end

  @doc "Whether the gate row `row` refuses one of the step type keys `types`: off or blocked."
  @spec blocked?(t(), [String.t()]) :: boolean()
  def blocked?(%{off: off, blocks: blocks}, types),
    do: Enum.any?(types, &MapSet.member?(off, &1)) or blocks?(blocks, types)

  defp blocks?([], _types), do: false

  defp blocks?(blocks, types),
    do:
      Enum.any?(types, fn type ->
        Enum.any?(blocks, &MishkaAutomation.BlockRule.blocks?(&1, type))
      end)

  @doc "Drops the row of `site_id`, or of every site with `:all`, so the next start builds it again."
  @spec drop(String.t() | :all) :: true
  def drop(:all) do
    moved()
    :ets.select_delete(@table, [{{:"$1", :_, :_}, [{:"=/=", :"$1", :generation}], [true]}])
    true
  end

  def drop(site_id) do
    moved()
    :ets.delete(@table, site_id)
  end

  defp moved, do: :ets.update_counter(@table, :generation, {2, 1}, {:generation, 0})
end
