# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.TwinSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do:
      {:reply,
       %{
         data
         | modules:
             modules ++
               [
                 MishkaAutomation.Engine.HarmlessStepsTest.Durable,
                 MishkaAutomation.Engine.HarmlessStepsTest.Harmless
               ]
       }}
end

defmodule MishkaAutomation.Engine.HarmlessStepsTest do
  @moduledoc """
  A step that is harmless to repeat (`repeat: :harmless`) runs with no Durable record
  (`MishkaAutomation.Engine.Piece`), and answers what the same step would answer as a Durable
  piece: done, wait, continue, failed, final (another try would fail the same way), a timeout, and
  a killed process (both `failed`, so the walker tries it again). Every built-in harmless step type
  writes no Durable row.
  """
  # `register!/2` rebuilds a global event, and the queries are counted for the whole node.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Piece
  alias MishkaAutomation.{Plugins, StepType}

  @durable "mishka_automation_durable_records"

  defmodule Twin do
    @moduledoc false
    @doc "What both twins do, by the run's data `\"do\"`."
    def run(%{input: %{"do" => "done"}}, %{key: key}),
      do: {:ok, %{outcome: "ok", output: %{"key" => key}, log: [%{message: "hi"}]}}

    def run(%{input: %{"do" => "wait"}}, _context),
      do: {:ok, %{wait: %{until: ~U[2030-01-01 00:00:00Z]}}}

    def run(%{input: %{"do" => "continue"}}, _context), do: {:ok, %{continue: %{"at" => 1}}}
    def run(%{input: %{"do" => "fail"}}, _context), do: {:error, "it broke"}

    def run(%{input: %{"do" => "final"}}, _context),
      do: {:error, %{message: "never again", retryable: false}}

    def run(%{input: %{"do" => "block"}}, _context) do
      receive do
        :never -> {:ok, %{outcome: "ok", output: %{}}}
      end
    end

    def run(%{input: %{"do" => "die"}}, _context), do: Process.exit(self(), :kill)
  end

  defmodule Durable do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.twin_durable",
      label: "Twin",
      summary: "Kept in a Durable record.",
      kind: :auto,
      effect: :none,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(params, context), do: Twin.run(params, context)
  end

  defmodule Harmless do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.twin_harmless",
      label: "Twin",
      summary: "Harmless to repeat.",
      kind: :auto,
      effect: :none,
      repeat: :harmless,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(params, context), do: Twin.run(params, context)
  end

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.TwinSteps)
    :ok = MishkaAutomation.Engine.ensure_started()
  end

  defp piece(type, does, opts \\ []) do
    %{
      run_id: "run-#{System.unique_integer([:positive])}",
      step: %{"id" => "twin", "type" => type, "settings" => Keyword.get(opts, :settings)},
      visit: 1,
      attempt: 1,
      data: %{"do" => does},
      timeout_ms: Keyword.get(opts, :timeout_ms, 5_000)
    }
  end

  # The answer and the queries of the Durable table, node-wide (Durable writes from Jido's processes).
  defp durable_queries(fun) do
    counter = :counters.new(1, [])
    handler = "harmless-steps-#{System.unique_integer([:positive])}"
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    :ok =
      :telemetry.attach(
        handler,
        repo.config()[:telemetry_prefix] ++ [:query],
        fn _event, _measurements, metadata, counter ->
          if metadata[:source] == @durable, do: :counters.add(counter, 1, 1)
        end,
        counter
      )

    try do
      {fun.(), :counters.get(counter, 1)}
    after
      :telemetry.detach(handler)
    end
  end

  @tag :capture_log
  test "the twins answer alike, and only the Durable one writes a Durable record" do
    ref = watch_telemetry([[:mishka_cms, :automation_piece, :stop]])

    for does <- ~w(done wait continue fail final) do
      # one run id for both, so the step's key, and with it the answer, is the same
      durable_piece = piece("test.twin_durable", does)
      harmless_piece = put_in(durable_piece.step["type"], "test.twin_harmless")
      {durable, durable_rows} = durable_queries(fn -> Piece.run(durable_piece) end)
      {harmless, harmless_rows} = durable_queries(fn -> Piece.run(harmless_piece) end)

      assert durable == harmless, does
      assert durable_rows > 0, does
      assert harmless_rows == 0, does
    end

    assert {:done, %{outcome: "ok", log: [%{message: "hi"}]}} =
             Piece.run(piece("test.twin_harmless", "done"))

    assert {:final, "never again"} = Piece.run(piece("test.twin_harmless", "final"))
    assert {:failed, "it broke"} = Piece.run(piece("test.twin_harmless", "fail"))

    assert_received {_event, ^ref, _measurements, %{type: "test.twin_harmless", durable: false}}
    assert_received {_event, ^ref, _measurements, %{type: "test.twin_durable", durable: true}}
  end

  @tag :capture_log
  test "a step past its time, or whose process is killed, answers the same on both paths" do
    for {does, message} <- [{"block", "timed out"}, {"die", "exited"}] do
      durable = Piece.run(piece("test.twin_durable", does, timeout_ms: 50))
      harmless = Piece.run(piece("test.twin_harmless", does, timeout_ms: 50))
      assert durable == harmless
      assert {:failed, text} = harmless
      assert text =~ message
    end
  end

  test "every built-in harmless step type runs with no Durable record" do
    harmless = for module <- Plugins.all(:step_types), StepType.harmless?(module), do: module
    assert length(harmless) >= 12

    for module <- harmless do
      assert Piece.durable?(%{"type" => Plugins.key(module)}) == false
    end

    for step <- built_in_steps() do
      {answer, rows} = durable_queries(fn -> Piece.run(piece_of(step)) end)
      assert rows == 0, "#{step["type"]} answered #{inspect(answer)}"
    end

    assert Piece.durable?(%{"type" => "http"})
    assert Piece.durable?(%{"type" => "gone"})
  end

  defp piece_of(step),
    do: %{
      run_id: "run-#{System.unique_integer([:positive])}",
      step: Map.put(step, "id", "s"),
      visit: 1,
      attempt: 1,
      data: %{"input" => %{"n" => 1}, "steps" => %{}},
      timeout_ms: 5_000
    }

  defp built_in_steps,
    do: [
      %{"type" => "flow.log", "settings" => %{"message" => "hi"}},
      %{
        "type" => "condition",
        "settings" => %{"rules" => [%{"path" => "input.n", "op" => "eq", "value" => "1"}]}
      },
      %{"type" => "script.lua", "settings" => %{"code" => "return 1"}},
      %{"type" => "delay", "settings" => %{"seconds" => 5}},
      %{
        "type" => "approval",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
    ]
end
