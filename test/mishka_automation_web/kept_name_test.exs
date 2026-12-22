# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KeptNameTest do
  @moduledoc """
  A name kept as text beside its person's id (who asked for a level, who put a line on record, who
  switched a site's Automation off) is kept as every reader of the site may read it, and shown by
  the id: a master by name to a master, as "A master" to the site's admin.
  """

  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{People, Scope, Wait, Workflow}
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Workflow.Trust
  alias MishkaCmsCore.Accounts.AdminSite

  @root "/admin/dashboard/automation"

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    [master, other] = for _n <- 1..2, do: create_user_with_permissions!(["*"])
    for person <- [master, other], do: :ok = AdminSite.keep(person, site.id)
    name = People.display(master)

    readers = [{admin, "A master"}, {master, name}, {other, name}]
    acting = AdminSite.acting(master, site.id)
    %{admin: admin, workflow: workflow, acting: acting, name: name, readers: readers}
  end

  defp open(person, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(person) |> live(@root <> path)
    render_async(view)
    view
  end

  defp asked!(ctx, asker) do
    repo = AshPostgres.DataLayer.Info.repo(Workflow, :mutate)

    for number <- 1..Trust.rule(nil).runs do
      repo.query!(
        """
        INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
        VALUES ($1, $2, 'succeeded', false, $3, clock_timestamp() AT TIME ZONE 'UTC', clock_timestamp() AT TIME ZONE 'UTC')
        """,
        [Ecto.UUID.dump!(ctx.site.id), Ecto.UUID.dump!(ctx.workflow.id), number]
      )
    end

    workflow = Ash.get!(Workflow, ctx.workflow.id, tenant: ctx.site.id, authorize?: false)
    asked = %{to_id: ctx.admin.id, reason: "Weeks without a wrong action."}
    {:ok, _workflow} = Scope.update(workflow, :ask_level, asked, asker)

    Wait
    |> Ash.Query.filter(workflow_id == ^ctx.workflow.id and purpose == :level)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp says?(person, who) do
    view = open(person, "/trust")
    assert has_element?(view, "[data-testid=trust-request-asked]", words(who))
    view |> element("#trust-requests [data-role=gervaz-row-button]") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-testid=trust-request-panel]", words("asked by #{who}"))

    view |> element("[data-testid=trust-request-refuse]") |> render_click()
    assert view |> render() |> unmarked() =~ "#{who} sees your reason"
    view
  end

  test "a request to go up names the master who asked by the reader, in its row and its panel",
       ctx do
    card = asked!(ctx, ctx.acting)
    assert %{"asked_by" => "A master", "asked_by_id" => id} = card.decision
    assert id == ctx.acting.id

    for {person, who} <- ctx.readers, do: says?(person, who)

    # A card kept before the name was held back is shown by its id too.
    before = Map.put(card.decision, "asked_by", ctx.name)
    Ash.Seed.update!(card, %{decision: before}, tenant: ctx.site.id)

    refute ctx.admin |> says?("A master") |> render() =~ ctx.name
  end

  test "a request a person of the site asked says their name to everyone", ctx do
    card = asked!(ctx, ctx.admin)
    name = People.display(ctx.admin)
    assert card.decision["asked_by"] == name
    for {person, _who} <- ctx.readers, do: says?(person, name)
  end

  test "a page of requests names who asked in one read of the accounts", ctx do
    asked!(ctx, ctx.acting)
    users = AshPostgres.DataLayer.Info.table(MishkaCmsCore.Accounts.User)

    {rows, tables} =
      queries(fn ->
        Wait
        |> Ash.Query.for_read(:request_rows, %{}, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.read!()
      end)

    assert [%{asked_by_text: "A master"}] = rows
    assert Enum.count(tables, &(&1 == users)) == 1
    assert length(tables) == 3
  end

  test "a line of the gate keeps who put it and who did it as every reader may read them", ctx do
    card = asked!(ctx, ctx.admin)
    line = %{line: "scope", text: "Only the blog.", by_id: ctx.acting.id}

    {:ok, by_master} = Scope.update(card, :put_evidence, line, ctx.acting)

    assert %{"put_by" => "A master", "put_by_id" => id, "by" => "A master", "by_id" => id} =
             by_master.decision["evidence"]["scope"]

    assert id == ctx.acting.id

    line = %{line | by_id: ctx.admin.id}
    {:ok, by_admin} = Scope.update(card, :put_evidence, line, ctx.admin)
    name = People.display(ctx.admin)
    assert %{"put_by" => ^name, "by" => ^name} = by_admin.decision["evidence"]["scope"]
  end

  test "who switched the site off is named by the reader, on Settings and to an agent", ctx do
    assert {:ok, %{"by" => by}} = Switch.off(ctx.acting, ctx.site.id, "Moving the shop")
    assert by == ctx.name

    kept = MishkaCmsCore.Settings.get_own(Switch.keys().why, nil, ctx.site.id)
    refute inspect(kept) =~ to_string(ctx.acting.email)
    assert kept["by"] == "A master"

    for {person, who} <- ctx.readers do
      view = open(person, "/settings?section=limits")

      assert has_element?(
               view,
               "[data-testid=settings-off-band]",
               words("Switched off by #{who}: Moving the shop")
             )

      assert %{"by" => ^who} = Switch.why(ctx.site.id, person)
    end

    # The address kept before is never shown.
    old = %{kept | "by" => to_string(ctx.acting.email)}
    MishkaCmsCore.Settings.put(Switch.keys().why, old, site_id: ctx.site.id)
    assert %{"by" => "A master"} = Switch.why(ctx.site.id, ctx.admin)
  end
end
