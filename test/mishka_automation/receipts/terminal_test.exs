# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.TerminalTest do
  @moduledoc """
  Receipts in IEx and in a terminal (#86): one in words, the newest as lines and as JSON, new ones as
  they arrive, read as a person whose permissions hold.
  """

  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureIO

  alias MishkaAutomation.Receipts
  alias MishkaAutomation.Receipts.Terminal
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias Mix.Tasks.MishkaAutomation.Receipts, as: Printed

  setup do
    site = create_site!()
    Fixture.install!(site.id)
    %{site: site, master: create_user_with_permissions!(["admin:dashboard:*"])}
  end

  test "show prints each stage with what was expected and seen", ctx do
    receipt = Fixture.save!(ctx.site.id, failed: true)
    printed = capture_io(fn -> Receipts.show(receipt.receipt_id) end)

    assert printed =~ "blog:blog_post:publish: Failed"
    assert printed =~ ~r/verified +app +Action committed/
    assert printed =~ ~r/failed +db +Read back from the database/
    assert printed =~ ~s(expected status: "published")
    assert printed =~ ~s(observed status: "draft")
    refute printed =~ "\u2068"

    assert capture_io(fn -> Receipts.show("rcpt_none") end) =~ "No receipt rcpt_none"
  end

  test "recent prints the newest last, by its options, and the task prints the same", ctx do
    other = create_site!()
    Fixture.install!(other.id)
    Fixture.save!(other.id, operation: "terminal:other_site:act")
    old = DateTime.add(DateTime.utc_now(), -2, :hour)
    Fixture.save!(ctx.site.id, operation: "an:old:one", finished_at: old)
    good = Fixture.save!(ctx.site.id, finished_at: DateTime.add(DateTime.utc_now(), -5))
    bad = Fixture.save!(ctx.site.id, failed: true)

    lines = &(&1 |> String.split("\n", trim: true))
    recent = fn opts -> lines.(capture_io(fn -> Receipts.recent(opts) end)) end

    assert [_old, first, last] = recent.(site: ctx.site.id)
    assert first =~ good.receipt_id
    assert last =~ ~r/Failed .*#{bad.receipt_id}  stopped at Read back from the database/
    assert [_only] = recent.(operation: "terminal:other_site:act")
    assert recent.(site: ctx.site.id, operation: "terminal:other_site:act") == ["No receipts."]
    assert [only] = recent.(site: ctx.site.host, status: :failed)
    assert only == last
    assert [_good, _bad] = recent.(site: ctx.site.id, since: 60)
    assert recent.(site: ctx.site.id, operation: "no:such:one") == ["No receipts."]
    assert_raise ArgumentError, ~r/No site has/, fn -> recent.(site: "nowhere.example") end
    assert_raise ArgumentError, ~r/no status/, fn -> recent.(status: "fine") end

    printed = fn args -> lines.(capture_io(fn -> Printed.run(args) end)) end
    assert printed.(["--site", ctx.site.host, "--status", "failed"]) == [last]

    assert [json] = printed.(["--site", ctx.site.host, "--status", "failed", "--json"])
    assert %{"id" => id, "stopped_at" => "db_read_back"} = JSON.decode!(json)
    assert id == bad.receipt_id
  end

  test "it reads as a person, never past their permissions", ctx do
    receipt = Fixture.save!(ctx.site.id)
    assert Terminal.developer(ctx.site.id).id == ctx.master.id

    nobody = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    assert Terminal.list(site: ctx.site.id, actor: nobody) == []

    assert capture_io(fn -> Terminal.show(receipt.receipt_id, actor: nobody) end) =~
             "No receipt"
  end

  test "one still in this node's memory is there before it is saved", ctx do
    Fixture.keep!()

    {_answer, receipt} =
      MishkaCmsCore.Agent.Receipts.track("a:thing:act", [site_id: ctx.site.id], fn _id ->
        {:ok, nil}
      end)

    assert Enum.map(Terminal.list(site: ctx.site.id, actor: ctx.master), & &1["id"]) == [
             receipt.id
           ]
  end

  test "new receipts arrive while it follows, only the ones asked for", ctx do
    test = self()

    follower =
      start_supervised!(
        {Task,
         fn ->
           Terminal.follow(
             [site: ctx.site.id, status: :failed, actor: ctx.master],
             &send(test, {:heard, &1["id"]}),
             fn -> send(test, :listens) end
           )
         end}
      )

    assert_receive :listens
    Fixture.save!(ctx.site.id)
    bad = Fixture.save!(ctx.site.id, failed: true)
    assert_receive {:heard, id}
    assert id == bad.receipt_id
    refute_received {:heard, _verified}
    assert Process.alive?(follower)
  end
end
