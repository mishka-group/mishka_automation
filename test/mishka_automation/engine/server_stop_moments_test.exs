# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ServerStopMomentsTest do
  @moduledoc """
  A server is killed after one query of the engine, whichever it is, and the run still ends: well,
  once, with the line that says so. The runs open a group, start another workflow's run, wait for it
  and call a service, so the moments lie between every two writes of the engine
  (`MishkaAutomation.Test.RealQueues.stand_after!/1`).

  Each suite tries a few moments, picked by its seed, and a red one names its moment. All of them take
  a quarter of an hour; a few by hand:

      MOMENTS=1..420 mix test test/mishka_automation/engine/server_stop_moments_test.exs
  """
  use MishkaAutomation.Test.RealQueues, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Run, RunEvent, Topics, Wait}

  @moduletag :capture_log
  @moments 12
  # About as many queries as one run takes; a moment past its end kills an idle server.
  @last 420

  setup :set_req_test_to_shared

  setup ctx do
    test = self()

    stub_net(fn conn ->
      [key] = Plug.Conn.get_req_header(conn, "idempotency-key")
      send(test, {:called, key})
      Req.Test.json(conn, %{"done" => true})
    end)

    child = workflow!(ctx, "Child", [log("said")])

    steps = [
      Map.put(log("left"), "group", "both"),
      Map.put(log("right"), "group", "both"),
      %{
        "id" => "sub",
        "type" => "flow.subflow",
        "name" => "Run the child",
        "settings" => %{"workflow_id" => child.id, "input" => %{}}
      },
      %{
        "id" => "call",
        "type" => "http",
        "name" => "Call",
        "settings" => %{
          "url" => "http://93.184.215.14/call",
          "method" => "POST",
          "receiver" => "honours"
        },
        "retry" => %{"max_attempts" => 3, "backoff_seconds" => 1}
      }
    ]

    %{child: child, parent: workflow!(ctx, "Parent", steps)}
  end

  defp log(id),
    do: %{"id" => id, "type" => "flow.log", "name" => id, "settings" => %{"message" => id}}

  defp workflow!(ctx, name, steps) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "both", "name" => "Both", "mode" => "together"},
        %{"key" => "main", "name" => "Main"}
      ],
      "steps" => Enum.map(steps, &Map.put_new(&1, "group", "main")),
      "pipes" => [%{"from" => "both", "to" => "main"}]
    }

    draft =
      if name == "Child",
        do: %{draft | "groups" => tl(draft["groups"]), "pipes" => []},
        else: draft

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)
  end

  # Starts a run and says how far it came before its server stopped: a query, or the end of the run.
  defp killed_after!(ctx, moment) do
    stand_after!(moment)
    run = start_run!(%{workflow_id: ctx.parent.id}, ctx.opts)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.run_events(run.id))
    heard = heard!(run)
    kill_server!()
    start_server!()
    {run, heard}
  end

  defp heard!(%{id: id}) do
    assert_hears(
      message
      when (is_tuple(message) and elem(message, 0) == :stands) or
             (message.payload.data.run_id == id and
                message.payload.data.kind in ["run_finished", "run_failed"])
    )
    |> case do
      {:stands, query} -> query
      _ended -> :ended
    end
  end

  # What the page is told of an end may be lost with the server; the run's row is not.
  defp ended!(ctx, %{id: id} = run) do
    with %{state: state} when state not in [:succeeded, :failed] <- run!(ctx, run),
         do:
           assert_hears(
             %Phoenix.Socket.Broadcast{payload: %{data: %{run_id: ^id, kind: kind}}}
             when kind in ["run_finished", "run_failed"]
           )

    :ok = stop_supervised(Oban)
    run!(ctx, run).state
  end

  defp run!(ctx, run), do: MishkaAutomation.get_run!(run.id, ctx.opts)

  defp of_run(resource, ctx, run),
    do: resource |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)

  defp moments do
    case System.get_env("MOMENTS") do
      nil ->
        :rand.seed(:exsss, ExUnit.configuration()[:seed])
        1..@last |> Enum.take_random(@moments) |> Enum.sort()

      picked ->
        picked |> String.split(",") |> Enum.flat_map(&range/1)
    end
  end

  defp range(picked) do
    [first | rest] = picked |> String.split("..") |> Enum.map(&String.to_integer/1)
    first..List.first(rest, first)
  end

  defp calls(keys \\ []) do
    receive(do: ({:called, key} -> calls([key | keys])), after: (0 -> Enum.uniq(keys)))
  end

  @tag timeout: :timer.minutes(30)
  test "a server killed after any one query of the engine leaves no run behind", ctx do
    for moment <- moments() do
      {run, at} = killed_after!(ctx, moment)
      state = ended!(ctx, run)
      assert state == :succeeded, "killed at moment #{moment}, after #{at}, the run is #{state}"

      assert [_one_key] = calls()
      assert [_once] = for(%{kind: "run_finished"} = line <- of_run(RunEvent, ctx, run), do: line)
      assert [] = for(%{state: :open} = wait <- of_run(Wait, ctx, run), do: wait)

      assert [%{state: :succeeded}] =
               Run |> Ash.Query.filter(parent_run_id == ^run.id) |> Ash.read!(ctx.opts)

      start_server!()
    end
  end
end
