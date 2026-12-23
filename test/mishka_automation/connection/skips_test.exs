# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.SkipsTest do
  @moduledoc """
  A workflow skips its runs while a connection is refused (ADR 0020): refused the workflow's
  number of times in a row, its triggers' next start is kept as a `skipped` run that names the
  connection; a passed "Test it", a new secret, a call the other side takes or the trial every 15
  minutes make it run again; the workflow's own number beats the site's, and a run started by
  hand still runs.
  """
  # Req.Test's stub is shared with the engine's job process; the settings cache is every test's.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.{RefusedStreak, Run, Workflow}
  alias MishkaAutomation.Settings.Defaults

  @base "http://93.184.215.14"
  @engine %{private: %{ash_oban?: true}}

  setup :set_req_test_to_shared

  setup do
    stub_net(&Plug.Conn.send_resp(&1, 401, "no"))

    ctx =
      live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "* * * * *"}})

    opts = [actor: ctx.admin, tenant: ctx.site.id]

    connection =
      MishkaAutomation.create_connection!(
        %{name: "Warehouse API", kind: "api_key", base_url: @base, secret: "wh-9f3c-secret"},
        opts
      )

    workflow =
      %{project_id: ctx.project.id, draft: draft()}
      |> published_workflow!(opts)
      |> at_level!(4)

    [row] = MishkaAutomation.list_triggers!(workflow.id, opts)

    Map.merge(ctx, %{opts: opts, connection: connection, workflow: workflow, row: row})
  end

  defp draft do
    %{
      "meta" => %{"name" => "Ask the warehouse"},
      "triggers" => [%{"type" => "schedule", "settings" => %{"cron" => "* * * * *"}}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "stock",
          "group" => "main",
          "type" => "http",
          "name" => "Read the stock",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"connection" => "Warehouse API", "url" => "/stock", "method" => "GET"}
        }
      ]
    }
  end

  # One start of the trigger, run to its end.
  defp fire!(ctx) do
    {:ok, signal} =
      MishkaAutomation.fire_trigger(ctx.row, %{event_id: Ash.UUID.generate()},
        tenant: ctx.site.id,
        context: @engine
      )

    drain()
    signal
  end

  defp workflow(ctx),
    do: Ash.get!(Workflow, ctx.workflow.id, tenant: ctx.site.id, authorize?: false)

  defp run(ctx, id),
    do: Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false, load: [:shown_state])

  defp streaks(ctx), do: Ash.read!(RefusedStreak, tenant: ctx.site.id, authorize?: false)

  describe "refused in a row" do
    @tag :capture_log
    test "the site's 3 refusals in a row skip the next start, kept as a run that names it", ctx do
      ref = watch_telemetry([Skips.skipping_event()])

      for _try <- 1..2 do
        assert %{outcome: :started, run_id: id} = fire!(ctx)
        assert run(ctx, id).state == :failed
      end

      assert workflow(ctx).skipping_connection_id == nil
      assert [%{count: 2}] = streaks(ctx)

      assert %{outcome: :started} = fire!(ctx)
      assert_received {[:mishka_cms, :automation_connection, :skipping], ^ref, %{count: 3}, meta}
      assert meta.workflow_id == ctx.workflow.id

      skipping = workflow(ctx)
      assert skipping.skipping_connection_id == ctx.connection.id
      assert {skipping.skipping_name, skipping.skipping_count} == {"Warehouse API", 3}

      assert %{outcome: :skipped, note: note, run_id: id} = fire!(ctx)
      assert note =~ ~s(The connection "Warehouse API" was refused 3 times in a row)

      skipped = run(ctx, id)
      assert {skipped.state, skipped.shown_state, skipped.error} == {:skipped, :skipped, note}
      assert %DateTime{} = skipped.finished_at

      # Nothing was sent for it: the streak stays where it was.
      assert [%{count: 3}] = streaks(ctx)
    end

    @tag :capture_log
    test "a call the other side takes between refusals starts the count again", ctx do
      fire!(ctx)
      fire!(ctx)
      stub_net(&Req.Test.json(&1, %{"ok" => true}))
      assert %{outcome: :started, run_id: id} = fire!(ctx)
      assert run(ctx, id).state == :succeeded
      assert streaks(ctx) == []

      stub_net(&Plug.Conn.send_resp(&1, 403, "no"))
      fire!(ctx)
      fire!(ctx)
      assert workflow(ctx).skipping_connection_id == nil
    end

    @tag :capture_log
    test "a run started by hand still runs while its triggers' starts are skipped", ctx do
      for _try <- 1..3, do: fire!(ctx)
      assert workflow(ctx).skipping_connection_id == ctx.connection.id

      run = start_run!(%{workflow_id: ctx.workflow.id, input: %{}}, ctx.opts)
      drain()
      assert run(ctx, run.id).state == :failed
    end
  end

  describe "what counts" do
    test "a run counts once however many times it tries, and a sandbox run never", ctx do
      connection = Ash.reload!(ctx.connection, authorize?: false)
      run = %{workflow_id: ctx.workflow.id, run: Ash.UUID.generate()}

      Skips.refused(connection, run)
      Skips.refused(connection, run)
      assert [%{count: 1}] = streaks(ctx)

      Skips.refused(connection, Map.put(run, :sandbox, true))
      Skips.refused(connection, %{run | run: Ash.UUID.generate()} |> Map.put(:sandbox, true))
      assert [%{count: 1}] = streaks(ctx)

      Skips.refused(connection, %{run | run: Ash.UUID.generate()})
      assert [%{count: 2}] = streaks(ctx)
      assert workflow(ctx).skipping_connection_id == nil
    end
  end

  describe "working again" do
    @tag :capture_log
    test "a passed test makes its triggers start runs again", ctx do
      for _try <- 1..3, do: fire!(ctx)
      assert workflow(ctx).skipping_connection_id == ctx.connection.id

      stub_net(&Req.Test.json(&1, %{"ok" => true}))
      ref = watch_telemetry([Skips.working_event()])
      tested = MishkaAutomation.test_connection!(ctx.connection, ctx.opts)

      assert_received {[:mishka_cms, :automation_connection, :working], ^ref, %{workflows: 1}, _}
      assert tested.skipping_since == nil
      assert workflow(ctx).skipping_connection_id == nil
      assert streaks(ctx) == []

      assert %{outcome: :started, run_id: id} = fire!(ctx)
      assert run(ctx, id).state == :succeeded
    end

    @tag :capture_log
    test "a refused test keeps skipping", ctx do
      for _try <- 1..3, do: fire!(ctx)
      MishkaAutomation.test_connection!(ctx.connection, ctx.opts)

      assert workflow(ctx).skipping_connection_id == ctx.connection.id
      assert %{outcome: :skipped} = fire!(ctx)
    end

    @tag :capture_log
    test "a new secret saved makes its triggers start runs again", ctx do
      for _try <- 1..3, do: fire!(ctx)

      ctx.connection
      |> Ash.reload!(authorize?: false)
      |> MishkaAutomation.update_connection!(%{secret: "wh-new-secret-1"}, ctx.opts)

      assert workflow(ctx).skipping_connection_id == nil
      assert streaks(ctx) == []
    end

    @tag :capture_log
    test "the trial every 15 minutes runs again once the other side takes it", ctx do
      for _try <- 1..3, do: fire!(ctx)
      assert %DateTime{} = Ash.reload!(ctx.connection, authorize?: false).skipping_since

      # Refused: tried, and it keeps skipping; not tried again within the 15 minutes.
      assert %{failure: 0} = try_again()
      assert %DateTime{} = tried_at = Ash.reload!(ctx.connection, authorize?: false).tried_at
      assert workflow(ctx).skipping_connection_id == ctx.connection.id
      assert %{failure: 0} = try_again()
      assert Ash.reload!(ctx.connection, authorize?: false).tried_at == tried_at

      stub_net(&Req.Test.json(&1, %{"ok" => true}))
      long_ago = DateTime.add(tried_at, -Skips.try_every_minutes(), :minute)
      Ash.Seed.update!(Ash.reload!(ctx.connection, authorize?: false), %{tried_at: long_ago})
      assert %{failure: 0} = try_again()

      assert Ash.reload!(ctx.connection, authorize?: false).skipping_since == nil
      assert workflow(ctx).skipping_connection_id == nil
    end
  end

  defp try_again,
    do: AshOban.Test.schedule_and_run_triggers({MishkaAutomation.Connection, :try_again})

  describe "an answer that says nothing about the secret" do
    @tag :capture_log
    test "a 503, a 429 and no answer between refusals neither count nor start it again", ctx do
      fire!(ctx)
      fire!(ctx)

      for answer <- [&Plug.Conn.send_resp(&1, 503, "down"), &Plug.Conn.send_resp(&1, 429, "slow")] do
        stub_net(answer)
        fire!(ctx)
        assert [%{count: 2}] = streaks(ctx)
        assert %DateTime{} = Ash.reload!(ctx.connection, authorize?: false).refused_at
      end

      stub_net(&Req.Test.transport_error(&1, :timeout))
      fire!(ctx)
      assert [%{count: 2}] = streaks(ctx)
      assert %DateTime{} = Ash.reload!(ctx.connection, authorize?: false).refused_at

      stub_net(&Plug.Conn.send_resp(&1, 401, "no"))
      fire!(ctx)
      assert workflow(ctx).skipping_connection_id == ctx.connection.id
    end

    @tag :capture_log
    test "a trial that meets a 503 keeps skipping, and the next one that is taken ends it", ctx do
      for _try <- 1..3, do: fire!(ctx)

      stub_net(&Plug.Conn.send_resp(&1, 503, "down"))
      assert %{failure: 0} = try_again()

      tried = Ash.reload!(ctx.connection, authorize?: false)
      assert %DateTime{} = tried.skipping_since
      assert %DateTime{} = tried.refused_at
      assert workflow(ctx).skipping_connection_id == ctx.connection.id

      stub_net(&Req.Test.json(&1, %{"ok" => true}))
      long_ago = DateTime.add(tried.tried_at, -Skips.try_every_minutes(), :minute)
      Ash.Seed.update!(tried, %{tried_at: long_ago})
      assert %{failure: 0} = try_again()
      assert workflow(ctx).skipping_connection_id == nil
    end

    @tag :capture_log
    test "a test that meets a 503 says so and does not read as passed", ctx do
      fire!(ctx)
      stub_net(&Plug.Conn.send_resp(&1, 503, "down"))
      tested = MishkaAutomation.test_connection!(ctx.connection, ctx.opts)

      assert %{outcome: :failed, status: 503, message: why} = tested.__metadata__.test
      assert unmarked(why) =~ "says nothing about the secret"
      assert %DateTime{} = Ash.reload!(ctx.connection, authorize?: false).refused_at
    end
  end

  describe "its own number" do
    @tag :capture_log
    test "a workflow's own number beats the site's", ctx do
      MishkaCmsCore.Settings.put(Defaults.setting_keys().refused_before_skip, 5,
        site_id: ctx.site.id
      )

      assert Defaults.refused_before_skip(workflow(ctx)) == 5

      ctx.workflow
      |> Ash.reload!(authorize?: false)
      |> MishkaAutomation.update_workflow_settings!(%{refused_before_skip: 1}, ctx.opts)

      fire!(ctx)
      assert workflow(ctx).skipping_count == 1
      assert %{outcome: :skipped} = fire!(ctx)
    end

    @tag :capture_log
    test "without its own, the site's number holds", ctx do
      MishkaCmsCore.Settings.put(Defaults.setting_keys().refused_before_skip, 2,
        site_id: ctx.site.id
      )

      fire!(ctx)
      assert workflow(ctx).skipping_connection_id == nil
      fire!(ctx)
      assert workflow(ctx).skipping_count == 2
    end
  end

  describe "who may use it" do
    @tag :capture_log
    test "a refusal of who may use it counts, and a change of who may use it clears it", ctx do
      connection =
        ctx.connection
        |> Ash.reload!(authorize?: false)
        |> MishkaAutomation.update_connection!(%{unattended: false}, ctx.opts)

      for _try <- 1..3, do: fire!(ctx)
      assert workflow(ctx).skipping_connection_id == ctx.connection.id

      connection
      |> Ash.reload!(authorize?: false)
      |> MishkaAutomation.update_connection!(%{unattended: true}, ctx.opts)

      assert workflow(ctx).skipping_connection_id == nil
    end
  end
end
