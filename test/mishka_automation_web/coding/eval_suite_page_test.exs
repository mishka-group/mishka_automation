# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.EvalSuitePageTest do
  @moduledoc """
  The page of the suite "Coding agents" (#24), as a site admin and as a master on that site: what it says with
  no machine, a case written in its form, and the case changed.
  """
  # `serve_localhost!/1` caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.StandInRunner
  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest

  alias MishkaAutomation.{EvalCase, Evals}
  alias MishkaAutomation.Test.CodeShelf
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    master = create_admin("coding-evals-master@example.com")
    AdminSite.keep(master, site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    connection = CodeShelf.connection!(actor: admin, tenant: site.id)

    CodeShelf.stand!(%{
      "GET /repos/octo-org/site" => CodeShelf.repository(),
      "GET /repos/octo-org/site/branches/main" => CodeShelf.branch("main")
    })

    {:ok, suite} = Evals.suite("automation.coding", site.id)

    %{
      admin: admin,
      project: project,
      connection: connection,
      suite: suite,
      conns: [log_in(build_conn_for_host(), admin), log_in(build_conn_for_host(), master)]
    }
  end

  defp open(conn, path \\ Routes.eval_suite_path("coding")) do
    {:ok, view, _html} = live(conn, path)
    _first = render_async(view)
    _then = render_async(view)
    view
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map_join(" ", &LazyHTML.text/1)
    |> String.replace(["\u2068", "\u2069"], "")
  end

  defp cases(ctx), do: Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false)

  defp save(view, typed, picked \\ %{}) do
    view
    |> form("#eval-case-window form", %{"form" => typed})
    |> render_submit(%{"form" => picked})

    render_async(view)
  end

  test "with no machine it says so, with the way to pair one", ctx do
    for conn <- ctx.conns do
      view = open(conn, Routes.evals_path())
      assert text(view, "[data-testid=evals-table]") =~ "Coding agents"
      refute text(view, "[data-testid=evals-not-built]") =~ "Coding agents"

      view = open(conn)
      assert has_element?(view, "[data-testid=eval-suite-run][disabled]")
      assert text(view, "[data-testid=eval-suite-banner-unready]") =~ "no paired machine"
      assert has_element?(view, "[data-testid=eval-suite-remedy][href='#{Routes.agents_path()}']")
    end
  end

  test "a case is written and changed in its form, and starts from a commit", ctx do
    _machine = ready_machine!(ctx)
    _checks = runner!(ctx)

    for {conn, at} <- Enum.with_index(ctx.conns, 1) do
      view = open(conn)
      view |> element("[data-testid=eval-suite-add]") |> render_click()
      assert text(view, "#eval-case-window") =~ "What it may change"

      typed = %{
        "name" => "Drafts #{at}",
        "title" => "Guests see drafts",
        "body" => "Open the feed as a guest.",
        "may_change" => "lib\n\n test/** ",
        "dollars" => "0.5"
      }

      save(view, typed, %{"repository" => CodeShelf.key()})

      assert %{input: input, expect: expect} =
               kase = Enum.find(cases(ctx), &(&1.name == "Drafts #{at}"))

      assert input["base"] == CodeShelf.sha()
      assert {input["project_id"], input["dollars"]} == {ctx.project.id, "0.5"}

      assert [
               %{"check" => "coding.solved", "must" => true},
               %{"check" => "coding.only_in", "options" => %{"paths" => ["lib", "test/**"]}}
             ] = expect

      view = open(conn, Routes.eval_suite_path("coding") <> "?case=#{kase.id}")
      view |> element("[data-testid=eval-case-edit]") |> render_click()
      assert text(view, "#eval-case-window") =~ "test/**"
      save(view, %{"title" => "Guests see drafts in the feed", "may_change" => ""})

      assert %{input: %{"title" => "Guests see drafts in the feed"} = input, expect: [_solved]} =
               Enum.find(cases(ctx), &(&1.id == kase.id))

      assert input["base"] == CodeShelf.sha()
    end
  end

  test "a new case says which connection it uses, and when the site has none", ctx do
    unconnected = "#eval-case-window [data-testid=coding-unconnected]"

    for conn <- ctx.conns do
      view = open(conn)
      view |> element("[data-testid=eval-suite-add]") |> render_click()
      refute has_element?(view, unconnected)
      assert text(view, "#eval-case-window") =~ "There is one for this project."
    end

    :ok = Ash.destroy!(ctx.connection, actor: ctx.admin, tenant: ctx.site.id)

    for conn <- ctx.conns do
      view = open(conn)
      view |> element("[data-testid=eval-suite-add]") |> render_click()
      assert text(view, unconnected) =~ "This site has no connection to GitHub yet"

      assert has_element?(
               view,
               unconnected <> " a[href='#{Routes.settings_path("connections")}']"
             )

      assert text(view, "#eval-case-window") =~ "There is none to pick yet."
    end
  end

  test "a branch that is not there is said on its field, and nothing is saved", ctx do
    view = ctx.conns |> hd() |> open()
    view |> element("[data-testid=eval-suite-add]") |> render_click()

    typed = %{"name" => "Drafts", "title" => "Drafts", "body" => "Look.", "base" => "gone"}
    save(view, typed, %{"repository" => CodeShelf.key()})

    assert has_element?(view, "#eval-case-window")
    assert cases(ctx) == []
  end
end
