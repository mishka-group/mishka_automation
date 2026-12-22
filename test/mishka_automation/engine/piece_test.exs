# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.PieceTest do
  use MishkaAutomation.Test.Case, async: false

  doctest MishkaAutomation.Engine.Piece

  alias MishkaAutomation.Engine.Piece

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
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

  test "a step runs once with its stable key, and starting the piece again returns its answer" do
    counter = :counters.new(1, [])

    stub_net(fn conn ->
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

  @tag :capture_log
  test "a step that fails answers failed, and a new attempt is a new execution" do
    stub_net(&Plug.Conn.send_resp(&1, 500, "down"))
    piece = piece(http("GET"))
    assert {:failed, message} = Piece.run(piece)
    assert message =~ "500"

    stub_net(&Plug.Conn.send_resp(&1, 200, "up"))
    assert {:done, _} = Piece.run(%{piece | attempt: 2})
  end

  describe "the reason of a step" do
    @describetag :capture_log

    # What a person reads of `error`, however it reached the engine, and what the log got.
    defp read(error) do
      for reason <- [error, %{details: %{reason: error}}] do
        {said, log} = with_log(fn -> Piece.message(reason) end)
        refute said =~ ~r/Bread Crumbs|\*\* \(|Elixir\.|Ash\.|lib\/|kept-private/
        refute log =~ "kept-private"
        {unmarked(said), log}
      end
    end

    test "names the field of an invalid input, every one of them" do
      invalid =
        Ash.Error.to_error_class([
          Ash.Error.Changes.Required.exception(field: :title, type: :attribute),
          Ash.Error.Changes.InvalidAttribute.exception(
            field: :content,
            message: "must be present",
            value: "kept-private"
          )
        ])

      for {said, log} <- read(invalid) do
        assert said == "Title is required. Content must be present."
        assert log =~ "Ash.Error.Changes.Required title"
      end
    end

    test "says a forbidden action and a record that is not there" do
      forbidden = Ash.Error.to_error_class(Ash.Error.Forbidden.Policy.exception([]))
      for {said, _log} <- read(forbidden), do: assert(said =~ "may not do this")

      gone = Ash.Error.to_error_class(Ash.Error.Query.NotFound.exception(resource: __MODULE__))
      for {said, _log} <- read(gone), do: assert(said =~ "No record of this id is here")
    end

    test "says an exception with the id the log names, and the log where it was raised" do
      for error <- [
            %RuntimeError{message: "kept-private"},
            Ash.Error.to_error_class(%KeyError{key: :x, term: %{name: "kept-private"}})
          ],
          {said, log} <- read(error) do
        assert [_said, id] = Regex.run(~r/by the id ([0-9a-f-]{36})/, said)
        assert log =~ "error id #{id}, " and log =~ ~r/(Runtime|Key)Error/
      end
    end

    test "keeps a sentence as it is" do
      assert Piece.message("The page is gone.") == "The page is gone."
      assert Piece.message(%{message: "The page is gone."}) == "The page is gone."
    end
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

  @tag :capture_log
  test "an unknown step type fails the piece" do
    assert {:failed, message} =
             Piece.run(piece(%{"id" => "x", "type" => "teleport", "settings" => %{}}))

    assert message =~ "teleport"
  end
end
