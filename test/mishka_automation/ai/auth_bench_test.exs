# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.AuthBenchTest do
  @moduledoc """
  The cost of the key log filter (`MishkaAutomation.AI.Auth.log_filter/2`, #256) on one log
  event, with no key, 1 key and 50 keys in flight, on a line of any other code (one SQL line) and
  on a line of ReqLLM (its stream-failure warning, with no key in it). Each is the best of five
  rounds of 2,000 calls, printed in nanoseconds a line, with the cost of `unlogged/2` itself (its
  row put in and taken out, the owner told, the filter checked) on one call.

  What it holds, so it never fails on a slow moment: a line of other code costs under 2 µs with
  50 keys in flight (it reads no table, so the owner's Mac answers in well under 200 ns), and a
  ReqLLM line under 100 µs with 50 keys.

  Tagged `:bench`: it runs on CI (`CI` set) and is left out locally unless asked:

      mix test test/mishka_automation/ai/auth_bench_test.exs --include bench
  """
  use ExUnit.Case, async: false

  alias MishkaAutomation.AI.Auth

  @moduletag :bench
  @moduletag timeout: 300_000
  @rounds 5
  @calls 2_000

  @sql ~s(QUERY OK source="automation_runs" db=0.4ms idle=812.3ms\nSELECT a0."id", a0."site_id", ) <>
         ~s(a0."state", a0."started_at" FROM "automation_runs" AS a0 WHERE \(a0."site_id" = $1\) ) <>
         ~s(ORDER BY a0."started_at" DESC LIMIT $2 ["0b8f5f0e-5d43-4a4f-9a52-1b8c1f6f2d11", 25])

  @warning ~s(Streaming provider/API request failed: status=400, provider_code="invalid_request", ) <>
             ~s(retryable=false, reason=%ReqLLM.Error.API.Request{reason: "messages: at least one ) <>
             ~s(message is required", status: 400, response_body: %{"message" => "messages: at ) <>
             ~s(least one message is required", "type" => "invalid_request_error"}, headers: ) <>
             ~s(%{"content-type" => ["application/json"], "request-id" => ["req_011CZx"]}})

  test "one log event with no key, 1 key and 50 keys in flight" do
    other = event(@sql, %{application: :ecto_sql, mfa: {Ecto.Adapters.SQL, :log, 4}})
    req_llm = event(@warning, %{application: :req_llm, mfa: {ReqLLM.Streaming.Failure, :log, 1}})
    # The table made once, as on a node that has made a call.
    :ok = Auth.unlogged("sk-bench-first", fn -> :ok end)

    times =
      for keys <- [0, 1, 50] do
        holders = hold(keys)

        try do
          {keys, ns(other), ns(req_llm)}
        after
          Enum.each(holders, &send(&1, :done))
        end
      end

    IO.puts("\nKey log filter, ns a line (best of #{@rounds} x #{@calls}):")

    for {keys, other_ns, req_llm_ns} <- times,
        do: IO.puts("  #{keys} keys: other line #{other_ns} ns, ReqLLM line #{req_llm_ns} ns")

    {call_micros, :ok} =
      :timer.tc(fn ->
        Enum.each(1..@calls, fn _n -> Auth.unlogged("sk-bench", fn -> :ok end) end)
      end)

    IO.puts("  one call's unlogged/2 itself: #{div(call_micros * 1000, @calls)} ns")

    {50, other_50, req_llm_50} = List.last(times)
    assert other_50 < 2_000
    assert req_llm_50 < 100_000
  end

  defp event(text, meta),
    do: %{level: :warning, msg: {:string, text}, meta: Map.merge(%{domain: [:elixir]}, meta)}

  # Each key is held by its own call in flight until the bench sends it `:done`.
  defp hold(0), do: []

  defp hold(keys) do
    test = self()
    holders = for n <- 1..keys, do: spawn(fn -> holder(test, n) end)
    for _holder <- holders, do: assert_receive(:held)
    holders
  end

  defp holder(test, n) do
    Auth.unlogged("sk-bench-#{n}/#{System.unique_integer([:positive])}", fn ->
      send(test, :held)

      receive do
        :done -> :ok
      end
    end)
  end

  defp ns(event), do: 1..@rounds |> Enum.map(fn _round -> round_ns(event) end) |> Enum.min()

  defp round_ns(event) do
    {micros, :ok} =
      :timer.tc(fn -> Enum.each(1..@calls, fn _n -> Auth.log_filter(event, Auth) end) end)

    div(micros * 1000, @calls)
  end
end
