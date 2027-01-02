# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.ControlRoomLogTest do
  @moduledoc """
  What a site's person sees of a run on the Control room (#79): an agent asks a model, uses a tool of
  the hub and is checked, and the run's trace has a row for each under the step, which opens the page
  of what it names. In the log, the model's and the tool's lines name what they called, with links to
  it, and a connection that was refused has its line outside every run.
  """
  # The step types, the hub's test tools and the stand-in's provider are plugins on global events;
  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Engine.Journal
  alias MishkaAutomation.{LogExport, Run, RunEvent, StepRun}
  alias MishkaAutomation.Run.LogFile
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @path "/admin/dashboard/automation/control"
  @read "hub_test:project:read"

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@read), :alone)
    stand_in = AI.stand_in!()

    %{provider: provider} =
      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        models: ["agent-model"],
        prices: %{"agent-model" => {3, 15}},
        fallback: false
      )

    AI.expect_call(stand_in, {:tool_calls, [{"hub_test-project-read", %{}}]})
    AI.expect_call(stand_in, {:text, "One project.", usage: %{in: 316, out: 40}})
    %{provider: provider}
  end

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Agent desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "agent", "name" => "agent"}],
      "steps" => [
        %{
          "id" => "agent",
          "group" => "agent",
          "type" => "ai.agent",
          "name" => "Agent",
          "settings" => %{"prompt" => "Which projects?", "tools" => [@read], "max_tokens" => 128},
          "checks" => [
            %{
              "check" => "rule.length",
              "options" => %{"path" => "output.text", "unit" => "letters", "most" => 60}
            }
          ]
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    {workflow, Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)}
  end

  defp open(ctx, path) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), ctx.admin), path)
    render_async(view)
    view
  end

  defp line!(ctx, kind) do
    RunEvent
    |> Ash.Query.filter(kind == ^kind)
    |> Ash.Query.sort(seq: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  test "a model call, a tool and a check are rows under their step, each with its page", ctx do
    {workflow, run} = run!(ctx)
    assert run.state == :succeeded

    view = open(ctx, @path <> "?trace=#{run.id}")
    span = &"a[href='#{&2}'] [data-testid=control-span][data-kind=#{&1}]"

    assert has_element?(
             view,
             span.("ai", Routes.provider_path(ctx.provider.slug, nil, ctx.site.id)),
             "agent-model"
           )

    assert has_element?(view, span.("tool", Routes.tool_path(@read, nil, ctx.site.id)), @read)
    assert has_element?(view, span.("check", Routes.findings_path(workflow.id)))
    # Two answers of the model and one tool.
    assert has_element?(view, "[data-testid=control-trace-stats] [data-role=stat]", ~r/Calls\s*3/)
  end

  test "the lines of a model and a tool name them, with links to their pages", ctx do
    {_workflow, _run} = run!(ctx)
    view = open(ctx, @path)
    row = fn kind -> "[data-testid=control-line][data-seq='#{line!(ctx, kind).seq}']" end

    model = row.("model_call")
    assert has_element?(view, model, "Tokens in")
    assert has_element?(view, model, "316")

    assert has_element?(
             view,
             model <> " a[href='#{Routes.provider_path(ctx.provider.slug, nil, ctx.site.id)}']"
           )

    tool = row.("tool_called")
    assert has_element?(view, tool <> "[data-source=tool]", @read)
    assert has_element?(view, tool <> " a[href='#{Routes.tool_path(@read, nil, ctx.site.id)}']")
  end

  test "lines written before they named what they called still open, stand in the trace and export",
       ctx do
    {_workflow, run} = run!(ctx)

    [step_run | _tries] =
      Ash.read!(Ash.Query.filter(StepRun, run_id == ^run.id),
        tenant: ctx.site.id,
        authorize?: false
      )

    old = [
      {"model_call",
       %{
         "model" => "old-model",
         "tokens_in" => 7,
         "tokens_out" => 3,
         "cache_read" => 0,
         "cost" => nil
       }},
      {"check_info", %{}},
      {"wait_opened", %{"attempt" => 1, "visit" => 1, "until" => nil}},
      {"card_answered", %{"wait_id" => run.id, "answered_by" => ctx.admin.id}}
    ]

    {:ok, _lines} =
      Journal.write_many(
        run,
        for {kind, meta} <- old do
          {kind,
           message: "Before: #{kind}", meta: meta, step_run: step_run, key: "before:#{kind}"}
        end
      )

    view = open(ctx, @path <> "?level=debug&trace=#{run.id}")

    for {kind, _meta} <- old do
      row = "[data-testid=control-line][data-seq='#{line!(ctx, kind).seq}']"
      assert has_element?(view, row, "Before: #{kind}")
    end

    model = "[data-testid=control-line][data-seq='#{line!(ctx, "model_call").seq}']"
    assert has_element?(view, model, "old-model")
    refute has_element?(view, model <> " a[href*='/settings/providers/']")
    assert has_element?(view, "[data-testid=control-span][data-kind=ai]", "old-model")

    for format <- [:csv, :jsonl, :otel] do
      export =
        MishkaAutomation.make_log_export!(
          %{levels: [:debug, :info, :warn, :error], format: format, leave_out_text: false},
          opts(ctx)
        )

      drain()
      {:ok, %{body: body}} = LogExport |> Ash.get!(export.id, opts(ctx)) |> LogFile.file()
      for {kind, _meta} <- old, do: assert(body =~ "Before: #{kind}")
    end
  end

  test "an export without the text still names the model, the tool and its server", ctx do
    {_workflow, run} = run!(ctx)

    [step_run | _tries] =
      Ash.read!(Ash.Query.filter(StepRun, run_id == ^run.id),
        tenant: ctx.site.id,
        authorize?: false
      )

    {:ok, _lines} =
      Journal.write_many(run, [
        {"model_call",
         message: "PROMPT-TEXT",
         meta: %{
           "model" => "small-1",
           "tokens_in" => 7,
           "tokens_out" => 3,
           "prompt" => "PROMPT-TEXT"
         },
         step_run: step_run,
         key: "a"},
        {"tool_called",
         message: "PROMPT-TEXT",
         meta: %{
           "tool" => "posts.read",
           "server" => "Docs",
           "ms" => 9,
           "arguments" => "PROMPT-TEXT"
         },
         step_run: step_run,
         key: "b"},
        {"log_info",
         message: "PROMPT-TEXT",
         meta: %{"level" => "info", "tool" => "PROMPT-TEXT"},
         step_run: step_run,
         key: "c"}
      ])

    [csv, jsonl, otel] =
      for format <- [:csv, :jsonl, :otel] do
        levels = [:debug, :info, :warn, :error]
        export = MishkaAutomation.make_log_export!(%{levels: levels, format: format}, opts(ctx))
        drain()
        {:ok, %{body: body}} = LogExport |> Ash.get!(export.id, opts(ctx)) |> LogFile.file()
        refute body =~ "PROMPT-TEXT"
        body
      end

    lines = jsonl |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)

    assert %{"model" => "small-1", "tokens_in" => 7, "tokens_out" => 3} =
             Enum.find(lines, &(&1["model"] == "small-1"))

    assert %{"tool" => "posts.read", "server" => "Docs", "took" => 9} =
             Enum.find(lines, &(&1["tool"] == "posts.read"))

    assert csv =~ "small-1,7,3,"
    assert csv =~ "posts.read,Docs,"
    assert otel =~ ~s("mishka.model")
    assert otel =~ ~s("mishka.tool")
  end

  test "a connection refused outside every run is a line that says no run", ctx do
    connection =
      MishkaAutomation.create_connection!(
        %{
          name: "Warehouse API",
          kind: "api_key",
          base_url: "https://93.184.215.14",
          secret: "wh-9f3c-secret"
        },
        opts(ctx)
      )

    stub_net(&Plug.Conn.send_resp(&1, 401, "no"))
    {:ok, _tested} = MishkaAutomation.test_connection(connection, opts(ctx))

    assert %{run_id: nil, seq: seq} = line!(ctx, "connection_refused")
    view = open(ctx, @path)
    row = "[data-testid=control-line][data-seq='#{seq}'][data-level=error]"

    assert has_element?(view, row, "Warehouse API")
    assert has_element?(view, row <> " [data-testid=control-line-no-run]", "no run")
    refute has_element?(view, row <> " [data-testid=control-line-trace]")
    page = Routes.connection_path(%{slug: connection.id, site_id: ctx.site.id}, site: true)
    assert has_element?(view, row <> ~s( a[href="#{page}"]))
    refute render(view) =~ "wh-9f3c-secret"
  end
end
