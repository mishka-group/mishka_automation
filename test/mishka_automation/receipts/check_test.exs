# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.CheckTest do
  @moduledoc """
  The check `cms.receipt` (#84): only a verified receipt passes, a missing one is no result, and a
  site that keeps none skips it.
  """

  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Receipts.Check,
    pass: %{
      receipt: %{
        status: "verified",
        required: ["db"],
        stages: [%{kind: "db_read_back", name: "db", status: "verified"}]
      }
    },
    fail: %{
      receipt: %{
        status: "partial",
        required: ["db"],
        stages: [%{kind: "db_read_back", name: "db", status: "unverified"}]
      }
    }
end

defmodule MishkaAutomation.Receipts.CheckOnSiteTest do
  @moduledoc "The check `cms.receipt` over the saved receipts of a site, read by their id."

  # The core's receipts switch is the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Evals.Grader
  alias MishkaAutomation.Receipts.Check
  alias MishkaAutomation.Test.Receipts, as: Fixture

  setup do
    site = create_site!()
    Fixture.install!(site.id)
    %{site: site}
  end

  defp graded(site, receipt, options \\ %{}) do
    {:ok, options} = Grader.options(Check, options)
    Check.grade(%{data: %{"receipt" => receipt}}, options, %{site_id: site.id})
  end

  test "the receipt a step is told is read on the suite's site", ctx do
    good = Fixture.save!(ctx.site.id)
    bad = Fixture.save!(ctx.site.id, failed: true)

    assert %{status: :pass} = graded(ctx.site, %{"id" => good.receipt_id})
    assert %{status: :pass} = graded(ctx.site, good.receipt_id)

    assert %{status: :fail, reason: reason, evidence: evidence} =
             graded(ctx.site, %{"id" => bad.receipt_id, "status" => "verified"})

    assert unmarked(reason) =~ "it stopped at Read back from the database"
    assert evidence == %{receipt: bad.receipt_id, status: "failed", stage: "db_read_back"}
  end

  test "named stages must be verified, and a failed receipt never passes", ctx do
    waiting = Fixture.save!(ctx.site.id, ui: :pending, required: [:db_read_back, :ui_observed])
    failed = Fixture.save!(ctx.site.id, failed: true)
    stages = &%{"stages" => &1}

    assert %{status: :fail} = graded(ctx.site, waiting.receipt_id)
    assert %{status: :pass} = graded(ctx.site, waiting.receipt_id, stages.(["db_read_back"]))
    assert %{status: :fail} = graded(ctx.site, waiting.receipt_id, stages.(["ui_observed"]))
    assert %{status: :fail} = graded(ctx.site, waiting.receipt_id, stages.(["job_done"]))
    assert %{status: :fail} = graded(ctx.site, failed.receipt_id, stages.(["action_committed"]))
  end

  test "no receipt is no result where they are kept, and skipped where they are not", ctx do
    elsewhere = create_site!()
    Fixture.install!(elsewhere.id)
    theirs = Fixture.save!(elsewhere.id)

    assert %{status: :skipped} = graded(ctx.site, nil)

    Fixture.keep!()
    assert %{status: :no_result} = graded(ctx.site, nil)
    assert %{status: :no_result} = graded(ctx.site, "No. 12")
    assert %{status: :no_result} = graded(ctx.site, theirs.receipt_id)
  end
end
