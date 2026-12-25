# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.WakeRaceTest do
  @moduledoc """
  What wakes a waiting run comes at the worst moment, and the run goes on at once: a person answers
  before Oban wrote down that the job which parked the run is done, and a server is lost while its run
  parks and the run it waits for has already ended.
  """
  use MishkaAutomation.Test.RealQueues, async: false

  alias MishkaAutomation.Topics

  @moduletag :capture_log
  @done [:oban, :engine, :complete_job, :start]

  defp workflow!(ctx, name, steps, groups \\ [%{"key" => "main", "name" => "Main"}]) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => Enum.map(steps, &Map.put_new(&1, "group", "main"))
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)
  end

  defp log(id),
    do: %{"id" => id, "type" => "flow.log", "name" => id, "settings" => %{"message" => id}}

  defp ask,
    do: %{
      "id" => "ask",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
    }

  defp start!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.run_events(run.id))
    run
  end

  defp finishes!(id),
    do:
      assert_hears(%Phoenix.Socket.Broadcast{
        payload: %{data: %{kind: "run_finished", run_id: ^id}}
      })

  # The first job of `worker` that parks a run ends its work, and Oban does not know it yet.
  defp holds_done!(worker) do
    test = self()
    name = "wake-race-#{System.unique_integer([:positive])}"
    once = :atomics.new(1, [])

    :telemetry.attach(
      name,
      @done,
      fn _event, _took, %{job: job}, _config ->
        if job.worker == inspect(worker) and :atomics.add_get(once, 1, 1) == 1 do
          send(test, {:done, self()})
          receive(do: (:go -> :ok))
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(name) end)
  end

  for {what, worker, groups} <- [
        {"run", MishkaAutomation.Engine.Workers.Advance, [%{"key" => "main", "name" => "Main"}]},
        {"branch", MishkaAutomation.Engine.Workers.Branch,
         [%{"key" => "main", "name" => "Main", "mode" => "together"}]}
      ] do
    test "a #{what} answered before Oban knows its job is done goes on at once", ctx do
      steps = if unquote(what) == "run", do: [ask(), log("then")], else: [ask()]
      workflow = workflow!(ctx, "Asks", steps, unquote(Macro.escape(groups)))
      holds_done!(unquote(worker))
      %{id: id} = start!(ctx, workflow)

      assert {:done, job} = assert_hears({:done, _job})

      assert [card] =
               for(%{state: :open} = wait <- MishkaAutomation.list_waits!(ctx.opts), do: wait)

      MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, ctx.opts)
      send(job, :go)

      finishes!(id)
    end
  end

  test "a server lost while its run parks for a run that has ended leaves no run waiting", ctx do
    child = workflow!(ctx, "Child", [log("said")])

    parent =
      workflow!(ctx, "Parent", [
        %{
          "id" => "sub",
          "type" => "flow.subflow",
          "name" => "Run the child",
          "settings" => %{"workflow_id" => child.id, "input" => %{}}
        }
      ])

    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:run_event:#{ctx.site.id}:created")

    stand_after!(fn %{query: query, params: params} ->
      query =~ ~s(UPDATE "mishka_automation_runs") and "waiting" in params
    end)

    %{id: id} = start!(ctx, parent)
    assert_hears({:stands, _parks})

    assert_hears(
      %Phoenix.Socket.Broadcast{payload: %{data: %{kind: "run_finished", run_id: child}}}
      when child != id
    )

    kill_server!()
    start_server!()
    finishes!(id)
  end
end
