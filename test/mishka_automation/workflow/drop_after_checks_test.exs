# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.DropAfterChecksTest.Unsure do
  @moduledoc false
  use MishkaAutomation.Evals.Grader,
    key: "probe.unsure",
    label: "Nobody answers",
    summary: "It never answers.",
    runs_on: [:step]

  @impl true
  def grade(_outcome, _options, _context), do: exit(:no_answer)
end

defmodule MishkaAutomation.Test.Hooks.UnsureGrader do
  @moduledoc false
  alias MishkaAutomation.Workflow.DropAfterChecksTest.Unsure

  def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Unsure]}}
end

defmodule MishkaAutomation.Workflow.DropAfterChecksTest do
  @moduledoc """
  A level drops one by itself when the checks of its steps held as many runs in a row as its site says
  (`MishkaAutomation.Resources.Actions.DropAfterChecks`): the ledger names the check and links the runs, who
  raised it is told, and a run that passed starts the row again.
  """
  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.LevelChange
  alias MishkaAutomation.Resources.Actions.DropAfterChecks
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Trust.DropNotice
  alias MishkaAutomation.Workflow.Trust
  alias MishkaCmsCore.Notify.Notification

  setup :automation_site

  setup do
    :ok = plug_in(:checks, MishkaAutomation.Test.Hooks.UnsureGrader)
  end

  @short %{"check" => "rule.length", "options" => %{"path" => "output.message", "most" => 10}}
  @long "A long text about tea"

  defp workflow!(ctx, level, checks \\ [@short]) do
    draft = %{
      "meta" => %{"name" => "Say it"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "a", "name" => "a"}],
      "steps" => [
        %{
          "id" => "say",
          "group" => "a",
          "type" => "flow.log",
          "name" => "Say it",
          "settings" => %{"message" => "{{input.text}}"},
          "checks" => checks
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(level)
  end

  defp ran!(ctx, workflow, texts, more \\ %{}) do
    for text <- texts do
      %{workflow_id: workflow.id, input: %{"text" => text}}
      |> Map.merge(more)
      |> start_run!(opts(ctx))

      drain()
    end

    MishkaAutomation.get_workflow!(workflow.id, opts(ctx))
  end

  defp drops(ctx, workflow) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^workflow.id and kind == :dropped)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "as many held runs in a row as the site says drop it one level, with the check and the runs",
       ctx do
    ref = watch_telemetry([DropAfterChecks.dropped_event()])
    workflow = workflow!(ctx, 3)

    assert ran!(ctx, workflow, [@long, @long]).level == 3
    refute_received {_event, ^ref, _measurements, _meta}

    dropped = ran!(ctx, workflow, [@long])
    assert dropped.level == 2
    assert dropped.draft["limits"]["level"] == 2

    assert [%{evidence: %{"held_runs" => [_a, _b, last]}} = entry] = drops(ctx, workflow)
    assert {entry.from, entry.level, entry.by_id} == {3, 2, nil}
    assert unmarked(entry.reason) =~ "By itself: its checks held 3 runs in a row"
    assert unmarked(entry.reason) =~ "##{last["number"]}"
    assert unmarked(entry.reason) =~ "Has at most this many letters"

    workflow_id = workflow.id
    assert_received {_event, ^ref, %{count: 1}, %{workflow_id: ^workflow_id, from: 3, held: 3}}
  end

  test "a run that passed starts the row again, and so does a drop; level 1 stays", ctx do
    workflow = workflow!(ctx, 2)
    assert ran!(ctx, workflow, [@long, @long, "Tea", @long, @long]).level == 2
    assert ran!(ctx, workflow, [@long]).level == 1
    assert ran!(ctx, workflow, [@long, @long, @long]).level == 1
    assert [_one] = drops(ctx, workflow)
  end

  test "a check with no answer counts; one that only writes down and a sandbox run do not", ctx do
    unsure = workflow!(ctx, 3, [%{"check" => "probe.unsure"}])
    assert ran!(ctx, unsure, ["Tea", "Tea", "Tea"]).level == 2

    notes = workflow!(ctx, 3, [Map.put(@short, "when_fails", "note")])
    assert ran!(ctx, notes, [@long, @long, @long]).level == 3

    tried = workflow!(ctx, 3)
    assert ran!(ctx, tried, [@long, @long, @long], %{sandbox: true}).level == 3
  end

  test "a workflow's own rule wins over the site's number", ctx do
    workflow = workflow!(ctx, 3)
    rule = %{runs: 30, in_a_row: 20, drop_after: 3, drop_checks: 1}

    {:ok, _set} =
      MishkaAutomation.Scope.update(workflow, :set_trust_rule, %{rule: rule}, ctx.admin)

    assert ran!(ctx, workflow, [@long]).level == 2
  end

  test "the site sets the number, and who raised it is told", ctx do
    {:ok, _saved} =
      StandIns.save_plugin_settings(ctx.admin, ctx.site.id, Trust.plugin(), %{
        "runs" => "30",
        "clean" => "20",
        "drop" => "3",
        "drop_checks" => "1",
        "spread_days" => "3",
        "window_days" => "7",
        "request_days" => "30"
      })

    assert Trust.rule(ctx.site.id).drop_checks == 1
    workflow = workflow!(ctx, 3)

    Ash.Seed.seed!(
      LevelChange,
      %{
        workflow_id: workflow.id,
        site_id: ctx.site.id,
        kind: :raised,
        from: 2,
        level: 3,
        by_id: ctx.admin.id
      },
      tenant: ctx.site.id
    )

    assert ran!(ctx, workflow, [@long]).level == 2

    assert [notice] =
             Notification
             |> Ash.Query.filter(user_id == ^ctx.admin.id and type == ^DropNotice.type())
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    assert unmarked(notice.body) =~ "\"Say it\" went from level 3 to level 2."
    assert notice.link =~ workflow.id
  end

  test "a run a person let go on over its check finished with a warning", ctx do
    workflow = workflow!(ctx, 3)
    ran!(ctx, workflow, [@long])

    MishkaAutomation.Wait
    |> Ash.Query.filter(state == :open)
    |> Ash.read_one!(opts(ctx))
    |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts(ctx))

    drain()

    assert [%{state: :succeeded, warned: true}] =
             MishkaAutomation.Run
             |> Ash.Query.filter(workflow_id == ^workflow.id)
             |> Ash.read!(opts(ctx))
  end
end
