# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunLogTest do
  @moduledoc """
  The Control room's log (`MishkaAutomation.Run.Log`): the level and the source the database
  works out for a line are the ones `level_of/1` and `source_of/1` say, and each argument of the
  read keeps only its lines. A line of no run is about a workflow or a project, whose members read it,
  or about neither, which only who holds all of Automation reads.
  """

  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Engine.Journal
  alias MishkaAutomation.Run.{Log, SiteLines}
  alias MishkaAutomation.RunEvent

  setup :automation_site

  @kinds ~w(run_started run_finished run_failed run_cancelled run_resumed step_started step_done
            step_failed step_late step_retried step_kept step_waiting wait_opened card_passed card_answered gate_opened
            chunk_step log check_info check_warn model_call mishka_blog.post_published
            tool_called tool_slow tool_refused tool_failed agent_session agent_failed agent_stopped
            connection_refused connection_failed connection_slow level_dropped budget_held budget_near
            server_stopped channel_refused channel_uncertain channel_failing)

  setup ctx do
    draft = %{
      "meta" => %{"name" => "Digest"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "wait", "name" => "wait"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "wait",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 5}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    for kind <- @kinds do
      Ash.Seed.seed!(RunEvent, %{
        site_id: ctx.site.id,
        run_id: run.id,
        kind: kind,
        message: "Line " <> kind
      })
    end

    %{run: run, workflow: workflow}
  end

  defp read(ctx, args) do
    RunEvent
    |> Ash.Query.for_read(:log, args, opts(ctx))
    |> Ash.Query.load([:level, :source, :run_number, :workflow_name])
    |> Ash.read!(opts(ctx) ++ [page: false])
  end

  test "the database's level and source of each kind are the module's", ctx do
    lines = read(ctx, %{q: "Line"})
    assert length(lines) == length(@kinds)

    for line <- lines do
      assert line.level == Log.level_of(line.kind), line.kind
      assert line.source == Log.source_of(line.kind), line.kind
    end

    assert Enum.all?(lines, &(&1.workflow_name == "Digest"))
    assert lines == Enum.sort_by(lines, & &1.seq, :desc)
  end

  test "a level keeps it and the ones above; sources keep theirs", ctx do
    warn = read(ctx, %{level: "warn", q: "Line"})
    assert Enum.all?(warn, &(&1.level in [:warn, :error]))
    assert Enum.any?(warn, &(&1.level == :warn))

    both = read(ctx, %{source: "run,decision", q: "Line"})
    assert both |> Enum.map(& &1.source) |> Enum.uniq() |> Enum.sort() == [:decision, :run]

    system = ctx |> read(%{source: "system"}) |> Enum.map(& &1.kind) |> Enum.sort()
    assert system == Enum.sort(["mishka_blog.post_published" | Log.system_kinds()])
    assert length(read(ctx, %{source: "tool"})) == 4
    assert length(read(ctx, %{source: "agent"})) == 3
    assert length(read(ctx, %{source: "channel"})) == 3
    assert [%{kind: "model_call", level: :info}] = read(ctx, %{source: "model"})
    checks = read(ctx, %{source: "check"})

    assert Enum.map(checks, &{&1.kind, &1.level}) == [
             {"check_warn", :warn},
             {"check_info", :info}
           ]
  end

  test "a run's number, its trace id and a word find its lines; another run's do not", ctx do
    other = start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))

    Ash.Seed.seed!(RunEvent, %{
      site_id: ctx.site.id,
      run_id: other.id,
      kind: "log",
      message: "Elsewhere"
    })

    runs = fn lines -> lines |> Enum.map(& &1.run_id) |> Enum.uniq() end

    assert runs.(read(ctx, %{q: Log.trace_id(ctx.run.id)})) == [ctx.run.id]
    assert runs.(read(ctx, %{q: "##{ctx.run.number}"})) == [ctx.run.id]
    assert runs.(read(ctx, %{q: "elsewhere"})) == [other.id]
    assert runs.(read(ctx, %{run_id: other.id})) == [other.id]
    assert read(ctx, %{q: "100%_off"}) == []
  end

  describe "a line of no run" do
    setup ctx do
      other = create_project!(%{name: "Elsewhere"}, opts(ctx))

      about = %{
        workflow: %{workflow_id: ctx.workflow.id},
        project: %{project_id: other.id},
        site: %{}
      }

      for {what, about} <- about do
        {:ok, _line} =
          Journal.outside(ctx.site.id, "budget_held", message: "Held: #{what}", about: about)
      end

      %{other: other}
    end

    defp held(ctx, user) do
      RunEvent
      |> Ash.Query.for_read(:log, %{q: "Held:"}, actor: user, tenant: ctx.site.id)
      |> Ash.Query.load([:workflow_name, :project_id, :by_person])
      |> Ash.read!(actor: user, tenant: ctx.site.id, page: false)
      |> Map.new(&{&1.message, &1})
    end

    test "names the workflow and the project it is about, and was written by the system", ctx do
      lines = held(ctx, ctx.admin)
      assert lines["Held: workflow"].workflow_name == "Digest"
      assert lines["Held: workflow"].project_id == ctx.project.id
      assert %{workflow_name: nil, project_id: project} = lines["Held: project"]
      assert project == ctx.other.id
      assert lines["Held: site"].project_id == nil
      assert Enum.all?(lines, fn {_message, line} -> Log.by_of(line) == :system end)
    end

    test "is read by the members of what it is about, one about neither by nobody else", ctx do
      reader =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      assert held(ctx, reader) == %{}

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: reader.id, role: :viewer},
        opts(ctx)
      )

      assert Map.keys(held(ctx, reader)) == ["Held: workflow"]
    end
  end

  test "who wrote a line: a person, a coding agent, the engine or the system", ctx do
    {:ok, _line} = Journal.outside(ctx.site.id, "level_dropped", message: "Line down")

    {:ok, _line} =
      Journal.write(ctx.run, "card_answered", message: "Line yes", meta: %{"answered_by" => "x"})

    kinds = fn by -> ctx |> read(%{by: by, q: "Line"}) |> MapSet.new(& &1.kind) end

    assert kinds.("system") == MapSet.new(["level_dropped"])
    assert kinds.("agent") == MapSet.new(~w(agent_session agent_failed agent_stopped))
    assert MapSet.member?(kinds.("person"), "card_answered")
    refute MapSet.member?(kinds.("engine"), "agent_session")
    assert MapSet.member?(kinds.("engine"), "tool_called")
  end

  test "a connection's refusals of no run are one line a minute, and a good answer none", ctx do
    connection =
      MishkaAutomation.create_connection!(
        %{
          name: "Warehouse",
          kind: "api_key",
          base_url: "https://93.184.215.14",
          secret: "wh-9f3c-secret"
        },
        opts(ctx)
      )

    call = %MishkaAutomation.ConnectionCall{
      site_id: ctx.site.id,
      connection_id: connection.id,
      outcome: :refused,
      status: 401,
      ms: 12
    }

    assert :ok = SiteLines.connection(call)
    assert :ok = SiteLines.connection(call)
    assert :ok = SiteLines.connection(%{call | outcome: :answered, status: 200})
    assert :ok = SiteLines.connection(%{call | outcome: :answered, ms: SiteLines.slow_ms()})

    assert [slow, refused] =
             ctx |> read(%{source: "system", q: "Warehouse"}) |> Enum.reject(& &1.run_id)

    assert {slow.kind, slow.level} == {"connection_slow", :warn}
    assert {refused.kind, refused.level} == {"connection_refused", :error}
    assert refused.meta["connection_id"] == connection.id
    refute inspect([slow, refused]) =~ "wh-9f3c-secret"
  end

  test "a site reads only its own lines", _ctx do
    other = create_site!(name: "elsewhere")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert RunEvent
           |> Ash.Query.for_read(:log, %{}, actor: admin, tenant: other.id)
           |> Ash.read!(actor: admin, tenant: other.id, page: false) == []
  end
end
