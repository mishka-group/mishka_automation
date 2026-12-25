# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsModelTest do
  @moduledoc """
  A model is tried before anyone switches to it (#334), on a workflow that writes a title with twelve
  examples: the other model answers beside the one in use, nothing changes, and once it is taken the
  publish finds its answers and asks nothing again. A model that is under the bar for sure says so, and
  a trial over many suites says each one's share. The models are the stand-in's, answered by which was asked.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Titles}
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{EvalFullRun, EvalSuite, Scope, Workflow}
  alias MishkaAutomation.Evals.{OnModel, Overview, Publish}
  alias MishkaCmsCore.Install.Extensions

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    ctx = ready!(ctx)
    {workflow, suite} = titles!(ctx, "Titles", 12)
    Map.merge(ctx, %{workflow: workflow, suite: suite})
  end

  defp ask(ctx, input, suite \\ nil), do: Scope.update(suite || ctx.suite, :ask, input, ctx.admin)

  defp shown(suite, ctx) do
    EvalSuite |> Ash.Query.for_read(:shown, %{id: suite.id}, opts(ctx)) |> Ash.read_one!()
  end

  defp row(ctx, id, suite \\ nil),
    do:
      (suite || ctx.suite) |> shown(ctx) |> OnModel.table(ctx.admin) |> Enum.find(&(&1.id == id))

  defp look(ctx) do
    Workflow
    |> Ash.get!(ctx.workflow.id, [load: [:live_version]] ++ opts(ctx))
    |> Publish.look()
  end

  test "it answers beside the model in use, changes nothing, and its publish asks nothing again",
       ctx do
    assert %{in_use?: false, standing: :none, run: nil} = row(ctx, ctx.large)

    answers!(ctx, 24, &large?(&1, [7]))
    assert {:ok, _asked} = ask(ctx, %{model: ctx.large})
    run = tried!(ctx.suite)

    assert %{why: "model", state: :apart, cases: 12, passing: 11} = run
    assert %{"same" => 11, "worse" => 1} = run.report["publish"]
    assert %{in_use?: false, standing: :above, pale?: true, old?: false} = row(ctx, ctx.large)
    assert %{in_use?: true, standing: :above, run: %{passing: 12}} = row(ctx, ctx.small)
    assert %{state: :nothing} = look(ctx)

    put_in_draft!(ctx)
    assert %{state: :tried, said: :stop, run: %{id: id}} = look(ctx)
    assert id == run.id
  end

  # What a person writes in the draft themselves is what the trial tried.
  defp put_in_draft!(ctx) do
    draft = OnModel.put(ctx.workflow.draft, ctx.suite, %{"model" => ctx.large})
    {:ok, _workflow} = Scope.update(ctx.workflow, :save_draft, %{draft: draft}, ctx.admin)
  end

  test "a model under the bar for sure says so in its row", ctx do
    answers!(ctx, 24, &large?(&1, 1..9))
    assert {:ok, _asked} = ask(ctx, %{model: ctx.large})
    assert %{passing: 3} = tried!(ctx.suite)
    assert %{standing: :under, pale?: false} = row(ctx, ctx.large)
  end

  test "the model in use, one of no provider, and a job no step does have nothing to try", ctx do
    for {input, said} <- [
          {%{model: ctx.small}, "already"},
          {%{model: Ash.UUID.generate()}, "is off"},
          {%{model: ctx.large, job: "fast_cheap"}, "this job"}
        ] do
      assert {:error, error} = ask(ctx, input)
      assert Exception.message(error) =~ said
    end

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:evals"], site_id: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             Scope.update(ctx.suite, :ask, %{model: ctx.large}, viewer)
  end

  test "a night that asked tries the model it falls back to, within its cap and once a week",
       ctx do
    # A new site's hub has its tools once the extension is installed on it.
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    night = fn ->
      EvalFullRun
      |> Ash.Changeset.for_create(:night, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.create!()
      |> turns!([ctx.suite])
    end

    # Twelve on the model of its job, then the same twelve on the one behind it.
    answers!(ctx, 24, &large?(&1, [7]))
    full = night.()

    assert %{why: "fallback", state: :apart, cases: 12, passing: 11, full_run_id: id, cap: cap} =
             back = OnModel.fallen_back(ctx.suite, ctx.admin)

    assert id == full.id
    assert back.about["models"] == ["stand-in-large"]
    assert Decimal.compare(cap, "3") == :lt

    # It is no result of the suite, nor of the night.
    assert %{last_run: %{why: "night", passing: 12}} = shown(ctx.suite, ctx)
    # The hub's own suite ran beside it, with no model.
    assert %{cases: 24, passing: 24, ended: 2} = Overview.full(ctx.admin)

    # Nothing changed, so the next night asks neither.
    _full = night.()
    assert OnModel.fallen_back(ctx.suite, ctx.admin).id == back.id
  end

  test "a trial of two suites, one case in five, says each one's share", ctx do
    {_workflow, cups} = titles!(ctx, "Cups", 12)
    input = %{suite_ids: [ctx.suite.id, cups.id], model: ctx.large, share: :fifth, cap: 1}
    {:ok, full} = Scope.create(EvalFullRun, :try_model, input, ctx.admin, ctx.site.id)
    assert %{state: :running, model: "stand-in-large", tried: []} = Overview.trial(ctx.admin)
    assert Overview.full(ctx.admin) == nil

    # Both models on three of the twelve of each.
    answers!(ctx, 60)
    turns!(full, [ctx.suite, cups])

    assert %{state: :done, tried: [_one, _two] = tried} = trial = Overview.trial(ctx.admin)

    assert for(run <- tried, do: {run.why, run.cases, run.standing}) ==
             [{"model", 3, :above}, {"model", 3, :above}]

    assert Decimal.compare(trial.cost, 0) == :gt

    # A first look is no whole trial, so it is no share of the table.
    assert %{run: nil} = row(ctx, ctx.large)
  end

  defp turns!(full, suites) do
    for _turn <- 0..length(suites) do
      Oban.drain_queue(queue: :automation, with_safety: false)
      tried!(hd(suites))
    end

    Ash.get!(EvalFullRun, full.id, tenant: full.site_id, authorize?: false)
  end
end
