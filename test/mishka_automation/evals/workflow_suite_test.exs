# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.WorkflowSuiteTest do
  @moduledoc """
  What a workflow's suite says and keeps before and between its runs (#330): the most a run may cost,
  and what an example read outside, forgotten by hand by the people of its site and by a master.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  require Ash.Query

  alias MishkaAutomation.{EvalCase, Evals, Scope}
  alias MishkaAutomation.Test.{BlogDesk, UrlToDraft}

  setup :automation_site

  setup ctx do
    :ok = BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: ctx.site.id
      )

    ctx = %{ctx | admin: admin}
    price = {"1", "5"}
    prices = %{"stand-in-small" => price, "stand-in-large" => price}
    ctx = Map.merge(ctx, UrlToDraft.models!(ctx.site, admin, prices))
    workflow = UrlToDraft.made!(ctx)
    Map.merge(ctx, %{workflow: workflow, suite: workflow_suite!(workflow, admin)})
  end

  defp mugs!(suite, name, about) do
    example!(suite, name,
      input: %{"start" => %{"url" => "http://93.184.215.14/" <> about}},
      expect: [{"rule.shape", %{step: "write"}}]
    )
  end

  test "a run's most is said for each example and try, held to the suite's cap", ctx do
    suite = workflow_suite!(ctx.workflow, ctx.admin, cap: nil, tries: 1)
    assert Evals.at_most(suite) == nil

    mugs!(suite, "The mugs", "mugs")
    one = Evals.at_most(suite)
    assert Decimal.gt?(one, 0)

    thrice = %{suite | tries: 3}
    assert Decimal.equal?(Evals.at_most(thrice), Decimal.mult(one, 3))
    assert Decimal.equal?(Evals.at_most(%{thrice | cap: Decimal.new("0.01")}), "0.01")
  end

  test "a model with no known price says so, never a run that costs nothing", ctx do
    mugs!(ctx.suite, "The mugs", "mugs")

    MishkaAutomation.Model
    |> Ash.Query.filter(true)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.each(fn model ->
      model
      |> Ash.Changeset.new()
      |> Ash.Changeset.force_change_attributes(%{price_in: nil, price_out: nil})
      |> Ash.Changeset.for_update(:update, %{}, opts(ctx))
      |> Ash.update!()
    end)

    assert Evals.at_most(ctx.suite) == :unpriced
  end

  test "an example forgets what it read, by the people of its site and by a master alone", ctx do
    kase = mugs!(ctx.suite, "The mugs", "mugs")
    master = create_user_with_permissions!(["*"], site_id: nil)
    other = create_site!()

    outsider =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    read = %{"fetch" => %{"outcome" => "ok", "output" => %{"body" => "Mugs."}}}

    for actor <- [ctx.admin, master] do
      kept = keep!(kase, read)
      assert {:ok, %{kept: kept}} = Scope.update(kept, :fetch_again, %{}, actor)
      assert kept == %{}
    end

    kept = keep!(kase, read)
    assert {:error, _refused} = Scope.update(kept, :fetch_again, %{}, outsider)
    assert Ash.get!(EvalCase, kase.id, tenant: ctx.site.id, authorize?: false).kept == read
  end

  defp keep!(kase, read) do
    kase
    |> Ash.Changeset.for_update(:keep_reads, %{kept: read}, authorize?: false)
    |> Ash.update!()
  end
end
