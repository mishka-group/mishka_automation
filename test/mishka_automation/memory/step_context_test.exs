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

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Connections, Run}
  alias MishkaAutomation.StepType.Net
  alias MishkaCmsCore.Settings

  @secret "a-long-secret-of-the-warehouse"
  @public "http://93.184.215.14"

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    site = create_site!()
    {:ok, _on} = Settings.put(Memory.sites_key(), [site.id])
    gate_heard()

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:settings"], site_id: site.id)

    %{site_id: site.id, admin: admin}
  end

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

  defp drained_telemetry(ref, told) do
    receive do
      {event, ^ref, measurements, metadata} ->
        drained_telemetry(ref, [{event, measurements, metadata} | told])
    after
      0 -> told
    end
  end
end
