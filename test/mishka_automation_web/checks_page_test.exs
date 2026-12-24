# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksPartsTest do
  @moduledoc "The page's own sections keep the contract another extension's parts keep."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomation.Hooks.ChecksPage,
    page: "automation.checks",
    kind: :panel,
    own: true
end

defmodule MishkaAutomationWeb.ChecksPageTest do
  @moduledoc """
  Checks and learning (#41, #338) in a browser's shoes: who opens it, the loop's numbers of the
  week and that they follow what happens, a master on every site, the switch that hides it, and an
  extension's section: what the page gives it, tells it and does for it.
  """

  # `plug_in/2` rebuilds a node-wide event, and the page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [share_request: 1, decide_share: 3]

  require Ash.Query

  alias MishkaAutomation.{KnowledgeNote, Scope, Wait}
  alias MishkaAutomation.Learning.Week
  alias MishkaAutomation.Test.Hooks.{ChecksSection, ChecksSectionsHidden}
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @checks "admin:dashboard:automation:checks"

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp open(conn, path \\ Routes.checks_path()) do
    case live(conn, path) do
      {:ok, view, _html} -> settled(view)
      other -> other
    end
  end

  defp settled(view) do
    _html = render_async(view)
    view
  end

  defp value(view, key),
    do:
      view
      |> element("[data-testid=checks-loop-#{key}] [data-role=value]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()

  defp numbers(view), do: Map.new(~w(steps rejected proposed approved), &{&1, value(view, &1)})

  # The page told its sections what moved, and they have read again.
  defp moved(view, ref) do
    assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, _page}
    settled(view)
  end

  defp broadcast(topic),
    do:
      Phoenix.PubSub.broadcast!(MishkaCmsCore.PubSub, topic, %Phoenix.Socket.Broadcast{
        topic: topic,
        event: "changed",
        payload: %{}
      })

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp heard(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=test-checks-heard]")
    |> Enum.map(&LazyHTML.text/1)
  end

  # A run of a workflow of `ctx`'s site stops at a card, which a person refuses with a lesson.
  defp refused!(ctx) do
    admin =
      person(ctx, ["admin:dashboard:automation:*", "admin:dashboard:automation:knowledge:share"])

    opts = [actor: admin, tenant: ctx.site.id]
    project = create_project!(%{name: "Content"}, opts)

    draft = %{
      "meta" => %{"name" => "Release post"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "desk", "name" => "Desk"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "desk",
          "type" => "approval",
          "name" => "Read the draft",
          "settings" => %{"prompt" => "Publish it?", "answered_by" => ["role:publisher"]}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: project.id, draft: draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    drain()

    answer = %{
      "answer" => "rejected",
      "reason_kind" => "wrong",
      "note" => "The price is missing.",
      "lesson" => true
    }

    {:ok, _answered} =
      Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
      |> Scope.update(:answer, %{answer: answer}, admin)

    admin
  end

  defp lesson(ctx) do
    KnowledgeNote
    |> Ash.Query.filter(kind == :lesson)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  describe "who opens it" do
    test "its own permission or the workflows' opens it, another's does not", ctx do
      for permission <- [@checks, "admin:dashboard:automation:workflow"] do
        view = ctx |> person([permission]) |> as() |> open()
        assert has_element?(view, "[data-testid=checks-loop]")
      end

      assert {:error, {:redirect, _to}} =
               ctx |> person(["admin:dashboard:automation:knowledge"]) |> as() |> open()
    end

    test "with the feature off it is not there", ctx do
      features = Application.get_env(:mishka_automation, :features, [])
      on_exit(fn -> Application.put_env(:mishka_automation, :features, features) end)
      Application.put_env(:mishka_automation, :features, checks: false)

      assert {:error, {:live_redirect, %{to: to}}} = open(ctx.master_conn)
      assert to == Routes.overview_path()
    end

    test "each section that is not built is pale with its reason, and the page has its line in the menu",
         ctx do
      for conn <- [ctx.master_conn, ctx |> person([@checks]) |> as()] do
        view = open(conn)

        for name <- ~w(packs findings judge lessons versions),
            do:
              assert(
                has_element?(
                  view,
                  "[data-testid=checks-later-#{name}][data-role=later]",
                  "Not built"
                )
              )
      end

      items = MishkaAutomationWeb.SidebarMenu.items()

      assert %{nav: true, parent: "automation.trust"} =
               Enum.find(items, &(&1.key == "automation.checks"))
    end

    test "a place the person may not open is drawn with no link", ctx do
      view = ctx |> person([@checks]) |> as() |> open()

      assert has_element?(view, "div[data-testid=checks-loop-steps]")
      assert has_element?(view, "div[data-testid=checks-loop-rejected]")

      view = ctx |> person(["admin:dashboard:automation:workflow"]) |> as() |> open()
      assert has_element?(view, "a[data-testid=checks-loop-steps][href='#{Routes.runs_path()}']")
      assert has_element?(view, "a[data-testid=checks-loop-rejected][href$='tab=answered']")
    end
  end

  describe "the loop" do
    test "counts the week's runs, refusals and lessons, and follows them", ctx do
      view = open(ctx.master_conn)

      assert numbers(view) == %{
               "steps" => "0",
               "rejected" => "0",
               "proposed" => "0",
               "approved" => "0"
             }

      assert has_element?(view, "[data-testid=checks-loop-proposed]", "none waits for you")

      # Held while it happens, so that letting it go is one move of everything, read at once.
      render_click(view, "live_hold", %{})
      admin = refused!(ctx)
      heard = watch_telemetry([LivePage.settled_event()])
      render_click(view, "live_release", %{})
      moved(view, heard)

      assert %{"rejected" => "1", "proposed" => "1", "approved" => "0"} = numbers(view)
      assert String.to_integer(value(view, "steps")) >= 1
      assert has_element?(view, "[data-testid=checks-loop-proposed]", "1 waits for a person")

      {:ok, _decided} = ctx |> lesson() |> share_request() |> decide_share("approved", admin)
      view = open(ctx.master_conn)
      assert %{"proposed" => "1", "approved" => "1"} = numbers(view)
      assert has_element?(view, "[data-testid=checks-loop-proposed]", "none waits for you")
    end

    test "another site's numbers are not its site's, and are every site's for a master", ctx do
      _admin = refused!(ctx)
      other = create_site!()

      stranger = create_user_with_permissions!([@checks], site_id: other.id)
      assert %{rejected: 0, steps: 0, proposed: 0, waiting: 0} = Week.numbers(stranger)

      AdminSite.keep(ctx.master, AdminSite.all())
      view = open(as(ctx.master))
      assert %{"rejected" => "1", "proposed" => "1"} = numbers(view)
    end
  end

  describe "an extension's section" do
    setup do
      :ok = plug_in("dashboard:page_parts", ChecksSection)
    end

    test "is drawn for a master and a site admin with the site and the address's words", ctx do
      admin = person(ctx, [@checks])

      for conn <- [ctx.master_conn, as(admin)] do
        view = open(conn, Routes.checks_path(audit: "six"))
        assert has_element?(view, "[data-testid=test-checks][data-site='#{ctx.site.id}']")
        assert view |> element("[data-testid=test-checks]") |> render() =~ "six"
      end
    end

    test "changes the address, opens its drawer and asks through the page", ctx do
      view = open(ctx.master_conn, Routes.checks_path(lessons: "active"))

      press(view, "test-checks-go")
      assert_patch(view, Routes.checks_path(audit: "seven", lessons: "active"))

      press(view, "test-checks-open")
      assert_push_event(view, "gervaz:exec-js", %{target: "test-checks-drawer"})

      press(view, "test-checks-ask")
      assert has_element?(view, "[data-role=admin-question]", "Drop the audit?")

      view
      |> element("#admin-question-dialog")
      |> render_submit(%{"reason" => "Nobody reads it"})

      assert [answer] = heard(view)
      assert answer =~ ":answer" and answer =~ "drop" and answer =~ "Nobody reads it"
      assert answer =~ ~s("id" => "7")
    end

    test "hears a head button, its own topics and the page's, a burst once", ctx do
      view = open(ctx.master_conn)
      press(view, "checks-head-test\\.audit")
      assert [head] = heard(view)
      assert head =~ ":head" and head =~ "test.audit"

      ref = watch_telemetry([LivePage.settled_event()])
      [mine] = ChecksSection.topics(ctx.site.id)
      # The page reads its mail only once the three are in it.
      :ok = :sys.suspend(view.pid)
      for _ <- 1..3, do: broadcast(mine)
      :ok = :sys.resume(view.pid)
      moved(view, ref)
      assert ["moved mine"] = Enum.drop(heard(view), 1)

      broadcast(hd(Topics.cards(ctx.site.id)))
      moved(view, ref)
      assert ["moved mine", "moved other"] = Enum.drop(heard(view), 1)
    end

    test "waits while the page is paused, and may have missed anything on Resume", ctx do
      view = open(ctx.master_conn)
      render_click(view, "live_hold", %{})
      ref = watch_telemetry([LivePage.settled_event()])
      broadcast(hd(ChecksSection.topics(ctx.site.id)))
      assert heard(view) == []

      render_click(view, "live_release", %{})
      moved(view, ref)
      assert heard(view) == ["moved everything"]
    end

    test "another plugin on checks:sections hides the page's own loop", ctx do
      :ok = plug_in("checks:sections", ChecksSectionsHidden)
      view = open(ctx.master_conn)
      refute has_element?(view, "[data-testid=checks-loop]")
      assert has_element?(view, "[data-testid=test-checks]")
    end
  end
end
