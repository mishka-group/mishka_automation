# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ConnectionSecretsTest do
  @moduledoc """
  An `http` step that names a connection sends its secret on the request and writes it nowhere: not
  in the draft, the version, the run's input, data or definition, a step run's input or output, the
  journal, the step's log, or an export. A sandbox run opens no secret. A connection is sent only
  to its own host, never while paused, and a refusal from the other side shows as its health.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.StepTypes.Net

  @base "http://93.184.215.14"
  @secret "wh-9f3c1d7e-secret-value"

  setup :set_req_test_to_shared

  setup do
    test = self()

    Req.Test.stub(Net, fn conn ->
      send(test, {:request_left, conn.request_path, Plug.Conn.get_req_header(conn, "x-api-key")})
      Req.Test.json(conn, %{"ok" => true})
    end)

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = MishkaAutomation.create_project!(%{name: "Shop"}, opts)

    connection =
      MishkaAutomation.create_connection!(
        %{name: "Warehouse API", kind: "api_key", base_url: @base, secret: @secret},
        opts
      )

    %{site: site, admin: admin, opts: opts, project: project, connection: connection}
  end

  defp workflow!(ctx, url) do
    draft = %{
      "meta" => %{"name" => "Ask the warehouse"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "stock",
          "group" => "main",
          "type" => "http",
          "name" => "Read the stock",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"connection" => "warehouse api", "url" => url, "method" => "POST"}
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(ctx.opts)
    |> MishkaAutomation.publish_workflow!(ctx.opts)
  end

  defp start!(ctx, workflow, sandbox \\ false) do
    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, input: %{"sku" => "A-1"}, sandbox: sandbox},
        ctx.opts
      )

    drain()
    MishkaAutomation.get_run!(run.id, ctx.opts)
  end

  defp step_runs(ctx, run),
    do: ctx.opts |> MishkaAutomation.list_step_runs!() |> Enum.filter(&(&1.run_id == run.id))

  defp refute_secret(value, where),
    do: refute(inspect(value, limit: :infinity, printable_limit: :infinity) =~ @secret, where)

  test "the secret goes on the request and into no row, line or file", ctx do
    workflow = workflow!(ctx, "/stock")

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_connection, :opened]
      ])

    run = start!(ctx, workflow)

    assert run.state == :succeeded
    assert_received {:request_left, "/stock", [@secret]}
    assert_received {[:mishka_cms, :automation_connection, :opened], ^ref, _, meta}
    assert meta.connection == "warehouse api"
    refute_secret(meta, "telemetry")

    workflow = MishkaAutomation.get_workflow!(workflow.id, ctx.opts)
    refute_secret(workflow.draft, "the draft")
    refute_secret(MishkaAutomation.list_versions!(workflow.id, ctx.opts), "the versions")
    refute_secret(Map.take(run, [:input, :data, :definition, :error]), "the run")

    [step_run] = step_runs(ctx, run)
    assert step_run.input["settings"]["connection"] == "warehouse api"
    refute_secret(Map.take(step_run, [:input, :output, :error]), "the step run")

    refute_secret(MishkaAutomation.run_journal!(run.id, ctx.opts), "the journal")
    refute_secret(MishkaAutomation.step_log!(step_run.id, ctx.opts), "the step's log")

    columns = Enum.map(MishkaAutomation.Run.Export.groups(), & &1.key)

    for format <- [:csv, :jsonl] do
      export =
        MishkaAutomation.make_run_export!(
          %{range: :today, format: format, columns: columns},
          ctx.opts
        )

      refute export.body =~ @secret
    end

    stored = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
    refute_secret(stored, "the connection as it is read")
    assert stored.last_used_at
  end

  test "a sandbox run records the call by the connection's name and opens no secret", ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_connection, :opened]
      ])

    run = start!(ctx, workflow!(ctx, "/stock"), true)

    assert run.state == :succeeded
    refute_received {:request_left, _path, _key}
    refute_received {[:mishka_cms, :automation_connection, :opened], ^ref, _, _}

    [step_run] = step_runs(ctx, run)
    assert %{recorded: true, output: %{"would" => would}} = step_run
    assert %{"connection" => "warehouse api", "url" => "/stock"} = would
    refute_secret(step_run, "the recorded step")
    assert is_nil(MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts).last_used_at)
  end

  test "a connection is sent only to its own host", ctx do
    run = start!(ctx, workflow!(ctx, "http://8.8.8.8/steal"))

    assert run.state == :failed
    refute_received {:request_left, _path, _key}
    assert run.error =~ "may be sent only to 93.184.215.14"
  end

  test "a paused connection is not used, and a refusal shows as its health", ctx do
    paused = MishkaAutomation.update_connection!(ctx.connection, %{paused: true}, ctx.opts)
    run = start!(ctx, workflow!(ctx, "/stock"))

    assert run.state == :failed
    assert run.error =~ ~s("Warehouse API" is paused)
    refute_received {:request_left, _path, _key}

    MishkaAutomation.update_connection!(paused, %{paused: false}, ctx.opts)
    Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 401, "no"))
    run = start!(ctx, workflow!(ctx, "/stock"))

    assert run.state == :failed

    assert %{health: :refused} =
             MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts ++ [load: [:health]])
  end
end
