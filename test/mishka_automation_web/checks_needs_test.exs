# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksNeedsTest do
  @moduledoc """
  What waits for a person on Checks and learning (#420) in a browser's shoes: "Needs you now" and the
  numbers of the tabs, the checks that need a look and what is set for one, and how the work of a finding
  was repaired and becomes an example. As a site's admin, a master with and without a site, and a reader.
  """
  # A page test serves `localhost`, which the node caches, and the limits stand in the app's config.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals, only: [workflow_suite!: 2]

  require Ash.Query

  alias MishkaAutomation.{EvalCandidate, Finding, Scope, Wait}
  alias MishkaAutomation.Evals.{CheckHealth, Packs}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @bare ~s(<img src="/mug.webp">)
  @short %{"check" => "rule.length", "options" => %{"path" => "output.text", "most" => 10}}

  setup ctx do
    admin = person(ctx, ["admin:dashboard:automation:*"])
    %{admin: admin, project: create_project!(actor: admin, tenant: ctx.site.id)}
  end

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp page(conn, query \\ %{}) do
    {:ok, view, _html} = live(conn, Routes.checks_path(query))
    settled(view)
  end

  defp press(view, testid) do
    view |> element("[data-testid='#{testid}']") |> render_click()
    settled(view)
  end

  defp yes(view, reason) do
    render_submit(view, "question_confirm", %{"reason" => reason})
    settled(view)
  end

  defp workflow!(ctx, step) do
    draft = %{
      "meta" => %{"name" => "Write the news"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "write", "name" => "Write"}],
      "steps" => [Map.merge(%{"id" => "write", "group" => "write", "name" => "Write it"}, step)]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  # The job after a run, which makes a candidate of a repaired one by itself, is left waiting: here a person does.
  defp run!(ctx, workflow) do
    start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain(except: [:knowledge_eval])
  end

  # One run whose image has no alt text, so one new finding keeps it.
  defp found!(ctx) do
    workflow =
      workflow!(ctx, %{
        "type" => "data.transform",
        "settings" => %{"set" => %{"text" => @bare}},
        "checks" => [Packs.ref("content", "light")]
      })

    run!(ctx, workflow)
    Ash.read_one!(Finding, opts(ctx))
  end

  # One run whose text was too long in the first round and right in the second.
  defp repaired!(ctx) do
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["stand-in-small"],
      fallback: false
    )

    MishkaCmsCore.Settings.put("automation.checks.fix_rounds", 1, site_id: ctx.site.id)

    for text <- ["A long text about tea", "Green tea"],
        do: AI.expect_call(stand_in, {:text, text})

    workflow =
      workflow!(ctx, %{
        "type" => "ai.generate",
        "settings" => %{"prompt" => "Write about tea."},
        "checks" => [@short]
      })

    suite = workflow_suite!(workflow, ctx.admin)
    run!(ctx, workflow)
    %{suite: suite, finding: Ash.read_one!(Finding, opts(ctx))}
  end

  defp limits!(limits) do
    Application.put_env(:mishka_automation, CheckHealth, limits)
    on_exit(fn -> Application.delete_env(:mishka_automation, CheckHealth) end)
  end

  defp need(key), do: "[data-testid=checks-need-#{key}]"
  defp care(check), do: "[data-testid=checks-care-row][data-check='#{check}']"

  defp check(ctx, id) do
    %{"content" => pack} = Packs.fetch(["content"], ctx.site.id)
    Enum.find(pack.checks, &(&1.id == id))
  end

  describe "Needs you now" do
    test "with nothing waiting it says so, and each tab is without a number but Checks", ctx do
      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn)
        assert has_element?(view, "[data-testid=checks-needs-none]", "Nothing waits for you")
        assert view |> element("[data-testid=checks-tabs-checks]") |> render() =~ ~r/>\s*\d+\s*</
        refute view |> element("[data-testid=checks-tabs-findings]") |> render() =~ "new"
        refute has_element?(view, "[data-testid=checks-care]")
      end
    end

    test "a finding that comes has its tile and its tab's number, and the tile leads to it",
         ctx do
      view = page(as(ctx.admin))
      # Held while it happens, so that letting it go reads everything at once.
      render_click(view, "live_hold", %{})
      found!(ctx)
      ref = watch_telemetry([LivePage.settled_event()])
      render_click(view, "live_release", %{})
      assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, _page}
      settled(view)

      assert has_element?(view, need("findings"), words("new finding, 1 run waits"))
      assert has_element?(view, "[data-testid=checks-tabs-findings]", words("1 new"))

      view |> element(need("findings")) |> render_click()
      settled(view)
      assert_patch(view, Routes.checks_path(tab: "findings", findings: "new"))
      assert has_element?(view, "[data-testid=check-finding]", "Image has no alt text")
    end

    test "a master on All sites is told of every site's findings and checks", ctx do
      found!(ctx)
      limits!(never_asked: 1)
      AdminSite.keep(ctx.master, AdminSite.all())
      view = page(ctx.master_conn, tab: "findings")
      assert has_element?(view, need("findings"))
      assert has_element?(view, need("checks"))

      view = page(ctx.master_conn)
      assert has_element?(view, "[data-testid=checks-care-site]", ctx.site.name)
    end

    test "who may not read findings or change a check is not asked to", ctx do
      found!(ctx)
      limits!(never_asked: 1)
      view = ctx |> person(["admin:dashboard:automation:checks"]) |> as() |> page()
      assert has_element?(view, "[data-testid=checks-needs-none]")
      refute has_element?(view, need("findings"))
      refute has_element?(view, need("checks"))

      assert has_element?(view, care("text.links"), "never failed")
      refute has_element?(view, "[data-testid=checks-care-set]")
      refute has_element?(view, "[data-testid=checks-care-findings]")
    end
  end

  describe "a check that needs a look" do
    setup ctx do
      limits!(findings: 1, overruled_share: 0.5)
      finding = found!(ctx)
      {:ok, _known} = Scope.update(finding, :know, %{why: "It is decoration."}, ctx.admin)
      :ok
    end

    test "says why, is set from its row with a reason, and its Undo brings it back", ctx do
      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn)
        row = care("text.alt_text")
        assert has_element?(view, need("checks"), "check needs a look")
        assert has_element?(view, row <> "[data-flag=overruled]", "It may be too strict")

        view |> element(row <> " [data-testid=checks-care-set]") |> render_click()
        settled(view)
        assert %{set: nil} = check(ctx, "text.alt_text")
        yes(view, "Our images are decoration")

        assert %{from: :strict, set: %{"reason" => "Our images are decoration"}} =
                 check(ctx, "text.alt_text")

        view |> element("[data-role=gervaz-toast-undo]") |> render_click()
        settled(view)
        assert %{from: :light, set: nil} = check(ctx, "text.alt_text")
        assert has_element?(view, row)
      end
    end

    test "its findings are a press away, and its drawer has its month and why", ctx do
      view = page(as(ctx.admin))
      row = care("text.alt_text")
      view |> element(row <> " [data-testid=checks-care-open]") |> render_click()
      settled(view)
      assert has_element?(view, "[data-testid=checks-check-care]", "overruled often")
      assert has_element?(view, "[data-testid=checks-check-month]", words("1 of 1 findings"))

      view = page(as(ctx.admin), pack: "content")
      assert has_element?(view, "[data-testid=checks-pack-month]", "Failed first")

      view = page(as(ctx.admin))
      view |> element(row <> " [data-testid=checks-care-findings]") |> render_click()
      settled(view)
      assert has_element?(view, "[data-testid=check-finding]", "Image has no alt text")
    end
  end

  describe "what is set for one check" do
    test "only written down with a reason, and made to block again from its drawer", ctx do
      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn, pack: "content", check: "text.links")
        view |> press("checks-check-set-note") |> yes("Partners move their pages")
        assert %{when_fails: "note"} = check(ctx, "text.links")
        why = "[data-testid=checks-check-set-why]"
        assert has_element?(view, why, "Partners move their pages")

        press(view, "checks-check-set-block")
        assert %{when_fails: "hold", set: nil} = check(ctx, "text.links")
        refute has_element?(view, why)
      end
    end

    test "one of security asks a second person, and the question is taken back", ctx do
      view = page(as(ctx.admin), pack: "content", check: "text.secrets")
      view |> press("checks-check-set-note") |> yes("They are sample keys")
      assert %{when_fails: "hold", set: %{"asked" => _asked}} = check(ctx, "text.secrets")
      assert has_element?(view, "[data-testid=checks-check-asked]", "They are sample keys")
      refute has_element?(view, "[data-testid=checks-check-set-note]")

      cards = fn ->
        Wait |> Ash.Query.filter(purpose == :extension and state == :open) |> Ash.read!(opts(ctx))
      end

      assert [_card] = cards.()
      press(view, "checks-check-set-back")
      assert cards.() == []
      assert has_element?(view, "[data-testid=checks-check-set-note]")
    end

    test "a reader of the page is offered none of it, and a made-up press does nothing", ctx do
      view = ctx |> person(["admin:dashboard:automation:checks"]) |> as()
      view = page(view, pack: "content", check: "text.links")
      refute has_element?(view, "[data-testid=checks-check-set-note]")

      send(view.pid, {:check_set, {ctx.site.id, "content"}, "text.links", "note"})
      refute view |> settled() |> has_element?("[data-role=admin-question]")
      assert %{set: nil} = check(ctx, "text.links")
    end
  end

  describe "a finding whose step repaired its work" do
    test "says in which round, and what the check said in each", ctx do
      %{finding: finding} = repaired!(ctx)

      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn, tab: "findings", findings: "fixed")
        assert has_element?(view, "[data-testid=finding-repair]", words("Repaired in round 2"))

        view = page(conn, tab: "findings", findings: "fixed", finding: finding.id)
        assert has_element?(view, "[data-testid=checks-finding-round]", words("Round 1: failed"))
        assert has_element?(view, "[data-testid=checks-finding-round]", words("Round 2: passed"))
      end
    end

    test "becomes one candidate of its workflow's examples, once, and never a reader's press",
         ctx do
      %{suite: suite, finding: finding} = repaired!(ctx)
      at = [tab: "findings", findings: "fixed", finding: finding.id]
      button = "[data-testid=checks-finding-make-example]"

      reader = person(ctx, ["admin:dashboard:automation:workflow"])
      seat = %{project_id: ctx.project.id, user_id: reader.id, role: :viewer}
      MishkaAutomation.add_member!(seat, opts(ctx))
      view = reader |> as() |> page(at)
      assert has_element?(view, "[data-testid=checks-finding-drawer]")
      refute has_element?(view, button)

      view = page(as(ctx.admin), at)
      press(view, "checks-finding-make-example")
      refute has_element?(view, button)

      assert has_element?(
               view,
               "[data-testid=checks-finding-example] a[href='#{Routes.eval_suite_path(suite.id)}']"
             )

      assert [%{why: :check, state: :waiting, run_id: run_id}] =
               Ash.read!(EvalCandidate, opts(ctx))

      assert run_id == finding.last_run_id
      view = page(ctx.master_conn, at)
      assert has_element?(view, "[data-testid=checks-finding-example]", "waits for a person")
      refute has_element?(view, button)
    end
  end
end
