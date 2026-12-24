# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.StepContextTest do
  @moduledoc """
  What a memory run's step is handed and may answer (#142): where its writes come from
  (`:origin`, one deeper than the event that started it) and the run's `:deadline`; a wait past
  the run's own time fails it; a step that answers effects to deliver fails the run, never
  dropping them; and an HTTP step signs in through a connection kept in the node's memory only,
  forgotten when the connection changes, its secret never in telemetry or a failure.
  """
  # The sites list is global, the opened connections and the run counts are the node's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Connections, Run}
  alias MishkaAutomation.StepType.Net
  alias MishkaCmsCore.Settings

  @secret "a-long-secret-of-the-warehouse"
  @public "https://93.184.215.14"

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    %{site: site} = made = automation_site(%{})
    {:ok, _on} = Settings.put(Memory.sites_key(), [site.id])
    gate_heard()
    Map.put(made, :site_id, site.id)
  end

  defp workflow!(ctx), do: create_workflow!(%{project_id: ctx.project.id}, opts(ctx))

  defp tries(site_id),
    do: plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], site_id: site_id)

  test "a step is handed its origin, one deeper than the event, and the run's deadline", ctx do
    plan = tries(ctx.site_id)
    workflow_id = plan.workflow_id

    assert {:ok, _answer} = Memory.call(plan, %{"pid" => self()}, key: "deep", depth: 2)

    assert_receive {:context,
                    %{origin: %{workflow_id: ^workflow_id, run_id: "deep", depth: 2}} = context}

    assert context.memory
    assert is_integer(context.deadline)
    assert context.deadline > System.monotonic_time(:millisecond) - 10_000
  end

  test "a wait past the run's own time fails it, and so does an effect left to deliver", ctx do
    plan =
      plan!([%{"id" => "w", "type" => "delay", "settings" => %{"seconds" => 2}}], [],
        site_id: ctx.site_id
      )

    assert {:failed, %{error: error, step: "w"}} = Run.walk(plan, %{}, ctx(plan, ms: 500))
    assert error =~ "never past its own time"

    tries = tries(ctx.site_id)

    assert {:failed, %{error: effects, step: "t"}} =
             Memory.call(tries, %{"answer" => "effects"})

    assert effects =~ "run it durable"
  end

  describe "an HTTP step through a connection" do
    setup ctx do
      {:ok, connection} =
        MishkaAutomation.create_connection(
          %{name: "Warehouse", kind: "api_key", base_url: @public, secret: @secret},
          actor: ctx.admin,
          tenant: ctx.site_id
        )

      plan =
        plan!(
          [
            %{
              "id" => "call",
              "type" => "http",
              "settings" => %{"connection" => "Warehouse", "url" => "/orders", "method" => "GET"}
            }
          ],
          [],
          site_id: ctx.site_id
        )

      %{connection: connection, plan: plan}
    end

    test "signs in from the node's memory, and forgets it when the connection changes", ctx do
      test = self()

      Req.Test.stub(Net, fn conn ->
        send(test, {:key, conn.request_path, Plug.Conn.get_req_header(conn, "x-api-key")})
        Req.Test.json(conn, %{"orders" => 2})
      end)

      {result, queried} = queries_anywhere(fn -> Memory.call(ctx.plan, %{}) end)
      assert {:ok, %{output: %{"status" => 200}}} = result
      assert_receive {:key, "/orders", [@secret]}
      assert queried != []
      assert Connections.open?(ctx.site_id, "Warehouse")

      {again, none} = queries_anywhere(fn -> Memory.call(ctx.plan, %{}) end)
      assert {:ok, _answer} = again
      assert none == []

      {:ok, _changed} =
        MishkaAutomation.update_connection(
          ctx.connection,
          %{secret: "a-new-secret-of-the-warehouse"},
          actor: ctx.admin,
          tenant: ctx.site_id
        )

      refute Connections.open?(ctx.site_id, "Warehouse")
      assert {:ok, _answer} = Memory.call(ctx.plan, %{})
      assert_receive {:key, "/orders", ["a-new-secret-of-the-warehouse"]}
    end

    test "never puts its secret in telemetry or a kept failure", ctx do
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 500, "down"))

      ref =
        watch_telemetry([
          [:mishka_cms, :automation_memory, :run, :start],
          [:mishka_cms, :automation_memory, :run, :stop],
          [:mishka_cms, :automation_memory, :run, :released],
          [:mishka_cms, :automation_connection, :opened]
        ])

      assert {:failed, answer} = Memory.call(ctx.plan, %{}, key: "secret-kept")
      refute inspect(answer) =~ @secret

      told = drained_telemetry(ref, [])
      assert Enum.any?(told, &match?({[:mishka_cms, :automation_connection, :opened], _, _}, &1))
      refute inspect(told) =~ @secret

      assert [failure | _] = Memory.failures(ctx.plan.workflow_id)
      refute inspect(failure) =~ @secret
    end
  end

  describe "who may use a connection, in memory" do
    setup ctx do
      {:ok, connection} =
        MishkaAutomation.create_connection(
          %{name: "Ledger", kind: "api_key", base_url: @public, secret: @secret},
          actor: ctx.admin,
          tenant: ctx.site_id
        )

      workflow = workflow!(ctx)

      plan =
        plan!(
          [
            %{
              "id" => "call",
              "type" => "http",
              "settings" => %{"connection" => "Ledger", "url" => "/rows", "method" => "GET"},
              "retry" => %{"max_attempts" => 1}
            }
          ],
          [],
          site_id: ctx.site_id,
          workflow_id: workflow.id
        )

      Req.Test.stub(Net, &Req.Test.json(&1, %{"rows" => 1}))
      %{connection: connection, plan: plan, workflow: workflow}
    end

    defp access(ctx, changes) do
      {:ok, _changed} =
        MishkaAutomation.update_connection(ctx.connection, changes,
          actor: ctx.admin,
          tenant: ctx.site_id
        )
    end

    test "a run that started by itself is refused when only people's runs may use it", ctx do
      assert {:ok, _answer} = Memory.call(ctx.plan, %{}, started_by_kind: :webhook)
      access(ctx, %{unattended: false})
      refute Connections.open?(ctx.site_id, "Ledger")

      assert {:failed, %{error: error}} = Memory.call(ctx.plan, %{}, started_by_kind: :webhook)
      assert error =~ "started by itself"
      assert {:ok, _answer} = Memory.call(ctx.plan, %{}, started_by_kind: :person)
    end

    test "a workflow outside the connection's projects may not use it, read once and kept",
         ctx do
      access(ctx, %{who: :projects, project_ids: [ctx.project.id]})
      assert {:ok, _answer} = Memory.call(ctx.plan, %{})

      {again, none} = queries_anywhere(fn -> Memory.call(ctx.plan, %{}) end)
      assert {:ok, _answer} = again
      assert none == []

      other = create_project!(actor: ctx.admin, tenant: ctx.site_id)

      {:ok, _moved} =
        MishkaAutomation.move_workflow(ctx.workflow, other.id, opts(ctx))

      refute Connections.open?(ctx.site_id, "Ledger")
      ref = watch_telemetry([[:mishka_cms, :automation_connection, :refused]])
      assert {:failed, %{error: error}} = Memory.call(ctx.plan, %{}, key: "elsewhere")
      assert error =~ "may not be used here"

      assert_receive {_event, ^ref, _measurements,
                      %{why: :not_here, run_id: "elsewhere", connection: "Ledger"}}
    end

    test "its calls a minute hold for the node's memory calls", ctx do
      access(ctx, %{calls_per_minute: 1})

      assert {:ok, _answer} = Memory.call(ctx.plan, %{})
      assert {:failed, %{error: error}} = Memory.call(ctx.plan, %{})
      assert unmarked(error) =~ "made its 1 calls of this minute"
    end
  end

  describe "a memory call is written down by the minute" do
    setup ctx do
      {:ok, connection} =
        MishkaAutomation.create_connection(
          %{name: "Mailer", kind: "api_key", base_url: @public, secret: @secret},
          actor: ctx.admin,
          tenant: ctx.site_id
        )

      plan =
        plan!(
          [
            %{
              "id" => "send",
              "type" => "http",
              "settings" => %{"connection" => "Mailer", "url" => "/mail", "method" => "GET"},
              "retry" => %{"max_attempts" => 1}
            }
          ],
          [],
          site_id: ctx.site_id,
          workflow_id: workflow!(ctx).id
        )

      %{connection: connection, plan: plan}
    end

    defp read(ctx) do
      connection =
        Ash.get!(MishkaAutomation.Connection, ctx.connection.id,
          tenant: ctx.site_id,
          authorize?: false
        )

      calls =
        MishkaAutomation.ConnectionCall
        |> Ash.Query.filter(connection_id == ^ctx.connection.id)
        |> Ash.read!(tenant: ctx.site_id, authorize?: false)

      {connection, calls}
    end

    test "its last use and a refusal, and a sample of its calls, with no run", ctx do
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 401, "no"))

      {result, queried} = queries_anywhere(fn -> Memory.call(ctx.plan, %{}) end)
      assert {:failed, _answer} = result
      assert queried != []
      assert {%{last_used_at: nil, refused_at: nil}, []} = read(ctx)

      :ok = Connections.flush()
      {refused, [call]} = read(ctx)
      assert %DateTime{} = refused.last_used_at
      assert refused.refused_at == refused.last_used_at
      assert %{outcome: :refused, status: 401, run_id: nil, step_id: "send"} = call
      assert call.workflow_id == ctx.plan.workflow_id

      # A 503 says nothing about the secret, so it stays refused, and is used all the same.
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 503, "down"))
      assert {:failed, _answer} = Memory.call(ctx.plan, %{})
      :ok = Connections.flush()
      {down, _calls} = read(ctx)
      assert down.refused_at == refused.refused_at
      assert DateTime.compare(down.last_used_at, refused.last_used_at) == :gt

      Req.Test.stub(Net, &Req.Test.json(&1, %{"sent" => true}))
      assert {:ok, _answer} = Memory.call(ctx.plan, %{})
      assert {:ok, _answer} = Memory.call(ctx.plan, %{})

      :ok = Connections.flush()
      {answered, calls} = read(ctx)
      assert answered.refused_at == nil
      assert DateTime.compare(answered.last_used_at, refused.last_used_at) == :gt
      assert Enum.count(calls, &(&1.outcome == :answered)) == 1
    end

    test "refused 3 times in a row, its triggers' starts are skipped and one is kept as a run",
         ctx do
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 401, "no"))
      for _try <- 1..3, do: assert({:failed, _answer} = Memory.call(ctx.plan, %{}))

      workflow =
        Ash.get!(MishkaAutomation.Workflow, ctx.plan.workflow_id,
          tenant: ctx.site_id,
          authorize?: false
        )

      assert {workflow.skipping_connection_id, workflow.skipping_count} ==
               {ctx.connection.id, 3}

      trigger = %{
        id: Ash.UUID.generate(),
        site_id: ctx.site_id,
        on: true,
        removed_at: nil,
        dedupe: false,
        start_key: nil,
        type: "webhook",
        settings: %{}
      }

      entry = %{trigger: trigger, workflow: Map.merge(workflow, %{state: :active, needs: %{}})}

      assert {:skipped, note} = Memory.Fire.fire(entry, "e-1", %{"a" => 1})
      assert note =~ ~s(The connection "Mailer" was refused 3 times in a row)

      :ok = Memory.Stats.flush_samples()

      assert [%{state: :skipped, error: ^note, mode: :memory}] =
               MishkaAutomation.Run
               |> Ash.Query.filter(workflow_id == ^workflow.id)
               |> Ash.read!(tenant: ctx.site_id, authorize?: false)

      # The first answer after it makes the connection work again, then nothing more is read.
      Req.Test.stub(Net, &Req.Test.json(&1, %{"sent" => true}))
      assert {:ok, _answer} = Memory.call(ctx.plan, %{})

      assert Ash.reload!(workflow, authorize?: false).skipping_connection_id == nil
      {result, queried} = queries_anywhere(fn -> Memory.call(ctx.plan, %{}) end)
      assert {:ok, _answer} = result
      refute "mishka_automation_refused_streaks" in queried
    end
  end

  defp drained_telemetry(ref, told) do
    receive do
      {event, ^ref, measurements, metadata} ->
        drained_telemetry(ref, [{event, measurements, metadata} | told])
    after
      0 -> told
    end
  end
end
