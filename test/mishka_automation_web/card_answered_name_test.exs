# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.CardAnsweredNameTest do
  @moduledoc """
  The line a run writes once a card is answered names a master to whoever may read masters, on the
  run's journal and its step's Log, and in the Control room's log, and says
  "A master" to a site's admin.
  """

  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{People, RunEvent}
  alias MishkaAutomationWeb.Control.Page
  alias MishkaCmsCore.Accounts.AdminSite

  @root "/admin/dashboard/automation"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin} = ctx do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
    opts = [actor: admin, tenant: site.id]
    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, site.id)

    # At level 1 every step asks before it runs, on a card that is not the step's own.
    draft = %{
      "meta" => %{"name" => "Says it"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "say", "name" => "say"}],
      "steps" => [
        %{
          "id" => "say",
          "group" => "say",
          "type" => "test.work",
          "name" => "Say it"
        }
      ],
      "pipes" => []
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft} |> published_workflow!(opts) |> at_level!(1)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts)
    drain()

    [card] = Enum.filter(MishkaAutomation.list_waits!(opts), &(&1.run_id == run.id))
    acting = AdminSite.acting(master, site.id)

    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, actor: acting, tenant: site.id)
    drain()
    assert %{state: :succeeded} = MishkaAutomation.get_run!(run.id, opts)

    {:ok, master: master, acting: acting, run: run, opts: opts}
  end

  test "One run names the master who answered, and \"A master\" to the site's admin", ctx do
    named = "Say it: #{People.display(ctx.master)} approved the card"

    for {person, said} <- [
          {ctx.master, named},
          {create_user_with_permissions!(["*"]), named},
          {ctx.admin, "Say it: A master approved the card"}
        ] do
      if is_nil(person.site_id), do: AdminSite.keep(person, ctx.site.id)

      {:ok, view, _html} =
        build_conn_for_host()
        |> log_in(person)
        |> live("#{@root}/runs/#{ctx.run.id}?step=say&tab=log")

      render_async(view)
      assert has_element?(view, "[data-testid=run-log-line]", words(said))
      assert has_element?(view, "[data-testid=run-journal-line]", words(said))
    end
  end

  test "the Control room's log names them by the same rule, one read of the masters at most",
       ctx do
    named = "Say it: #{People.display(ctx.master)} approved the card"
    users = AshPostgres.DataLayer.Info.table(MishkaCmsCore.Accounts.User)
    other = AdminSite.acting(create_user_with_permissions!(["*"]), ctx.site.id)

    for {user, said, reads} <- [
          {ctx.admin, "Say it: A master approved the card", 0},
          {ctx.acting, named, 0},
          {other, named, 1}
        ] do
      {{lines, _more?, _keyset}, sources} = queries(fn -> Page.log(user, %{}) end)
      assert said in Enum.map(lines, & &1.message)
      assert Enum.count(sources, &(&1 == users)) == reads
      assert said in Enum.map(Page.newer(user, %{}, 0), & &1.message)
    end
  end

  test "a line kept before is named too, and one that names its person stays as it is", ctx do
    lines =
      RunEvent
      |> Ash.Query.for_read(:journal, %{run_id: ctx.run.id}, ctx.opts)
      |> Ash.read!()

    before = for line <- lines, do: %{line | meta: Map.delete(line.meta, "unnamed")}
    named = "Say it: #{People.display(ctx.master)} approved the card"

    assert named in Enum.map(People.named_lines(before, ctx.acting), & &1.message)
    assert named in Enum.map(People.named_lines(lines, ctx.acting), & &1.message)
    assert People.named_lines(before, ctx.admin) == before

    [answered] = Enum.filter(lines, &(&1.kind == "card_answered"))
    by_admin = %{answered | message: "Say it: Dana approved the card"}
    assert {[^by_admin], []} = queries(fn -> People.named_lines([by_admin], ctx.acting) end)
    assert {[], []} = queries(fn -> People.named_lines([], ctx.acting) end)
  end
end
