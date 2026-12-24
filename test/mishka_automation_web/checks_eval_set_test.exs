# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksEvalSetTest do
  @moduledoc """
  "Run the eval set" in the head of Checks and learning (#337) in a browser's shoes: a site's admin
  and a master who picked the site run every suite with it, and where it cannot run it says why.
  """
  # A page test serves `localhost`, and the kinds of suites are the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals

  alias MishkaAutomation.{EvalFullRun, Scope}
  alias MishkaAutomation.Test.ProbeEvals
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @button "[data-testid=checks-eval-set]"

  setup do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
  end

  defp example(suite),
    do: example!(suite, "an example", input: %{"good" => true}, expect: ["probe.says"])

  defp page(user) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), Routes.checks_path())
    settled(view)
  end

  defp settled(view) do
    _first = render_async(view)
    _then = render_async(view)
    view
  end

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp runs(ctx),
    do: Ash.read!(EvalFullRun, tenant: ctx.site.id, authorize?: false)

  test "it asks first, then every suite of the site runs and the button says how far", ctx do
    for key <- ["probe.search", "probe.once"], do: ctx.site |> suite!(key) |> example()
    AdminSite.keep(ctx.master, ctx.site.id)

    for user <- [person(ctx, ["admin:dashboard:automation:*"]), ctx.master] do
      before = Enum.count(runs(ctx))
      view = page(user)
      view |> element(@button, "Run the eval set") |> render_click()
      assert render(view) =~ "Run every suite now?"
      assert Enum.count(runs(ctx)) == before

      render_click(view, "question_confirm", %{})
      assert view |> settled() |> has_element?(@button, words("Running 1 of 2"))
      assert Enum.count(runs(ctx)) == before + 1

      ctx |> runs() |> Enum.find(&(&1.state == :running)) |> Scope.update(:stop, user)
    end
  end

  test "with no example, and on All sites, it is pale and says why", ctx do
    view = page(person(ctx, ["admin:dashboard:automation:*"]))
    assert has_element?(view, "[title='No suite has a case to run'] #{@button}[disabled]")

    AdminSite.keep(ctx.master, AdminSite.all())
    view = page(ctx.master)
    assert has_element?(view, "[title^='Pick a site'] #{@button}[disabled]")

    assert runs(ctx) == []
  end

  test "who may not start a run sees neither it nor the buttons that make a pack", ctx do
    ctx.site |> suite!("probe.search") |> example()
    view = page(person(ctx, ["admin:dashboard:automation:checks"]))
    assert has_element?(view, "[data-testid=automation-checks-page]")
    refute has_element?(view, @button)
    refute has_element?(view, "[data-testid^='checks-head-']")
  end
end
