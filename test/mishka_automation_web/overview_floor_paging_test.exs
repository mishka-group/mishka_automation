# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.OverviewFloorPagingTest do
  @moduledoc """
  The floor of the Overview (#27, board 2) shows what the reader opened: two lines of squares in
  each group with "Show N more" for the rest, a few groups with "Show more groups", the failing
  callout always under it, a lit state paging its own squares, and what is open kept when the
  page reads again behind a live change.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index
  alias MishkaAutomationWeb.Overview.Page

  @path "/admin/dashboard/automation"
  @squares "[data-testid=overview-floor-groups] [data-role=square]"
  @cells "[data-testid=overview-floor-cell]"

  setup :serve_localhost!
  setup :automation_site

  defp drafts!(ctx, project, count, prefix) do
    for n <- 1..count do
      create_workflow!(%{project_id: project.id, name: "#{prefix} #{n}"}, opts(ctx))
    end
  end

  defp failing!(ctx, name) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "wait", "name" => "wait"}],
      "steps" => [
        %{
          "id" => "wait",
          "type" => "delay",
          "name" => "Wait a bit",
          "group" => "wait",
          "settings" => %{"seconds" => 5}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    Ash.Seed.update!(run, %{state: :failed, steps_total: 1, steps_done: 1})
    workflow
  end

  defp open(user, path \\ @path) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), path)
    render_async(view)
    view
  end

  defp fragment(view) do
    view |> render() |> LazyHTML.from_fragment()
  end

  defp count(view, selector), do: view |> fragment() |> LazyHTML.query(selector) |> Enum.count()

  defp texts(view, selector) do
    view
    |> fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.replace(~r/\s+/, " ") |> String.trim()))
  end

  describe "the squares of a group" do
    setup ctx do
      drafts!(ctx, ctx.project, 45, "Idea")
      %{failing: failing!(ctx, "Restock shelves")}
    end

    test "show two lines, and Show more adds the next page", ctx do
      view = open(ctx.admin)

      assert count(view, @squares) == 2 * Page.per_row("project")
      assert texts(view, "[data-testid=overview-floor-more]") == ["Show 6 more"]
      assert has_element?(view, "[data-testid=overview-floor-group]", "46")

      view |> element("[data-testid=overview-floor-more]") |> render_click()

      assert count(view, @squares) == 46
      refute has_element?(view, "[data-testid=overview-floor-more]")
    end

    test "the failing callout is right under the floor, shown and not paged away", ctx do
      view = open(ctx.admin)
      assert has_element?(view, "[data-testid=overview-failing]", "Restock shelves")

      refute has_element?(
               view,
               "[data-testid=overview-floor-scroll] [data-testid=overview-failing]"
             )

      view |> element("[data-testid=overview-floor-more]") |> render_click()

      assert has_element?(view, "[data-testid=overview-floor] [data-testid=overview-failing]")

      refute has_element?(
               view,
               "[data-testid=overview-floor-scroll] [data-testid=overview-failing]"
             )
    end

    test "a lit state pages its own squares, and the chips keep counting every state", ctx do
      view = open(ctx.admin, @path <> "?state=draft")

      assert count(view, @squares) == 2 * Page.per_row("project")
      assert Enum.uniq(texts(view, "[data-testid=overview-floor-more]")) == ["Show 5 more"]
      assert has_element?(view, "[data-testid=overview-floor-group]", "45")
      assert has_element?(view, "[data-testid=overview-floor-state-all] [data-role=count]", "46")

      assert has_element?(
               view,
               "[data-testid=overview-floor-state-failing] [data-role=count]",
               "1"
             )

      view |> element("[data-testid=overview-floor-more]") |> render_click()
      assert count(view, @squares) == 45

      view |> element("[data-testid=overview-floor-state-failing]") |> render_click()
      assert_patch(view, @path <> "?state=failing")

      assert count(view, @squares) == 1
      refute has_element?(view, "[data-testid=overview-floor-more]")
      assert has_element?(view, "[data-testid=overview-failing]", "Restock shelves")
    end

    test "a state nobody is in says so", ctx do
      view = open(ctx.admin, @path <> "?state=paused")

      assert has_element?(
               view,
               "[data-testid=overview-floor-none]",
               "No workflow is in this state"
             )

      assert has_element?(view, "[data-testid=overview-floor-state-all]")
    end

    test "what the reader opened stays through a live read, and resets with the grouping",
         ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=overview-floor-more]") |> render_click()
      assert count(view, @squares) == 46

      ref = watch_telemetry([Index.read_event()])
      failing = failing!(ctx, "Another failing")

      failing
      |> then(&start_run!(%{workflow_id: &1.id}, opts(ctx)))
      |> Ash.Changeset.for_update(:fail, %{error: "boom"})
      |> Ash.update!(authorize?: false, tenant: ctx.site.id)

      assert_receive {_event, ^ref, %{workflows: 47}, _metadata}

      assert count(view, @squares) == 47
      refute has_element?(view, "[data-testid=overview-floor-more]")

      view |> element("[data-testid=overview-floor-by-level]") |> render_click()
      assert_patch(view, @path <> "?floor=level")
      assert count(view, @squares) <= 4 * 2 * Page.per_row("level")
    end
  end

  describe "the groups of the floor" do
    setup ctx do
      projects =
        for n <- 1..7 do
          project = create_project!(%{name: "Project #{n}"}, opts(ctx))
          drafts!(ctx, project, 1, "Task #{n}")
          project
        end

      drafts!(ctx, ctx.project, 3, "Big")
      failing!(ctx, "Restock shelves")
      %{projects: projects}
    end

    test "show the first six, and Show more groups adds the rest", ctx do
      view = open(ctx.admin)

      assert count(view, @cells) == Page.group_page()
      assert texts(view, "[data-testid=overview-floor-more-groups]") == ["Show 2 more groups"]
      assert has_element?(view, "[data-testid=overview-failing]", "Restock shelves")

      view |> element("[data-testid=overview-floor-more-groups]") |> render_click()

      assert count(view, @cells) == 8
      refute has_element?(view, "[data-testid=overview-floor-more-groups]")
      assert has_element?(view, "[data-testid=overview-floor] [data-testid=overview-failing]")
    end

    test "follow a lit state: only the groups that hold it", ctx do
      view = open(ctx.admin, @path <> "?state=failing")

      assert count(view, @cells) == 1
      refute has_element?(view, "[data-testid=overview-floor-more-groups]")

      view = open(ctx.admin, @path <> "?state=draft")
      assert count(view, @cells) == Page.group_page()
      assert texts(view, "[data-testid=overview-floor-more-groups]") == ["Show 2 more groups"]
    end
  end

  describe "a master" do
    test "reads the floor by site on All sites, and one site once it is picked", ctx do
      other = create_site!(name: "elsewhere")
      drafts!(ctx, ctx.project, 2, "Ours")

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      other_project = create_project!(%{name: "Shop"}, actor: other_admin, tenant: other.id)

      create_workflow!(
        %{project_id: other_project.id, name: "Theirs"},
        actor: other_admin,
        tenant: other.id
      )

      master = create_user_with_permissions!(["admin:dashboard:*"])

      view = open(master, @path <> "?floor=site")
      assert count(view, @cells) == 2
      assert count(view, @squares) == 3

      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      view = open(master)
      assert count(view, @cells) == 1
      assert count(view, @squares) == 2
    end
  end

  describe "floor_view/4" do
    defp squares(count, state \\ :draft, project \\ "p") do
      for n <- 1..count do
        %{
          id: "#{project}-#{state}-#{n}",
          name: "W #{n}",
          level: 1,
          state: state,
          project_id: project,
          project: project,
          site_id: "s"
        }
      end
    end

    @closed %{groups: 1, lines: %{}}

    test "cuts a group to two lines and each press adds ten lines" do
      per_row = Page.per_row("project")
      all = squares(1_000)

      assert %{groups: [one]} = Page.floor_view(all, "project", :all, @closed)
      assert length(one.squares) == 2 * per_row
      assert one.total == 1_000
      assert one.left == 1_000 - 2 * per_row
      assert one.next == 10 * per_row

      open = %{groups: 1, lines: %{"p" => 1}}
      assert %{groups: [one]} = Page.floor_view(all, "project", :all, open)
      assert length(one.squares) == 12 * per_row

      open = %{groups: 1, lines: %{"p" => 5}}
      assert %{groups: [one]} = Page.floor_view(all, "project", :all, open)
      assert one.left == 0
      assert length(one.squares) == 1_000
    end

    test "cuts the groups to six and each press adds six" do
      all = Enum.flat_map(1..20, &squares(1, :draft, "p#{&1}"))

      assert %{groups: groups, hidden_groups: 14, next_groups: 6} =
               Page.floor_view(all, "project", :all, @closed)

      assert length(groups) == 6

      assert %{groups: groups, hidden_groups: 2, next_groups: 2} =
               Page.floor_view(all, "project", :all, %{groups: 3, lines: %{}})

      assert length(groups) == 18
    end

    test "a lit state keeps its squares and the groups that hold one" do
      all = squares(30, :failing, "a") ++ squares(50, :draft, "b") ++ squares(2, :draft, "c")

      assert %{groups: [%{key: "b", total: 50}, %{key: "c", total: 2}]} =
               Page.floor_view(all, "project", :draft, @closed)

      assert %{groups: [%{key: "a", total: 30, failing: 30}]} =
               Page.floor_view(all, "project", :failing, @closed)

      assert %{groups: [], hidden_groups: 0} = Page.floor_view(all, "project", :paused, @closed)
    end

    test "a line is as many squares as the group's grid has columns" do
      for {by, columns} <- [{"project", 20}, {"level", 32}, {"site", 52}] do
        assert Page.per_row(by) == columns
        assert MishkaAutomationWeb.Overview.Parts.columns(by) =~ "repeat(#{columns},"
      end
    end
  end
end
