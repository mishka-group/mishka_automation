# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CallReceiptsTest do
  @moduledoc """
  An agent's call of a tool leaves the core's receipt (#341): the answer says beside the record
  whether the CMS verified it, so a call that answered well over a row that is not there says so; a
  repeat under the same key names the first receipt; a person who may not read receipts is told
  nothing of it; the call's row keeps its id.

  Not async: the core's receipts switch is the node's.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Call, Caller}
  alias MishkaAutomation.{HubCall, HubClient, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaCmsCore.Agent.Receipts

  @create "runtime:redirect:create"
  @update "runtime:redirect:update"
  @kept [:mishka_cms, :agent, :receipt, :stop]
  @areas ["admin:dashboard:automation:*", "admin:dashboard:runtime:redirect"]

  setup do
    site = create_site!()

    admin =
      create_user_with_permissions!(["admin:dashboard:agent:receipts" | @areas], site_id: site.id)

    %{site: site, admin: admin}
  end

  setup ctx do
    Fixture.install!(ctx.site.id)
    Fixture.keep!()

    for tool <- [@create, @update],
        do: {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(tool), :alone)

    client =
      HubClient
      |> Ash.Changeset.for_create(:issue, %{name: "agent", group: "all"}, opts(ctx))
      |> Ash.create!()

    %{client: client}
  end

  defp caller(ctx, user \\ nil) do
    {:ok, caller} =
      Caller.builder(%{
        user: user || ctx.admin,
        site_id: ctx.site.id,
        client_id: ctx.client.id,
        group: "all",
        read_only: false,
        calls_a_minute: 60
      })

    caller
  end

  # One that is not on yet: a redirect visitors follow asks a person first.
  defp to(from), do: %{"input" => %{"from_path" => from, "to" => "/new", "active" => false}}

  defp row(ctx),
    do:
      HubCall
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(1)
      |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)

  test "a call that changes something says what the CMS verified, and its row names the receipt",
       ctx do
    assert {:ok, %{"id" => id, "receipt" => receipt}} =
             Call.run(caller(ctx), @create, to("/old"))

    assert %{"id" => "rcpt_" <> _rest = receipt_id, "status" => "verified"} = receipt
    refute is_map_key(receipt, "stopped_at")
    assert row(ctx).answer == %{"id" => id, "receipt" => receipt_id}

    assert {:ok, %{source: :agent, subject_id: ^id, operation: @create}} =
             Receipts.get(receipt_id, ctx.admin)
  end

  test "a master's call runs the twin and is verified the same way", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    assert {:ok, %{"id" => id, "receipt" => %{"status" => "verified"}}} =
             Call.run(caller(ctx, master), @create, to("/old"))

    assert {:ok, %{"receipt" => %{"id" => changed, "status" => "verified"}}} =
             Call.run(caller(ctx, master), @update, %{"id" => id, "input" => %{"to" => "/newer"}})

    assert {:ok, %{action: :master_update, site_id: site_id}} = Receipts.get(changed, master)
    assert site_id == ctx.site.id
  end

  test "a call that answered ok over a row that says otherwise tells the agent so", ctx do
    Fixture.move_new_redirects!()

    assert {:ok, %{"to" => "/new", "receipt" => receipt}} =
             Call.run(caller(ctx), @create, to("/old"))

    assert %{"status" => "failed", "stopped_at" => "db_read_back"} = receipt
  end

  test "a repeat under the same key names the first receipt and leaves no second", ctx do
    ref = watch_telemetry([@kept])
    first = Call.run(caller(ctx), @create, to("/old"), key: "again")
    assert {:ok, %{"receipt" => %{"id" => id}}} = first
    assert Call.run(caller(ctx), @create, to("/old"), key: "again") == first
    assert %{reason: "same_key", answer: %{"receipt" => ^id}} = row(ctx)

    assert_received {@kept, ^ref, _measured, %{id: ^id}}
    refute_received {@kept, ^ref, _measured, _metadata}
  end

  test "a person who may not read receipts is told nothing of it; the row still names it", ctx do
    other = create_user_with_permissions!(@areas, site_id: ctx.site.id)
    assert {:ok, answer} = Call.run(caller(ctx, other), @create, to("/old"))
    refute is_map_key(answer, "receipt")
    assert %{answer: %{"receipt" => "rcpt_" <> _rest}} = row(ctx)
  end

  test "a failed call names its receipt on its row, and receipts off leave none", ctx do
    assert {:ok, _made} = Call.run(caller(ctx), @create, to("/old"))
    assert {:failed, _why} = Call.run(caller(ctx), @create, to("/old"))
    assert %{outcome: :failed, answer: %{"receipt" => "rcpt_" <> _rest}} = row(ctx)

    Receipts.switch(false)
    assert {:ok, answer} = Call.run(caller(ctx), @create, to("/off"))
    refute is_map_key(answer, "receipt")
    refute is_map_key(row(ctx).answer, "receipt")
  end

  test "telling the receipt asks the database nothing more than the CMS's own check", ctx do
    caller = caller(ctx)
    Receipts.switch(false)
    {{:ok, _made}, off} = queries(fn -> Call.run(caller, @create, to("/one")) end)
    Receipts.switch(true)
    {{:ok, _made}, on} = queries(fn -> Call.run(caller, @create, to("/two")) end)
    assert on -- off == ["cms_redirects"]
  end
end
