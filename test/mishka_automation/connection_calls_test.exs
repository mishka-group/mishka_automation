# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionCallsTest do
  @moduledoc """
  A connection's use (#72): each request an `http` step sends with it is kept with its run,
  workflow and step, a refusal as refused; the workflows whose steps name it are found whatever
  the name's case, latest used first; "Test it" asks its address once (or opens a webhook secret)
  and keeps what came back; a site reads only its own calls and a master any site's.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{Connection, ConnectionCall}
  alias MishkaAutomation.Connection.Calls

  @base "https://93.184.215.14"

  setup :set_req_test_to_shared

  setup do
    stub_net(&Req.Test.json(&1, %{"ok" => true}))

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Shop"}, opts)

    [connection, _other] =
      for name <- ["Warehouse API", "Mail desk"] do
        MishkaAutomation.create_connection!(
          %{name: name, kind: "api_key", base_url: @base, secret: "wh-9f3c-secret"},
          opts
        )
      end

    %{site: site, admin: admin, opts: opts, project: project, connection: connection}
  end

  defp workflow!(ctx, name, connection_name) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "stock",
          "group" => "main",
          "type" => "http",
          "name" => "Read the stock",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"connection" => connection_name, "url" => "/stock", "method" => "GET"}
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, ctx.opts)
    drain()
    MishkaAutomation.get_run!(run.id, ctx.opts)
  end

  describe "a step's call" do
    test "is kept with its run, workflow and step, and counted today", ctx do
      ref = watch_telemetry([Calls.called_event()])
      workflow = workflow!(ctx, "Ask the warehouse", "warehouse API")
      run = run!(ctx, workflow)

      assert run.state == :succeeded
      assert_received {[:mishka_cms, :automation_connection, :called], ^ref, _, meta}
      assert meta.outcome == :answered

      %{calls: [call], more?: false} = Calls.page(ctx.connection, "all")

      assert %{
               source: :step,
               outcome: :answered,
               status: 200,
               method: "GET",
               path: "/stock",
               step_id: "stock"
             } = call

      assert {call.run_id, call.workflow_id} == {run.id, workflow.id}
      assert call.workflow_name == "Ask the warehouse"
      assert call.run_number == run.number

      numbers = Calls.numbers(ctx.connection)
      assert {numbers.calls_today, numbers.refused_today} == {1, 0}
      assert length(numbers.bars) == 24
      assert Enum.sum_by(numbers.bars, &elem(&1, 0)) == 1
    end

    @tag :capture_log
    test "a 401 is kept as refused and the bad filter shows it", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 401, "no"))
      run!(ctx, workflow!(ctx, "Ask the warehouse", "Warehouse API"))

      assert %{calls: [%{outcome: :refused, status: 401}]} = Calls.page(ctx.connection, "bad")
      assert Calls.numbers(ctx.connection).refused_today == 1
    end
  end

  describe "used by" do
    test "finds the workflows whose steps name it, whatever the case, latest used first", ctx do
      quiet = workflow!(ctx, "Never ran", "WAREHOUSE api")
      busy = workflow!(ctx, "Ask the warehouse", "warehouse api")
      _other = workflow!(ctx, "Another service", "Mail desk")
      run!(ctx, busy)

      %{workflows: workflows, count: 2} = Calls.used_by(ctx.connection)
      assert Enum.map(workflows, & &1.id) == [busy.id, quiet.id]

      assert [%{last_outcome: :answered, last_call_at: %DateTime{}}, %{last_call_at: nil}] =
               workflows

      assert Calls.steps(hd(workflows), ctx.connection) == [{"Read the stock", "http"}]

      assert MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts ++ [load: [:used_by]]).used_by ==
               2

      MishkaAutomation.archive_workflow!(quiet, ctx.opts)
      assert %{count: 1} = Calls.used_by(ctx.connection)
    end
  end

  describe "Test it" do
    test "asks its address once, keeps the call and clears a refusal", ctx do
      refused =
        ctx.connection
        |> Ash.Changeset.for_update(:update, %{}, ctx.opts)
        |> Ash.Changeset.force_change_attribute(:refused_at, DateTime.utc_now())
        |> Ash.update!(authorize?: false)

      ref = watch_telemetry([[:mishka_cms, :automation_connection, :tested]])
      assert {:ok, tested} = MishkaAutomation.test_connection(refused, ctx.opts)

      assert %{outcome: :answered, status: 200} = tested.__metadata__.test
      assert is_nil(tested.refused_at)
      assert_received {[:mishka_cms, :automation_connection, :tested], ^ref, _, _}

      assert %{calls: [%{source: :test, by_id: by_id, method: "GET"}]} =
               Calls.page(ctx.connection, "all")

      assert by_id == ctx.admin.id
    end

    test "a 401 sets it refused", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 401, "no"))
      assert {:ok, tested} = MishkaAutomation.test_connection(ctx.connection, ctx.opts)

      assert %{outcome: :refused, status: 401, message: message} = tested.__metadata__.test
      assert unmarked(message) =~ "Refused again: 401"
      assert tested.refused_at
    end

    test "a webhook secret sends nothing; its secret opening is the check", ctx do
      test = self()

      stub_net(fn conn ->
        send(test, :sent)
        Req.Test.json(conn, %{})
      end)

      hook =
        MishkaAutomation.create_connection!(
          %{name: "Help desk", kind: "webhook_secret", secret: "wh-7d1e-secret"},
          ctx.opts
        )

      assert {:ok, tested} = MishkaAutomation.test_connection(hook, ctx.opts)
      assert %{outcome: :answered, status: nil} = tested.__metadata__.test
      refute_received :sent
    end

    test "a paused one is refused with what to do and keeps no call", ctx do
      paused = MishkaAutomation.update_connection!(ctx.connection, %{paused: true}, ctx.opts)

      assert {:error, error} = MishkaAutomation.test_connection(paused, ctx.opts)
      assert Exception.message(error) =~ "Resume it first"
      assert %{calls: []} = Calls.page(ctx.connection, "all")
    end
  end

  describe "who reads the calls" do
    setup ctx do
      MishkaAutomation.test_connection!(ctx.connection, ctx.opts)
      :ok
    end

    test "a site reads only its own; a master reads any site's", ctx do
      shop = create_site!(name: "shop")

      keeper =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)

      own =
        ConnectionCall
        |> Ash.Query.for_read(:of_connection, %{connection_id: ctx.connection.id},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.read!()

      assert [_] = own

      assert [] ==
               ConnectionCall
               |> Ash.Query.for_read(:of_connection, %{connection_id: ctx.connection.id},
                 actor: keeper,
                 tenant: shop.id
               )
               |> Ash.read!()

      master = create_user_with_permissions!(["admin:dashboard:*"])

      assert [_one] =
               ConnectionCall
               |> Ash.Query.for_read(:master_of_connection, %{connection_id: ctx.connection.id},
                 actor: master
               )
               |> Ash.read!()

      assert {:error, _master_only} =
               ConnectionCall
               |> Ash.Query.for_read(:master_of_connection, %{connection_id: ctx.connection.id},
                 actor: ctx.admin
               )
               |> Ash.read()
    end

    test "a call is never written by a person", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               ConnectionCall
               |> Ash.Changeset.for_create(
                 :record,
                 %{connection_id: ctx.connection.id, source: :test, outcome: :answered},
                 ctx.opts
               )
               |> Ash.create()
    end
  end

  test "calls are paged twenty at a time, newest first", ctx do
    for _call <- 1..24, do: MishkaAutomation.test_connection!(ctx.connection, ctx.opts)

    first = Calls.page(ctx.connection, "all")
    assert {length(first.calls), first.more?} == {20, true}
    rest = Calls.page(ctx.connection, "all", 20)
    assert {length(rest.calls), rest.more?} == {4, false}

    ids = Enum.map(first.calls ++ rest.calls, & &1.id)
    assert length(Enum.uniq(ids)) == 24
    assert Calls.page(ctx.connection, "bad").calls == []
    assert %Connection{} = ctx.connection
  end
end
