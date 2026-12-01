# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.PieceTest do
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Engine.Piece
  alias MishkaAutomation.StepTypes.Net

  import Req.Test, only: [set_req_test_to_shared: 1, verify_on_exit!: 1]

  @url "http://93.184.215.14/hook"

  setup :set_req_test_to_shared
  setup :verify_on_exit!

  defp piece(step, opts \\ []) do
    %{
      run_id: "run-#{System.unique_integer([:positive])}",
      step: step,
      visit: 1,
      attempt: 1,
      data: Keyword.get(opts, :data, %{}),
      resume: Keyword.get(opts, :resume)
    }
  end

  defp http(method \\ "POST"),
    do: %{"id" => "send", "type" => "http", "settings" => %{"url" => @url, "method" => method}}

  test "Jido finds OpenTelemetry's API loaded, so a checkpoint never searches the code path" do
    assert {:file, _path} = :code.is_loaded(:opentelemetry)
  end

  test "a step runs once with its stable key, and starting the piece again returns its answer" do
    counter = :counters.new(1, [])

    Req.Test.stub(Net, fn conn ->
      :counters.add(counter, 1, 1)
      [key] = Plug.Conn.get_req_header(conn, "idempotency-key")
      Req.Test.json(conn, %{"key" => key})
    end)

    piece = piece(http())
    assert {:done, %{outcome: "ok", output: %{"body" => %{"key" => key}}}} = Piece.run(piece)
    assert key == Piece.key(piece.run_id, "send", 1)

    assert {:done, %{outcome: "ok"}} = Piece.run(piece)
    assert :counters.get(counter, 1) == 1
  end

  test "a step that fails answers failed, and a new attempt is a new execution" do
    Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 500, "down"))
    piece = piece(http("GET"))
    assert {:failed, message} = Piece.run(piece)
    assert message =~ "500"

    Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 200, "up"))
    assert {:done, _} = Piece.run(%{piece | attempt: 2})
  end

  test "a condition reads the run's data" do
    step = %{
      "id" => "check",
      "type" => "condition",
      "settings" => %{
        "rules" => [%{"path" => "steps.fetch.output.status", "op" => "eq", "value" => "200"}]
      }
    }

    data = %{"steps" => %{"fetch" => %{"output" => %{"status" => 200}}}}
    assert {:done, %{outcome: "true"}} = Piece.run(piece(step, data: data))
  end

  test "a step that waits answers its wait, and runs on after it" do
    step = %{
      "id" => "ask",
      "type" => "approval",
      "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
    }

    piece = piece(step)
    assert {:wait, %{decision: %{kind: "approval"}}} = Piece.run(piece)

    assert {:done, %{outcome: "approved"}} =
             Piece.run(%{piece | resume: %{"answer" => "approved"}})
  end

  test "an unknown step type fails the piece" do
    assert {:failed, message} =
             Piece.run(piece(%{"id" => "x", "type" => "teleport", "settings" => %{}}))

    assert message =~ "teleport"
  end
end
