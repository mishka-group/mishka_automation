# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ReceiptToolsTest do
  @moduledoc """
  The hub's `receipts.read` and `receipts.recent` (#83): an agent changes something through a tool and
  reads the receipt of it at once, from memory, and later from the saved row; what it reads says
  which stage stopped a change that answered ok. Nobody hears of a receipt they may not read: it is
  "not found", as an id that is not there.

  Not async: the core's receipts switch is the node's.
  """
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.{HubCall, Receipts, Tools}
  alias MishkaAutomation.Receipts.Writer
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Receipts, as: Fixture

  @create "runtime:redirect:create"
  @receipts "admin:dashboard:agent:receipts"
  @redirects "admin:dashboard:runtime:redirect"
  @tools ~w(receipts.read receipts.recent)

  setup do
    people = people!([@receipts, @redirects, "admin:dashboard:automation:*"])
    for %{id: id} <- [people.site, people.other], do: Fixture.install!(id)
    Fixture.keep!()

    {:ok, _policy} =
      StandIns.set_tool_policy(people.admin, people.site.id, Tools.of(@create), :alone)

    people
  end

  defp read(user, site, id, opts \\ []),
    do: user |> caller(site.id, opts) |> call_tool("receipts.read", %{"input" => %{"id" => id}})

  defp recent(user, site, input \\ %{}) do
    answer = user |> caller(site.id) |> call_tool("receipts.recent", %{"input" => input})
    assert_allowed(answer)["receipts"]
  end

  defp change!(ctx, from) do
    ctx.admin
    |> caller(ctx.site.id, read_only: false)
    |> call_tool(@create, %{"input" => %{"from_path" => from, "to" => "/new", "active" => false}})
    |> assert_allowed()
  end

  test "an agent reads the receipt of what it just did, and the same from the saved row", ctx do
    %{"id" => record, "receipt" => %{"id" => id}} = change!(ctx, "/old")

    assert %{
             "id" => ^id,
             "operation" => @create,
             "subject_id" => ^record,
             "status" => "verified",
             "stopped_at" => nil,
             "pending_stages" => [],
             "stages" => stages
           } = now = ctx.admin |> read(ctx.site, id) |> assert_allowed()

    assert %{"status" => "verified", "expected" => _expected} =
             Enum.find(stages, &(&1["name"] == "db_read_back"))

    refute Enum.any?(~w(visibility node meta site_id), &is_map_key(now, &1))

    Writer.flush()
    assert %{^id => row} = Receipts.of([id], ctx.admin, ctx.site.id)
    assert Receipts.public(row) == Map.delete(now, "made")
  end

  test "a change that answered ok and is not there tells which stage stopped it", ctx do
    Fixture.move_new_redirects!()
    %{"to" => "/new", "receipt" => %{"id" => id}} = change!(ctx, "/old")

    assert %{"status" => "failed", "stopped_at" => "db_read_back"} =
             ctx.admin |> read(ctx.site, id) |> assert_allowed()

    Writer.flush()

    assert [%{"id" => ^id, "status" => "failed", "stopped_at" => "db_read_back"} = line] =
             recent(ctx.admin, ctx.site, %{"status" => "failed"})

    refute is_map_key(line, "stages")
  end

  test "a receipt of another site, one the reader may not see and none at all are the same answer",
       ctx do
    seen = [visibility: [@redirects]]
    mine = Fixture.save!(ctx.site.id, seen)
    unseen = Fixture.save!(ctx.site.id, visibility: ["admin:dashboard:blog:post"])
    outsider = create_user_with_permissions!([@redirects], site_id: ctx.site.id)

    assert %{"status" => "verified"} =
             ctx.admin |> read(ctx.site, mine.receipt_id) |> assert_allowed()

    nowhere = ctx.stranger |> read(ctx.other, "rcpt_nowhere") |> assert_denied()
    assert ctx.stranger |> read(ctx.other, mine.receipt_id) |> assert_denied() == nowhere
    assert ctx.master |> read(ctx.other, mine.receipt_id) |> assert_denied() == nowhere
    assert ctx.admin |> read(ctx.site, unseen.receipt_id) |> assert_denied() == nowhere
    assert_denied(read(outsider, ctx.site, mine.receipt_id))

    assert recent(ctx.stranger, ctx.other) == []
    assert Enum.map(recent(ctx.admin, ctx.site), & &1["id"]) == [mine.receipt_id]
    assert length(recent(ctx.master, ctx.site)) == 2
  end

  test "the list keeps what is asked, newest first, at most the limit", ctx do
    at = DateTime.utc_now()

    [old, new, _fine] =
      for {minutes, failed} <- [{30, true}, {10, true}, {1, false}],
          do:
            Fixture.save!(ctx.site.id,
              failed: failed,
              finished_at: DateTime.add(at, -minutes, :minute)
            )

    ids = fn input -> ctx.master |> recent(ctx.site, input) |> Enum.map(& &1["id"]) end
    assert ids.(%{"status" => "failed"}) == [new.receipt_id, old.receipt_id]
    assert ids.(%{"status" => "failed", "limit" => 1}) == [new.receipt_id]
    assert ids.(%{"subject_id" => old.subject_id}) == [old.receipt_id]
    assert ids.(%{"operation" => "shop:order:pay"}) == []
    since = at |> DateTime.add(-20, :minute) |> DateTime.to_iso8601()
    assert ids.(%{"status" => "failed", "since" => since}) == [new.receipt_id]

    assert_denied(
      ctx.master
      |> caller(ctx.site.id)
      |> call_tool("receipts.recent", %{"input" => %{"limit" => 101}})
    )
  end

  test "both tools are in Read only and Content, for who may read receipts, and in no key without them",
       ctx do
    names = fn user, group ->
      user |> caller(ctx.site.id) |> Catalog.for(group) |> Enum.map(& &1.name)
    end

    for group <- ~w(read content all dev), do: assert(@tools -- names.(ctx.admin, group) == [])
    for name <- @tools, do: refute(name in names.(ctx.admin, "knowledge"))

    outsider = create_user_with_permissions!([@redirects], site_id: ctx.site.id)
    for name <- @tools, do: refute(name in names.(outsider, "all"))
    refute "automation:receipt:recent" in names.(ctx.master, "all")
  end

  test "the call log keeps the receipt's id and none of its text", ctx do
    saved = Fixture.save!(ctx.site.id, visibility: [@redirects])

    client =
      MishkaAutomation.HubClient
      |> Ash.Changeset.for_create(:issue, %{name: "agent", group: "all"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.create!()

    assert_allowed(read(ctx.admin, ctx.site, saved.receipt_id, client_id: client.id))
    row = Ash.read_one!(HubCall, authorize?: false, tenant: ctx.site.id)

    assert row.tool == "receipts.read"
    assert row.args == %{"id" => saved.receipt_id}
    refute inspect({row.args, row.answer}) =~ "db_read_back"
  end

  test "memory costs no query, the saved row of another node one and the list one", ctx do
    %{"receipt" => %{"id" => id}} = change!(ctx, "/old")
    opts = [site_id: ctx.site.id]

    assert {{:ok, %{"status" => "verified"}}, []} =
             queries(fn -> Receipts.fetch(id, ctx.admin, opts) end)

    %{receipt_id: saved} = Fixture.save!(ctx.site.id, visibility: [@redirects])

    assert {{:ok, %{"id" => ^saved}}, ["mishka_automation_receipts"]} =
             queries(fn -> Receipts.fetch(saved, ctx.admin, opts) end)

    assert {{:error, :not_found}, ["mishka_automation_receipts"]} =
             queries(fn -> Receipts.fetch("rcpt_nowhere", ctx.admin, opts) end)

    assert {[%{"id" => ^saved}], ["mishka_automation_receipts"]} =
             queries(fn -> Receipts.list(%{}, ctx.admin, opts) end)
  end

  test "a stage a screen has still to answer waits: it is pending and stopped nothing for good",
       ctx do
    receipt = Fixture.receipt(ctx.site.id, ui: :pending)
    public = Receipts.public(receipt)

    assert %{"pending_stages" => ["ui_observed"], "stopped_at" => "ui_observed"} = public
    assert ctx.site.id |> Fixture.save!(receipt) |> Receipts.public() == public
  end
end
