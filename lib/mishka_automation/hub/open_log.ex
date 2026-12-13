# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OpenLog do
  @moduledoc """
  The call log of an open MCP (#188 stage 7, ADR 0024): counts, not a row for each stranger's
  call, so a crowd cannot fill the database.

    * **Counts.** Each call adds one to a counter in the core's
      `MishkaCmsCore.Runtime.States.RateLimitState` (ETS), by MCP, minute and outcome (`ok`,
      `refused`, `failed`, `slowed`). The first call of a newer minute writes the minute before
      as one `MishkaAutomation.HubCall` row (`tool: "open"`, `reason: "minute"`, the four counts,
      how many of them were written as rows of their own (`written`) and the minute in `args`, the outcome its worst call's: `failed`, else `refused` when any
      was refused or slowed, else `ok`), and the `:flush_open` trigger of `MishkaAutomation.HubMcp` writes the
      last minute of an MCP that went quiet (`flush_quiet/2`). So an open MCP writes at most one
      count row a minute, however many calls it gets.
    * **One row a minute for what an admin must see**: a tool name that is forged or hidden
      (`refused`, reason `not_found`), an action that failed, and a request slowed by a limit,
      each at most once a minute for each MCP, as `MishkaAutomation.Hub.Call` does for a key.

  A row has no client, no person and no address; its arguments are the cut and redacted ones.
  A refused row is one call, and its minute's row counts it too but says so (`written`), so a page
  sums the calls each row stands for (`MishkaAutomation.HubCall`'s `calls`, the minute row's
  counts less `written`) and adds the minute not written yet (`unwritten/2`), never counting rows.
  The counters live in one node's memory: on two nodes each node writes its own rows, and the last
  minute of a node that stops is lost (counts, not money).

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :open, :flushed]` (`flushed_event/0`) when a minute's
      counts were written, with the measurements `:ok`, `:refused`, `:failed` and `:slowed`, and
      the metadata `:site_id`, `:group`, `:mcp_id` and `:minute`.
  """

  alias MishkaAutomation.HubCall
  alias MishkaCmsCore.Agent.Redactor
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @flushed [:mishka_cms, :automation_hub, :open, :flushed]
  @outcomes [:ok, :refused, :failed, :slowed]
  @keep :timer.hours(24)

  @typedoc "Where a call was counted: the site, the MCP's key and its id."
  @type mcp :: %{site_id: String.t(), group: String.t(), mcp_id: String.t()}

  @doc "The telemetry event of a minute written, see the moduledoc."
  @spec flushed_event() :: [atom()]
  def flushed_event, do: @flushed

  @doc "The minute of `time` (Unix seconds by default): the counters' and rows' unit."
  @spec minute(integer()) :: integer()
  def minute(seconds \\ System.system_time(:second)), do: div(seconds, 60)

  @doc """
  Counts one call of `mcp` that ended in `outcome` (`:ok`, `:refused`, `:failed`, `:slowed`),
  first writing the minute before when this is the first call of a newer minute. A refused,
  failed or slowed call also writes its own row, at most once a minute of each kind for the MCP,
  with `facts`: `:tool`, `:reason`, `:args` (only short scalar values are kept, redacted) and
  `:said` and `:kind` (a refused input's sentence and what it did wrong,
  `MishkaAutomation.HubCall.said/2`).
  `opts[:at]` is the minute (`minute/1`), for a test.
  """
  @spec note(mcp(), atom(), map(), keyword()) :: :ok
  def note(%{mcp_id: mcp_id} = mcp, outcome, facts \\ %{}, opts \\ [])
      when outcome in @outcomes and is_binary(mcp_id) do
    at = Keyword.get_lazy(opts, :at, &minute/0)
    flush_before(mcp, at)
    RateLimitState.inc(count_key(mcp_id, at, outcome), @keep)
    seen(mcp, outcome, facts, at)
    :ok
  end

  @doc """
  The counts of `mcp_id` in the minute `at`, by outcome, from memory. No query.
  """
  @spec counts(String.t(), integer()) :: %{atom() => non_neg_integer()}
  def counts(mcp_id, at),
    do: Map.new(@outcomes, &{&1, RateLimitState.get(count_key(mcp_id, at, &1), @keep)})

  @doc """
  Writes the last counted minute of `mcp` when it is older than `at` (now, unless given) and not
  written yet: what the `:flush_open` trigger does for an MCP that went quiet. `:ok` either way.
  """
  @spec flush_quiet(mcp(), integer() | nil) :: :ok
  def flush_quiet(%{mcp_id: mcp_id} = mcp, at \\ nil) do
    at = at || minute()

    case RateLimitState.get(pending_key(mcp_id), @keep) do
      pending when pending > 0 and pending < at ->
        flush(mcp, pending)
        RateLimitState.set(pending_key(mcp_id), @keep, 0)
        :ok

      _none ->
        :ok
    end
  end

  defp flush_before(%{mcp_id: mcp_id} = mcp, at) do
    case RateLimitState.get(pending_key(mcp_id), @keep) do
      ^at ->
        :ok

      pending when pending > 0 and pending < at ->
        flush(mcp, pending)
        RateLimitState.set(pending_key(mcp_id), @keep, at)

      _none_or_later ->
        RateLimitState.set(pending_key(mcp_id), @keep, at)
    end

    :ok
  end

  # Once for each minute, whoever asks first: the minute's counts as one row.
  defp flush(%{mcp_id: mcp_id} = mcp, at) do
    with {:allow, _count} <- RateLimitState.hit("hub:open:f:#{mcp_id}:#{at}", @keep, 1),
         counts when map_size(counts) > 0 <-
           mcp_id |> counts(at) |> Map.reject(&(elem(&1, 1) == 0)) do
      full = Map.merge(Map.new(@outcomes, &{&1, 0}), counts)

      written(mcp, %{
        tool: "open",
        outcome: worst(full),
        reason: "minute",
        args:
          Map.new(full, fn {outcome, count} -> {Atom.to_string(outcome), count} end)
          |> Map.put("written", RateLimitState.get(written_key(mcp_id, at), @keep))
          |> Map.put(
            "minute",
            at |> Kernel.*(60) |> DateTime.from_unix!() |> DateTime.to_iso8601()
          )
      })

      :telemetry.execute(@flushed, full, %{
        site_id: mcp.site_id,
        group: mcp.group,
        mcp_id: mcp_id,
        minute: at
      })
    end

    :ok
  end

  # The minute row's outcome is its worst call's, so its line is never "answered" over refusals.
  defp worst(%{failed: failed}) when failed > 0, do: :failed
  defp worst(%{refused: refused, slowed: slowed}) when refused + slowed > 0, do: :refused
  defp worst(_all_answered), do: :ok

  @doc """
  The counts of `mcp_id`'s minute not written yet (the one a later call or `:flush_open` will
  write), by outcome, with `:written` the refused, failed or slowed calls of it already written as
  rows of their own, when that minute is at or after `since` (a `DateTime`); zeros otherwise. From
  memory, no query: what a page adds to the day's rows so its count of calls is the calls.
  """
  @spec unwritten(String.t(), DateTime.t()) :: %{atom() => non_neg_integer()}
  def unwritten(mcp_id, %DateTime{} = since) do
    case RateLimitState.get(pending_key(mcp_id), @keep) do
      pending when pending > 0 ->
        if pending * 60 >= DateTime.to_unix(since),
          do:
            mcp_id
            |> counts(pending)
            |> Map.put(:written, RateLimitState.get(written_key(mcp_id, pending), @keep)),
          else: none()

      _none ->
        none()
    end
  end

  defp none, do: @outcomes |> Map.new(&{&1, 0}) |> Map.put(:written, 0)

  defp seen(_mcp, :ok, _facts, _at), do: :ok

  defp seen(%{mcp_id: mcp_id} = mcp, outcome, facts, at) do
    reason = Map.get(facts, :reason)
    kind = if outcome == :refused, do: "#{outcome}:#{reason}", else: Atom.to_string(outcome)

    case RateLimitState.hit("hub:open:l:#{mcp_id}:#{kind}:#{at}", @keep, 1) do
      {:allow, _count} ->
        RateLimitState.inc(written_key(mcp_id, at), @keep)

        written(mcp, %{
          tool: String.slice(Map.get(facts, :tool) || "open", 0, 160),
          outcome: if(outcome == :slowed, do: :refused, else: outcome),
          reason: if(outcome == :slowed, do: "slow_down", else: reason),
          args: kept(Map.get(facts, :args, %{})),
          answer: said(Map.get(facts, :said), Map.get(facts, :kind))
        })

      {:deny, _ms} ->
        :ok
    end
  end

  defp said(sentence, kind) when is_binary(sentence), do: HubCall.said(sentence, kind)
  defp said(_none, _kind), do: %{}

  defp written(mcp, row) do
    HubCall
    |> Ash.Changeset.for_create(
      :log,
      Map.merge(row, %{group: mcp.group, client_id: nil, user_id: nil}),
      tenant: mcp.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  defp kept(args) when is_map(args) do
    args
    |> Map.delete("input")
    |> Map.to_list()
    |> Kernel.++(input(args["input"]))
    |> Enum.filter(fn {key, value} ->
      is_binary(key) and byte_size(key) <= 64 and not Redactor.secret?(key) and
        Redactor.scalar?(value)
    end)
    |> Enum.sort()
    |> Enum.take(16)
    |> Map.new()
  end

  defp kept(_args), do: %{}

  defp input(%{} = input), do: Map.to_list(input)
  defp input(_none), do: []

  defp count_key(mcp_id, at, outcome), do: "hub:open:n:#{mcp_id}:#{at}:#{outcome}"
  defp pending_key(mcp_id), do: "hub:open:p:#{mcp_id}"
  defp written_key(mcp_id, at), do: "hub:open:w:#{mcp_id}:#{at}"
end
