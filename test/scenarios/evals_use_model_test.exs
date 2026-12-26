# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsUseModelTest do
  @moduledoc """
  A tried model is put to use (#43, #69): a workflow whose examples passed on it goes live with it at once, one
  with other changes in its draft keeps it there, somebody else's asks its owner in Decisions, and a part's
  suite gives it the job its examples ask. What no person may choose is refused with its reason.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Titles}
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{EvalRun, ModelJob, ModelProviderKey, Scope, Wait, Workflow}
  alias MishkaAutomation.Evals.{OnModel, Safety, UseModel}

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    ctx = ready!(ctx)
    {workflow, suite} = titles!(ctx, "Titles", 12)
    sandboxed!(ctx, workflow)
    ref = :telemetry_test.attach_event_handlers(self(), [UseModel.event()])
    on_exit(fn -> :telemetry.detach(ref) end)
    Map.merge(ctx, %{workflow: workflow, suite: suite, ref: ref})
  end

  defp base(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp part(ctx, suite \\ nil, actor \\ nil),
    do: UseModel.part(suite || ctx.suite, %{"model" => ctx.large}, actor || ctx.admin)

  defp trial!(ctx, long \\ []) do
    answers!(ctx, 24, &large?(&1, long))
    {:ok, _asked} = Scope.update(ctx.suite, :ask, %{model: ctx.large}, ctx.admin)
    tried!(ctx.suite)
  end

  defp workflow(ctx),
    do: Ash.get!(Workflow, ctx.workflow.id, [load: [:live_version]] ++ base(ctx))

  defp models(%{live_version: %{definition: %{"steps" => steps}}}),
    do: Enum.map(steps, & &1["settings"]["model_id"])

  defp editor!(ctx, permissions) do
    user = create_user_with_permissions!(permissions, site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: user.id, role: :editor},
      base(ctx)
    )

    user
  end

  test "a workflow that passed goes live with it at once, and its examples are asked nothing again",
       ctx do
    trial!(ctx)

    assert %{stands: :above, state: :now, mine?: true, why: nil} = part = part(ctx)
    assert UseModel.kept(part) == nil
    assert UseModel.put(part, ctx.admin) == {:live, 2}
    assert models(workflow(ctx)) == [ctx.large]

    {event, ref, id} = {UseModel.event(), ctx.ref, ctx.suite.id}
    assert_received {^event, ^ref, %{count: 1}, %{how: :live, suite_id: ^id}}

    assert %{state: :same} = used = part(ctx)
    assert {:kept, "This model is in use there already."} = UseModel.put(used, ctx.admin)
  end

  test "a draft with other changes keeps it for its publish, and so does one nobody tried", ctx do
    assert {:draft, untried} = ctx |> part() |> UseModel.put(ctx.admin)
    assert untried =~ "tries the cases on this model first"
    assert %{number: 1} = workflow(ctx).live_version

    trial!(ctx)
    draft = put_in(ctx.workflow.draft, ["steps", Access.at(0), "title"], "Write of mugs")
    {:ok, _saved} = Scope.update(workflow(ctx), :save_draft, %{draft: draft}, ctx.admin)

    assert {:draft, why} = ctx |> part() |> UseModel.put(ctx.admin)
    assert why =~ "other changes"
    assert %{live_version: %{number: 1}, draft: kept} = workflow(ctx)
    assert %{"steps" => [%{"title" => "Write of mugs"} = step]} = kept
    assert step["settings"]["model_id"] == ctx.large
  end

  test "one that must pass and fell keeps it in the draft, though the suite is at its bar", ctx do
    trial!(ctx, [7])
    assert %{stands: :above, why: nil} = part = part(ctx)
    assert UseModel.kept(part) =~ "must pass"
    assert {:draft, why} = UseModel.put(part, ctx.admin)
    assert why =~ "must pass"
    assert %{live_version: %{number: 1}} = workflow(ctx)
  end

  test "under the bar, failed by Safety, off, or without a key it is refused with the reason",
       ctx do
    trial!(ctx, 1..9)
    assert %{stands: :under, why: under} = part = part(ctx)
    assert under =~ "under the bar"
    assert UseModel.put(part, ctx.admin) == {:kept, under}
    assert UseModel.ask(part, ctx.admin) == {:kept, under}

    Safety.keep([ctx.large], ctx.site.id, {:failed, "A key stays out of the draft"})
    assert part(ctx).why =~ "Safety"

    Safety.keep([ctx.large], ctx.site.id, :passed)

    ModelProviderKey
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Ash.bulk_destroy!(:remove, %{}, tenant: ctx.site.id, authorize?: false)

    assert part(ctx).why =~ "has no key now"
    assert models(workflow(ctx)) == [nil]
  end

  test "Knowledge's search and Safety take no model from here", ctx do
    for subject <- ["knowledge.search", "automation.safety"] do
      suite = suite!(ctx.site, subject)
      refute UseModel.takes?(suite)
      assert %{does: nil, why: "Its model is not changed from here."} = part(ctx, suite)
    end
  end

  test "somebody else's workflow is asked of its owner once, and their yes puts it live", ctx do
    trial!(ctx)
    helper = editor!(ctx, ["admin:dashboard:automation:evals:write"])

    assert %{mine?: false, why: nil} = part = part(ctx, nil, helper)
    assert UseModel.ask(part, helper) == :asked
    assert UseModel.ask(part, helper) == :asked
    assert models(workflow(ctx)) == [nil]

    assert [{model, card_id}] = ctx.suite |> UseModel.waiting() |> Map.to_list()
    assert model == ctx.large

    card = Ash.get!(Wait, card_id, action: :engine_read, tenant: ctx.site.id, authorize?: false)
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, base(ctx))

    assert models(workflow(ctx)) == [ctx.large]
    assert UseModel.waiting(ctx.suite) == %{}
  end

  test "a no leaves the model, and a model put to use meanwhile ends its card", ctx do
    trial!(ctx)
    helper = editor!(ctx, ["admin:dashboard:automation:evals:write"])
    ask = fn -> ctx |> part(nil, helper) |> UseModel.ask(helper) end

    :asked = ask.()
    [card_id] = Map.values(UseModel.waiting(ctx.suite))
    card = Ash.get!(Wait, card_id, action: :engine_read, tenant: ctx.site.id, authorize?: false)
    no = %{"answer" => "rejected", "note" => "Not now"}
    MishkaAutomation.answer_wait!(card, no, base(ctx))
    assert models(workflow(ctx)) == [nil]

    :asked = ask.()
    assert {:live, 2} = ctx |> part() |> UseModel.put(ctx.admin)
    assert UseModel.waiting(ctx.suite) == %{}
  end

  describe "a part with no workflow" do
    setup ctx do
      suite = suite!(ctx.site, "automation.steps", bar: 90)
      steps = [%{"id" => "say", "type" => "ai.generate", "settings" => %{"job" => "default"}}]

      example!(suite, "One title",
        input: %{"steps" => steps, "start" => %{"about" => "a mug"}},
        expect: [{"rule.length", %{path: "steps.say.output.text", unit: "letters", most: 60}}]
      )

      %{steps: suite}
    end

    # What a whole trial of the suite left: its counts are all that is read.
    defp left!(ctx, suite, passing, cases, more \\ %{}) do
      now = DateTime.utc_now()

      Ash.Seed.seed!(
        EvalRun,
        Map.merge(
          %{
            suite_id: suite.id,
            site_id: ctx.site.id,
            why: "model",
            state: :apart,
            asked_for: %{"model" => ctx.large, "mark" => "m"},
            cases: cases,
            passing: passing,
            started_at: now,
            finished_at: now
          },
          more
        ),
        tenant: ctx.site.id
      )
    end

    defp job(ctx, job) do
      ModelJob
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.find(&(&1.job == job))
    end

    test "gives the job its examples ask the model, and leaves the job's effort and the rest",
         ctx do
      assert %{does: {:jobs, ["default"]}, why: why} = part(ctx, ctx.steps)
      assert why =~ "Try it on these cases first"

      left!(ctx, ctx.steps, 12, 12)
      before = job(ctx, "default")
      other = job(ctx, "fast_cheap")

      assert %{why: nil, stands: :above, mine?: true} = part = part(ctx, ctx.steps)
      assert UseModel.followers(["default"], ctx.site.id) == 1
      assert UseModel.put(part, ctx.admin) == {:jobs, ["default"]}

      assert %{model_id: id, effort: effort} = job(ctx, "default")
      assert {id, effort} == {ctx.large, before.effort}
      assert job(ctx, "fast_cheap").model_id == other.model_id
      assert %{state: :same} = part(ctx, ctx.steps)
    end

    test "is not tried on the model that does its job already", ctx do
      assert {:error, "The steps use this model already."} = OnModel.asking(ctx.steps, ctx.small)
      assert {:ok, %{"model" => _large}} = OnModel.asking(ctx.steps, ctx.large)
      assert for({_name, id} <- OnModel.other_models(ctx.steps), do: id) == [ctx.large]
      assert for({_name, id} <- OnModel.other_models(ctx.suite), do: id) == [ctx.large]
    end

    test "shows the newest answer of the model in use, its own run's or a trial's", ctx do
      about = %{"models" => ["stand-in-small"]}
      week = DateTime.add(DateTime.utc_now(), -7, :day)
      own = %{why: "hand", state: :done, asked_for: %{}, about: about, finished_at: week}
      left!(ctx, ctx.steps, 8, 10, own)
      assert {:unsure, 8} = in_use(ctx)

      left!(ctx, ctx.steps, 9, 10, %{asked_for: %{"model" => ctx.small}, about: about})
      assert {:above, 9} = in_use(ctx)

      left!(ctx, ctx.steps, 8, 10, %{own | finished_at: DateTime.utc_now()})
      assert {:unsure, 8} = in_use(ctx)
    end

    defp in_use(ctx) do
      %{rows: rows} = OnModel.matrix(ctx.admin)
      %{cells: cells} = Enum.find(rows, &(&1.suite.id == ctx.steps.id))
      assert %{in_use?: true, standing: standing, run: run} = cells[ctx.small]
      {standing, run.passing}
    end

    test "keeps its job where another suite of that job fell on the model", ctx do
      left!(ctx, ctx.steps, 12, 12)
      left!(ctx, ctx.suite, 2, 12)
      assert unmarked(part(ctx, ctx.steps).why) =~ ~s("Titles" falls on this model)
    end

    test "is asked of who holds the settings by a person who does not", ctx do
      left!(ctx, ctx.steps, 12, 12)
      helper = editor!(ctx, ["admin:dashboard:automation:evals:write"])

      assert %{mine?: false} = part = part(ctx, ctx.steps, helper)
      assert UseModel.ask(part, helper) == :asked
      assert job(ctx, "default").model_id == ctx.small

      [card_id] = Map.values(UseModel.waiting(ctx.steps))
      card = Ash.get!(Wait, card_id, action: :engine_read, tenant: ctx.site.id, authorize?: false)
      MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, base(ctx))
      assert job(ctx, "default").model_id == ctx.large
    end
  end
end
