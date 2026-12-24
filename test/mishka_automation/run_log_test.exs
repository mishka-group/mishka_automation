# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunLogTest do
  @moduledoc """
  The Control room's log (`MishkaAutomation.Run.Log`): the level and the source the database
  works out for a line are the ones `level_of/1` and `source_of/1` say, and each argument of the
  read keeps only its lines.
  """

  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Run.Log
  alias MishkaAutomation.RunEvent

  setup :automation_site

  @kinds ~w(run_started run_finished run_failed run_cancelled run_resumed step_started step_done
            step_failed step_late step_retried step_kept step_waiting wait_opened card_passed card_answered gate_opened
            chunk_step log check_info check_warn model_call mishka_blog.post_published)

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

    assert [%{kind: "mishka_blog.post_published"}] = read(ctx, %{source: "system"})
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

  test "a site reads only its own lines", _ctx do
    other = create_site!(name: "elsewhere")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert RunEvent
           |> Ash.Query.for_read(:log, %{}, actor: admin, tenant: other.id)
           |> Ash.read!(actor: admin, tenant: other.id, page: false) == []
  end
end
