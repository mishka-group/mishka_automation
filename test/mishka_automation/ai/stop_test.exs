# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StopTest do
  @moduledoc """
  A run stopped while its agent step (`ai.agent`) is in a model call (#319), against the stand-in
  provider: the call's answer opens no other call, runs no tool and moves nothing, and what the call
  held of a budget is given back.
  """
  # The hub's test tools and the stand-in's provider are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.SpendHold
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaAutomation.Tools

  setup :automation_site

  setup ctx do
    :ok =
      plug_in(MishkaCmsCore.Agent.Operation.event(), MishkaAutomation.Test.Hooks.HubOperations)

    :ok =
      MishkaCmsCore.Install.Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    {:ok, _policy} =
      StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of("hub_test:project:read"), :alone)

    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      prices: %{"stand-in-small" => {"0", "10"}}
    )

    budget!(ctx.site, cap: 100, period: :day)
    %{stand_in: stand_in}
  end

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Agent desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "agent",
          "group" => "main",
          "type" => "ai.agent",
          "name" => "Agent",
          "settings" => %{
            "prompt" => "Read the projects.",
            "tools" => ["hub_test:project:read"],
            "max_tokens" => 128
          }
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
    |> then(&start_run!(%{workflow_id: &1.id, input: %{}}, opts(ctx)))
  end

  # The call the stand-in holds. The first call of a suite loads the models' catalogue, however long
  # that takes, so this waits for the call or for the end of the jobs that should have made it.
  defp held_call(%Task{ref: ref}, port) do
    receive do
      {:ai_stand_in_held, ^port, call} -> call
      {^ref, _drained} -> flunk("the jobs ended and no call was made")
    end
  end

  defp held(ctx), do: Ash.count!(SpendHold, tenant: ctx.site.id, authorize?: false)

  for {name, turn} <- [
        {"asks for a tool", {:tool_call, "hub_test-project-read", %{}}},
        {"answers in words", {:text, "Done."}}
      ] do
    test "a call that #{name} after the stop leads to no other call", ctx do
      %{port: port} = ctx.stand_in
      AI.expect_call(ctx.stand_in, {:hold, unquote(Macro.escape(turn))})
      run = run!(ctx)
      jobs = Task.async(fn -> drain() end)

      call = held_call(jobs, port)
      AI.assert_asked(ctx.stand_in)
      assert held(ctx) == 1

      stopped =
        run.id
        |> MishkaAutomation.get_run!(opts(ctx))
        |> MishkaAutomation.cancel_run!(opts(ctx))

      Oban.drain_queue(queue: :automation)
      assert held(ctx) == 0

      AIStandIn.release(call)
      Task.await(jobs)
      drain(scheduled: true)

      refute_received {:ai_stand_in, ^port, _seen}
      assert held(ctx) == 0
      after_all = MishkaAutomation.get_run!(run.id, opts(ctx))
      assert {after_all.state, after_all.finished_at} == {:cancelled, stopped.finished_at}
      assert [%{state: :cancelled}] = step_runs(run, opts(ctx))
    end
  end
end
