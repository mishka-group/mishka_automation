# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AlertOnReceiptsTest do
  @moduledoc """
  An alert on the site's agent receipts (#84, `MishkaAutomation.Alert.OnReceipts`): it counts them by
  operation, status and stage, names the operation and the stage and never a value, opens one card
  for one failure, and tells only people who may read the receipts themselves.
  """

  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Alert, Wait}
  alias MishkaAutomation.Alert.{OnReceipts, Watch}
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaCmsCore.Notify.Notification

  @areas [
    "admin:dashboard:automation:*",
    "admin:dashboard:agent:receipts"
  ]

  setup do
    site = create_site!()
    Fixture.install!(site.id)
    %{site: site, admin: create_user_with_permissions!(@areas, site_id: site.id)}
  end

  defp alert!(ctx, attrs \\ %{}) do
    %{name: "Broken publishes", source: "receipt", more_than: 1, within: 5, quiet: false}
    |> Map.merge(%{people: [ctx.admin.id], deliver: ["bell", "card"]})
    |> Map.merge(attrs)
    |> MishkaAutomation.create_alert!(opts(ctx))
  end

  defp check!, do: AshOban.Test.schedule_and_run_triggers({Alert, :check}, with_recursion: true)

  defp told(ctx, user) do
    Notification
    |> Ash.Query.filter(user_id == ^user.id and type == "automation:control:alert")
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  defp cards(ctx) do
    Wait
    |> Ash.Query.filter(purpose == :alert)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "failed read-backs of one operation tell its people, with the stage and no value", ctx do
    alert!(ctx, %{operation: "blog:blog_post:publish", stage: "db_read_back"})
    for _receipt <- 1..2, do: Fixture.save!(ctx.site.id, failed: true)
    Fixture.save!(ctx.site.id, failed: true, operation: "blog:category:create")
    Fixture.save!(ctx.site.id)

    check!()

    assert [notice] = told(ctx, ctx.admin)
    assert notice.title == "Alert: Broken publishes"
    assert notice.body =~ "2 receipts in the last 5 min, more than its line of 1."
    assert notice.body =~ "blog:blog_post:publish stopped at Read back from the database."
    refute notice.body =~ "draft"
    assert notice.link =~ "source=receipt"
    assert notice.link =~ URI.encode_www_form("blog:blog_post:publish")
  end

  test "one failure has one card, however many receipts say it and however often it is told",
       ctx do
    alert = alert!(ctx)
    [newest | _older] = for _receipt <- 1..3, do: Fixture.save!(ctx.site.id, failed: true)
    Fixture.save!(ctx.site.id, failed: true, operation: "blog:category:create")

    check!()

    assert [category, publish] = ctx |> cards() |> Enum.sort_by(& &1.title, :desc)
    assert publish.title =~ "Receipt failed: blog:blog_post:publish stopped at"
    assert category.title =~ "blog:category:create"
    assert publish.decision["link"] =~ "receipt=rcpt_"
    assert publish.decision["subject"] =~ "stopped at Read back from the database"
    assert publish.decision["body"] =~ "3 times in the last 5 min."
    assert publish.until
    refute JSON.encode!(publish.decision) =~ "draft"
    assert newest.site_id == ctx.site.id

    alert |> reload(ctx) |> Ash.Seed.update!(%{told_at: nil})
    Fixture.save!(ctx.site.id, failed: true)
    check!()
    assert length(cards(ctx)) == 2

    {:ok, _closed} = MishkaAutomation.answer_wait(publish, %{"answer" => "approved"}, opts(ctx))
    alert |> reload(ctx) |> Ash.Seed.update!(%{told_at: nil})
    check!()
    assert length(cards(ctx)) == 3
  end

  defp reload(alert, ctx), do: Ash.get!(Alert, alert.id, opts(ctx))

  test "its status says how far down it reaches", ctx do
    Fixture.save!(ctx.site.id)
    Fixture.save!(ctx.site.id, failed: true)
    Fixture.save!(ctx.site.id, required: [:action_committed, :job_done])
    Fixture.save!(ctx.site.id, ui: :pending, required: [:ui_observed])

    count = fn status, stage ->
      Watch.count(%{
        site_id: ctx.site.id,
        source: "receipt",
        operation: nil,
        receipt_status: status,
        stage: stage,
        within: 5
      })
    end

    assert count.("failed", nil) == 1
    assert count.("partial", nil) == 3
    assert count.("open", nil) == 3
    assert count.("open", "ui_observed") == 1
    assert count.("open", "broadcast_published") == 0
  end

  test "it tells only people who may read what it counts", ctx do
    colleague =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    writer =
      create_user_with_permissions!(
        ["admin:dashboard:agent:receipts", "admin:dashboard:blog:post"],
        site_id: ctx.site.id
      )

    alert!(ctx, %{
      people: [ctx.admin.id, colleague.id, writer.id],
      more_than: 0,
      deliver: ["bell"]
    })

    Fixture.save!(ctx.site.id, failed: true)

    Fixture.save!(ctx.site.id,
      failed: true,
      operation: "blog:category:create",
      visibility: ["admin:dashboard:blog:post"]
    )

    check!()

    assert [%{body: ours}] = told(ctx, ctx.admin)
    assert ours =~ "blog:blog_post:publish"
    refute ours =~ "blog:category:create"
    assert [%{body: theirs}] = told(ctx, writer)
    assert theirs =~ "blog:category:create"
    refute theirs =~ "blog:blog_post:publish"
    assert told(ctx, colleague) == []
  end

  test "who may not read receipts cannot make one; a line alert keeps no receipt rule", ctx do
    other = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    asked = %{name: "Mine", source: "receipt", people: [other.id]}

    assert {:error, %Ash.Error.Invalid{} = error} =
             MishkaAutomation.create_alert(asked, actor: other, tenant: ctx.site.id)

    assert Exception.message(error) =~ "You may not read receipts"

    assert %{receipt_status: "partial", level: "warn", contains: nil} =
             alert!(ctx, %{receipt_status: "partial", contains: "401"})

    assert %{operation: nil, receipt_status: nil, stage: nil, contains: "401"} =
             alert!(ctx, %{source: "step", operation: "a:b:c", stage: "job_done", contains: "401"})
  end

  test "another site's receipts are never counted", ctx do
    other = create_site!()
    Fixture.install!(other.id)
    for _receipt <- 1..3, do: Fixture.save!(other.id, failed: true)
    alert!(ctx)

    check!()

    assert told(ctx, ctx.admin) == []
  end

  test "telling costs the same however many receipts and people there are", ctx do
    alert = alert!(ctx, %{deliver: ["bell"], more_than: 0})
    Fixture.save!(ctx.site.id, failed: true)
    {_told, one} = queries(fn -> OnReceipts.tell(alert, :tell, 1) end)
    for _receipt <- 1..5, do: Fixture.save!(ctx.site.id, failed: true)
    {_told, many} = queries(fn -> OnReceipts.tell(alert, :tell, 6) end)
    assert length(many) == length(one)
  end
end
