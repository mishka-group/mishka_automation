# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.TemplateUsualCostTest do
  @moduledoc """
  "Usual cost" of a template (#34) is what the last runs of the workflows made from it cost on the
  site (`MishkaAutomation.Spend.Page.template_usual/3`): the average of its finished runs, a
  sandbox run and another site's left out, for a master on the site picked and for a site admin;
  nothing before one finished or for a person who may not read usage; three queries.
  """
  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Run
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaCmsCore.Accounts.AdminSite

  @templates "/admin/dashboard/automation/templates"
  @cost "[data-testid=template-cost]"

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft()}, opts(ctx))

    {:ok, saved} =
      MishkaAutomation.save_template(
        %{workflow_id: workflow.id, name: "Sum it up", who: :site, asks: []},
        opts(ctx)
      )

    %{key: "saved." <> saved.id}
  end

  defp draft,
    do: %{
      "meta" => %{"name" => "Sum it up"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "sum",
          "group" => "main",
          "type" => "ai.generate",
          "name" => "Sum",
          "settings" => %{"prompt" => "Sum it up.", "job" => "fast_cheap"}
        }
      ]
    }

  defp made!(ctx, key),
    do:
      %{project_id: ctx.project.id, draft: draft()}
      |> create_workflow!(opts(ctx))
      |> Ash.Seed.update!(%{template_key: key})

  defp run!(workflow, cost, set \\ %{}) do
    run =
      Ash.Seed.seed!(
        Run,
        Map.merge(
          %{
            site_id: workflow.site_id,
            workflow_id: workflow.id,
            number: System.unique_integer([:positive]),
            state: :succeeded,
            definition: draft(),
            finished_at: DateTime.utc_now()
          },
          set
        )
      )

    usage!(%{id: workflow.site_id},
      run_id: run.id,
      workflow_id: workflow.id,
      provider: "stand",
      model: "small",
      cost: cost
    )

    run
  end

  defp shown(user, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(path)
    render_async(view)

    for cost <- view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query(@cost),
        do: cost |> LazyHTML.text() |> unmarked()
  end

  test "is read from the runs of the workflows made from it, for a site admin and a master",
       ctx do
    usual = &SpendPage.template_usual(ctx.site.id, ctx.key, &1)
    assert {nil, [_no_workflow]} = queries(fn -> usual.(ctx.admin) end)
    assert shown(ctx.admin, @templates <> "?template=#{ctx.key}") == []

    one = made!(ctx, ctx.key)
    assert usual.(ctx.admin) == nil, "no run finished yet"

    run!(one, "0.10")
    run!(one, "9.00", %{sandbox: true})
    run!(one, "9.00", %{state: :running, finished_at: nil})
    run!(made!(ctx, ctx.key), "0.30")
    run!(made!(ctx, "watch_site"), "9.00")

    assert {%{"runs" => 2, "unpriced" => 0}, asked} = queries(fn -> usual.(ctx.admin) end)
    assert [_first, _second, _third] = asked

    said = "Usual costAbout $0.20 a run, from its last 2 runs here"
    assert shown(ctx.admin, @templates <> "?template=#{ctx.key}") == [said]
    assert shown(ctx.admin, @templates <> "?template=#{ctx.key}&use=1") == [said, said]

    master = create_user_with_permissions!(["admin:dashboard:*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    assert shown(master, @templates <> "?template=#{ctx.key}") == [said]

    reads_no_usage =
      create_user_with_permissions!(
        ["admin:dashboard:automation:template", "admin:dashboard:automation:project"],
        site_id: ctx.site.id
      )

    assert usual.(reads_no_usage) == nil
    assert SpendPage.template_usual(create_site!().id, ctx.key, ctx.admin) == nil
    assert SpendPage.template_usual(nil, ctx.key, ctx.admin) == nil
  end

  test "says that no price is known, not \"no price\", for runs of a model without one", ctx do
    one = made!(ctx, ctx.key)
    for _run <- 1..2, do: one |> run!("0") |> usage_of!() |> Ash.Seed.update!(%{cost_from: :none})

    said = "Usual costNot known: its last 2 runs here used a model with no known price"
    assert shown(ctx.admin, @templates <> "?template=#{ctx.key}") == [said]
    assert shown(ctx.admin, @templates <> "?template=#{ctx.key}&use=1") == [said, said]

    run!(one, "0.30")
    assert shown(ctx.admin, @templates <> "?template=#{ctx.key}") |> hd() =~ "About $0.10+ a run"
  end

  defp usage_of!(run) do
    MishkaAutomation.Usage
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read_one!(authorize?: false, tenant: run.site_id)
  end
end
