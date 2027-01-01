# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowsPageTest do
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Memory, only: [queries_anywhere: 1]
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{Template, Workflow}
  alias MishkaAutomation.Test.Leaving
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index
  alias MishkaAutomationWeb.Templates.WorkflowChrome
  alias MishkaCmsCore.Layouts.SidebarStatus
  alias MishkaCmsCore.Localized

  @path "/admin/dashboard/automation/workflows"
  @area "admin:dashboard:automation:workflow"

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a bit",
        "settings" => %{"seconds" => 5}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    %{admin: admin, project: project}
  end

  defp workflow(ctx, name, publish? \\ true, project \\ nil) do
    draft = Map.put(@draft, "meta", %{"name" => name})
    project_id = (project || ctx.project).id

    workflow =
      create_workflow!(%{project_id: project_id, draft: draft}, opts(ctx))

    if publish?, do: MishkaAutomation.publish_workflow!(workflow, opts(ctx)), else: workflow
  end

  defp open(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    # The rows first, then the counts the table reads once the rows are drawn.
    settled(view)
  end

  defp names(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=workflow-name]")
    |> Enum.map(&LazyHTML.text/1)
    |> Enum.map(&String.trim/1)
  end

  # A master on All sites picks the site in the New workflow form's Site combobox, as the browser
  # does when an option of its list is clicked.
  defp pick_site(view, site), do: pick(view, "site_id", site.id, site.name)

  defp pick(view, field, id, label) do
    view
    |> element("[id^=search-select-new-workflow-form][id$=-#{field}]")
    |> render_hook("relation_select", %{"filter" => field, "id" => id, "label" => label})

    view
  end

  defp pick_project(view, project), do: pick(view, "project_id", project.id, project.name)

  defp assert_opens_editor(view, name) do
    {path, flash} = assert_redirect(view)
    assert path =~ ~r{^/admin/dashboard/automation/workflows/[^/]+/edit$}
    assert unmarked(flash["info"]) =~ ~s("#{name}" was created as a draft.)
  end

  defp tick(view, :rows, workflows), do: Enum.each(workflows, &tick(view, &1))

  defp tick(view, :page, _workflows),
    do: view |> element("[data-testid=workflows-tick-page]") |> render_click()

  defp tick(view, workflow) do
    view
    |> element("[data-testid=workflow-tick][phx-value-id='#{workflow.id}']")
    |> render_click()
  end

  test "the page lists the workflows with their state, newest first", ctx do
    view = open(ctx.conn)
    assert has_element?(view, "[data-testid=workflows-first]", words("It starts as a draft."))
    refute has_element?(view, "[data-testid=workflows-evals]")

    workflow(ctx, "Older")
    workflow(ctx, "Newer", false)

    view = open(ctx.conn)
    refute has_element?(view, "[data-testid=workflows-first]")

    assert has_element?(view, "h1", words("Workflows"))
    assert names(view) == ["Newer", "Older"]
    assert has_element?(view, "[data-state=draft] [data-testid=workflow-state]", words("Draft"))

    assert has_element?(
             view,
             "[data-state=healthy] [data-testid=workflow-state]",
             words("Not run yet")
           )

    assert has_element?(view, "[data-state=draft] [data-testid=workflow-cost]", words("n/a"))

    render_async(view)

    assert unmarked(render(element(view, "a[data-testid=workflows-evals]"))) =~
             "Workflow evals: not run yet"

    row = view |> element("[data-testid=workflow-row]", "Newer") |> render()
    assert unmarked(row) =~ Components.pinned_actions(:row)
    assert unmarked(row) =~ Components.card_mode(:row)

    for label <- ["Workflow", "Level", "State", "Latest run", "Last 20 runs", "Well", "Cost"],
        do: assert(unmarked(row) =~ label)

    assert has_element?(
             view,
             "[data-testid=workflow-row] [data-role=workflow-row-actions] button[phx-click]"
           )

    assert has_element?(view, "[data-testid=workflow-row] [data-testid=workflow-tick]")
  end

  test "the list drops Cost and Last 20 runs, then Level, as its card narrows, and keeps its filters on one row",
       ctx do
    workflow(ctx, "Narrowing")
    view = open(ctx.conn)

    # the card is its own container, so the columns follow the room it has and the table has no
    # minimum width that scrolls it sideways at the width of a laptop
    html = render(view)
    assert html =~ "@container"
    refute html =~ "min-w-[1060px]"

    row = view |> element("[data-testid=workflow-row]", "Narrowing") |> render()
    assert row =~ "@max-[1039px]:grid-cols-"
    assert row =~ "@max-[759px]:grid-cols-"
    assert row =~ "min-[981px]:@max-[1039px]:hidden"
    assert row =~ "min-[981px]:@max-[759px]:hidden"

    assert has_element?(
             view,
             ~s([data-testid=workflow-cost][class*="min-[981px]:@max-[1039px]:hidden"])
           )

    # the six filters are one grid row from 1180px, Project and Owner among them
    filters = view |> element("[data-testid=workflows-filters]") |> render()
    assert filters =~ "min-[1180px]:grid-cols-"

    for name <- ~w(q project owner level trigger version),
        do: assert(has_element?(view, "[data-testid=workflows-filter-#{name}]"))
  end

  test "no link to the builder is there on a phone, on a card or on a run's page", ctx do
    workflow = workflow(ctx, "Lane 1")
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    for path <- [@path, MishkaAutomationWeb.Routes.run_path(run.id)] do
      links =
        ctx.conn
        |> open(path)
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("main a[href*='/#{workflow.id}/edit']")
        |> LazyHTML.attribute("class")

      assert links != []
      assert Enum.all?(links, &(&1 =~ "max-[640px]:hidden"))
      # A link with an important display is hidden only by an important `hidden`.
      refute Enum.any?(links, &(&1 =~ "flex!" and not (&1 =~ "max-[640px]:hidden!")))
    end
  end

  test "a phone keeps all filters but the search under one button that says how many are on",
       ctx do
    workflow(ctx, "Narrowing")
    view = open(ctx.conn)
    more = "[data-testid=workflows-more-filters]"

    assert has_element?(view, more, "More filters")
    refute has_element?(view, "[data-testid=workflows-more-filters-on]")

    assert has_element?(
             view,
             "[data-testid=workflows-filters] > [data-testid=workflows-filter-q]"
           )

    for name <- ~w(project owner level trigger) do
      assert has_element?(
               view,
               "#workflows-more-filters > [data-testid=workflows-filter-#{name}]"
             )
    end

    view |> filter_form() |> render_change(%{"level" => "1"})
    assert has_element?(view, "[data-testid=workflows-more-filters-on]", "1")
  end

  test "Pause live holds a workflow made elsewhere out of the table until Resume", ctx do
    workflow(ctx, "Older")
    view = open(ctx.conn)

    view |> element("[data-testid=page-live]") |> render_click()
    workflow(ctx, "Made elsewhere", false)
    render_async(view)

    assert has_element?(view, "[data-testid=page-live-band]", "1 change waits")
    assert names(view) == ["Older"]

    view |> element("[data-testid=page-live-band-resume]") |> render_click()
    render_async(view)
    assert "Made elsewhere" in names(view)
  end

  test "a full page that takes a row made elsewhere still counts a page of rows", ctx do
    for n <- 1..20, do: workflow(ctx, "Workflow #{n}", false)
    view = open(ctx.conn)
    assert unmarked(render(view)) =~ "Showing 1 to 20 of 20"

    view |> element("[data-testid=page-live]") |> render_click()
    workflow(ctx, "Made elsewhere", false)
    render_async(view)
    view |> element("[data-testid=page-live-band-resume]") |> render_click()
    render_async(view)

    assert "Made elsewhere" in names(view)
    assert unmarked(render(view)) =~ "Showing 1 to 20 of 21"
  end

  test "a project renamed elsewhere renames its rows and the Project choice in place", ctx do
    workflow(ctx, "Restock shelves")
    other = create_project!(%{name: "Support"}, opts(ctx))
    workflow(ctx, "Answer mail", true, other)
    view = open(ctx.conn)

    MishkaAutomation.update_project!(ctx.project, %{name: "Newsroom"}, opts(ctx))
    html = view |> settled() |> render()
    assert html =~ "Newsroom"
    refute html =~ "Content"
    assert html =~ "Support"
  end

  test "past the first page a new workflow waits behind the newer line", ctx do
    for n <- 1..21, do: workflow(ctx, "Workflow #{n}", false)
    view = open(ctx.conn, @path <> "?page=2")
    assert length(names(view)) == 1
    assert has_element?(view, "[data-testid=workflows-page][data-page='2'][aria-current=page]")
    assert has_element?(view, "[data-testid=workflows-page][disabled]", "Next")

    workflow(ctx, "Brand new", false)
    render_async(view)

    assert has_element?(view, "[data-testid=workflows-table-newer]", "1 newer workflow")
    refute "Brand new" in names(view)

    view |> element("[data-testid=workflows-table-newer-top]") |> render_click()
    render_async(view)
    refute has_element?(view, "[data-testid=workflows-table-newer]")
    assert "Brand new" in names(view)
  end

  describe "the order of the list" do
    # A workflow in every state the pages show, made in this order, with names in another.
    setup ctx do
      made =
        for {name, state} <- [
              {"delta", :running},
              {"Echo", :failing},
              {"alpha", :waiting},
              {"Bravo", :failing},
              {"charlie", :healthy},
              {"Foxtrot", :paused},
              {"golf", :draft}
            ],
            into: %{},
            do: {name, in_state(ctx, name, state)}

      %{made: made}
    end

    defp in_state(ctx, name, :draft), do: workflow(ctx, name, false)
    defp in_state(ctx, name, :healthy), do: workflow(ctx, name)

    defp in_state(ctx, name, :paused),
      do: ctx |> workflow(name) |> MishkaAutomation.pause_workflow!(opts(ctx))

    defp in_state(ctx, name, state) do
      workflow = workflow(ctx, name)
      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

      case state do
        :failing -> Ash.Seed.update!(run, %{state: :failed})
        :running -> Ash.Seed.update!(run, %{state: :running})
        :waiting -> run |> Ash.Seed.update!(%{state: :waiting}) |> card(ctx)
      end

      workflow
    end

    defp card(run, ctx) do
      Ash.Seed.seed!(MishkaAutomation.Wait, %{
        run_id: run.id,
        site_id: ctx.site.id,
        step_id: "wait",
        kind: :decision
      })
    end

    defp sort_by(view, by) do
      view |> form("#workflows-sort-form") |> render_change(%{"sort" => by})
      settled(view)
    end

    defp turn(view) do
      view |> element("[data-testid=workflows-sort-turn]") |> render_click()
      settled(view)
    end

    defp turn_words(view),
      do: view |> element("[data-testid=workflows-sort-turn] span") |> render() |> unmarked()

    defp sort_choices(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#workflows-sort option")
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
    end

    defp rename(ctx, name, to),
      do: MishkaAutomation.update_workflow_settings!(ctx.made[name], %{name: to}, opts(ctx))

    @newest ~w(golf Foxtrot charlie Bravo alpha Echo delta)
    @needs ~w(Bravo Echo alpha delta golf Foxtrot charlie)
    @by_name ~w(alpha Bravo charlie delta Echo Foxtrot golf)

    test "is the newest first, and so is one the address names wrongly", ctx do
      for query <-
            ~w(?sort=urgency ?sort=created ?sort=name:up ?sort=needs:desc ?sort[]=name ?sort=) do
        view = open(ctx.conn, @path <> query)
        assert {query, names(view)} == {query, @newest}
      end

      view = open(ctx.conn)
      assert names(view) == @newest

      assert has_element?(
               view,
               "[data-testid=workflows-sorted]",
               "Sorted by created, newest first"
             )
    end

    test "is picked beside the result, turned by the button joined to it, and kept in the address",
         ctx do
      view = open(ctx.conn)
      assert sort_choices(view) == ["Created", "Last changed", "Name", "Needs you first"]
      assert turn_words(view) =~ "Newest first"

      turn(view)
      assert_patch(view, @path <> "?sort=created%3Aasc")
      assert names(view) == Enum.reverse(@newest)
      assert turn_words(view) =~ "Oldest first"

      # Another field starts its own way, whichever way the last one went.
      sort_by(view, "name")
      assert_patch(view, @path <> "?sort=name")
      assert names(view) == @by_name
      assert turn_words(view) =~ "A to Z"

      turn(view)
      assert_patch(view, @path <> "?sort=name%3Adesc")
      assert names(view) == Enum.reverse(@by_name)
      assert turn_words(view) =~ "Z to A"
      assert has_element?(view, "[data-testid=workflows-sorted]", "Sorted by name, Z to A")

      sort_by(view, "needs")
      assert_patch(view, @path <> "?sort=needs")
      assert names(view) == @needs
      refute has_element?(view, "[data-testid=workflows-sort-turn]")

      assert has_element?(
               view,
               "[data-testid=workflows-needs-order]",
               "failing, waiting, running, then the rest"
             )

      sort_by(view, "created")
      assert_patch(view, @path)
      assert names(view) == @newest

      view = open(ctx.conn, @path <> "?sort=name:desc")
      assert names(view) == Enum.reverse(@by_name)
      assert has_element?(view, "#workflows-sort option[selected][value=name]")
    end

    test "Last changed is what a person changed, not what ran, and the row says when", ctx do
      rename(ctx, "delta", "delta, changed")
      start_run!(%{workflow_id: ctx.made["charlie"].id}, opts(ctx))
      changed = ["delta, changed" | ~w(golf Foxtrot charlie Bravo alpha Echo)]

      view = open(ctx.conn, @path <> "?sort=changed")
      assert names(view) == changed
      turn(view)
      assert_patch(view, @path <> "?sort=changed%3Aasc")
      assert names(view) == Enum.reverse(changed)
    end

    test "is said in each row: when it was changed, or when it was made", ctx do
      now = DateTime.utc_now()

      Ash.Seed.update!(ctx.made["alpha"], %{
        inserted_at: DateTime.add(now, -3, :hour),
        updated_at: DateTime.add(now, -10, :minute)
      })

      for {sort, said} <- [
            {"changed", "changed 10 min. ago"},
            {"created", "created 3 hr. ago"},
            {"name", "created 3 hr. ago"},
            {"needs", "created 3 hr. ago"}
          ] do
        view = open(ctx.conn, @path <> "?q=alpha&sort=" <> sort)
        assert {sort, times(view)} == {sort, [said]}
      end
    end

    defp times(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=workflow-time]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
    end

    test "goes both ways with a filter, Clear and the second page", ctx do
      later = for n <- 1..20, do: "Later #{100 + n}"
      for name <- later, do: workflow(ctx, name, false)
      drafts = ["golf" | later]

      for {sort, expected} <- [
            {"created", Enum.reverse(drafts)},
            {"created:asc", drafts},
            {"changed", Enum.reverse(drafts)},
            {"changed:asc", drafts},
            {"name", drafts},
            {"name:desc", Enum.reverse(drafts)},
            {"needs", Enum.reverse(drafts)}
          ] do
        {first, second} = Enum.split(expected, 20)
        query = "?state=draft&sort=#{sort}"
        assert {sort, names(open(ctx.conn, @path <> query))} == {sort, first}
        assert {sort, names(open(ctx.conn, @path <> query <> "&page=2"))} == {sort, second}
      end

      view = open(ctx.conn, @path <> "?sort=needs&page=2")

      assert names(view) ==
               ["Later 104", "Later 103", "Later 102", "Later 101"] ++ ~w(golf Foxtrot charlie)

      view = open(ctx.conn, @path <> "?sort=name&state=draft&page=2")
      turn(view)
      assert_patch(view, @path <> "?sort=name%3Adesc&state=draft")
      assert hd(names(view)) == "Later 120"

      view |> element("[data-testid=workflows-clear]") |> render_click()
      assert_patch(view, @path <> "?sort=name%3Adesc")
      settled(view)
      refute has_element?(view, "[data-testid=workflows-clear]")
    end

    test "holds while workflows are made and changed elsewhere", ctx do
      view = open(ctx.conn, @path <> "?sort=name")
      workflow(ctx, "bus", false)
      assert names(settled(view)) == ~w(alpha Bravo bus charlie delta Echo Foxtrot golf)

      rename(ctx, "alpha", "hotel")
      assert names(settled(view)) == ~w(Bravo bus charlie delta Echo Foxtrot golf hotel)

      view = open(ctx.conn, @path <> "?sort=needs")
      workflow(ctx, "india", false)
      assert names(settled(view)) == ~w(Bravo Echo hotel delta india bus golf Foxtrot charlie)

      view = open(ctx.conn, @path <> "?sort=changed")
      rename(ctx, "delta", "juliet")
      assert hd(names(settled(view))) == "juliet"

      view = open(ctx.conn, @path <> "?sort=changed:asc")
      rename(ctx, "Echo", "kilo")
      assert List.last(names(settled(view))) == "kilo"

      view = open(ctx.conn, @path <> "?sort=created:asc")
      workflow(ctx, "lima", false)
      assert List.last(names(settled(view))) == "lima"

      view = open(ctx.conn)
      workflow(ctx, "mike", false)
      assert hd(names(settled(view))) == "mike"
    end

    test "past the first page a workflow made elsewhere is only counted where it is not on top",
         ctx do
      for n <- 1..14, do: workflow(ctx, "Later #{100 + n}", false)

      for {sort, line?} <- [
            {"name", false},
            {"needs", false},
            {"created:asc", false},
            {"created", true}
          ] do
        view = open(ctx.conn, @path <> "?page=2&sort=#{sort}")
        shown = names(view)
        workflow(ctx, "zulu #{sort}", false)
        settled(view)

        assert {sort, names(view)} == {sort, shown}
        assert {sort, has_element?(view, "[data-testid=workflows-table-newer]")} == {sort, line?}
      end
    end

    test "costs no query more than the list did", ctx do
      counted = fn path ->
        SidebarStatus.changed(ctx.site.id)
        {view, queries} = queries_anywhere(fn -> open(ctx.conn, path) end)
        GenServer.stop(view.pid)
        length(queries)
      end

      plain = counted.(@path)

      for sort <- ~w(created:asc changed changed:asc name name:desc needs),
          do: assert({sort, counted.(@path <> "?sort=" <> sort)} == {sort, plain})
    end

    test "is a site admin's own rows only, and every site's for a master", ctx do
      other = create_site!(name: "shop")

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      project = create_project!(%{name: "Ops"}, actor: other_admin, tenant: other.id)

      create_workflow!(%{project_id: project.id, name: "bravo theirs"},
        actor: other_admin,
        tenant: other.id
      )

      view = open(ctx.conn, @path <> "?sort=name")
      assert names(view) == List.insert_at(@by_name, 2, "bravo theirs")

      view = open(log_in(build_conn_for_host(), ctx.admin), @path <> "?sort=name")
      assert names(view) == @by_name
      turn(view)
      assert names(view) == Enum.reverse(@by_name)
      sort_by(view, "needs")
      assert names(view) == @needs
    end

    test "is not shown on the Board, which keeps it for the lanes", ctx do
      view = open(ctx.conn, @path <> "?sort=name&view=board")
      refute has_element?(view, "[data-testid=workflows-sort]")
      assert Enum.filter(names_on_board(view), &(&1 in ~w(Bravo Echo))) == ~w(Bravo Echo)

      view |> filter_form() |> render_change(%{"level" => "1"})
      assert_patch(view, @path <> "?level=1&sort=name&view=board")

      assert names(open(ctx.conn, @path <> "?sort=name&view=lanes")) == @by_name
    end

    test "of the archived ones has no Needs you first", ctx do
      for name <- ~w(delta Echo alpha),
          do: MishkaAutomation.archive_workflow!(ctx.made[name], opts(ctx))

      view = open(ctx.conn, @path <> "?scope=archived&sort=needs")
      assert sort_choices(view) == ["Created", "Last changed", "Name"]
      assert archived_names(view) == ~w(alpha Echo delta)

      turn(view)
      assert_patch(view, @path <> "?scope=archived&sort=created%3Aasc")
      assert archived_names(view) == ~w(delta Echo alpha)

      sort_by(view, "name")
      assert archived_names(view) == ~w(alpha delta Echo)

      assert view |> element("[data-testid=workflows-archived]") |> render() |> unmarked() =~
               "created just now"
    end

    defp archived_names(view) do
      html = view |> element("[data-testid=workflows-archived]") |> render()

      ~w(delta Echo alpha)
      |> Enum.filter(&(html =~ &1))
      |> Enum.sort_by(&(html |> :binary.match(&1) |> elem(0)))
    end

    test "on a phone is a line of its own with 44 px to touch, and is no filter", ctx do
      view = open(ctx.conn, @path <> "?sort=name")

      assert has_element?(view, ~s(#workflows-sort-form[class*="max-[640px]:w-full"]))
      assert has_element?(view, ~s(#workflows-sort-form > div[class*="max-[640px]:h-11"]))
      assert has_element?(view, ~s(#workflows-sort-turn[class*="max-[640px]:min-w-11"]))
      assert has_element?(view, "label[for=workflows-sort]", "Sort by")

      assert view |> element("#workflows-sort-turn") |> render() |> unmarked() =~
               ~s(aria-label="A to Z. Change to: Z to A")

      refute has_element?(view, "[data-testid=workflows-more-filters-on]")
      refute has_element?(view, "[data-testid=workflows-clear]")
    end
  end

  test "the filters live in the address, as #28 names them", ctx do
    other = create_project!(%{name: "Ops"}, opts(ctx))
    workflow(ctx, "Publish a post")
    workflow(ctx, "Restock", true, other)
    workflow(ctx, "A draft", false)

    view = open(ctx.conn)

    view |> filter_form() |> render_change(%{"q" => "post"})
    assert_patch(view, @path <> "?q=post")
    render_async(view)
    assert names(view) == ["Publish a post"]

    view |> element("[data-testid=workflows-chip-draft]") |> render_click()
    assert_patch(view, @path <> "?q=post&state=draft")
    render_async(view)
    assert names(view) == []
    assert has_element?(view, "[data-testid=workflows-empty]", "Nothing fits")

    view = open(ctx.conn, @path <> "?project=#{other.id}")
    assert names(view) == ["Restock"]

    view = open(ctx.conn, @path <> "?" <> URI.encode_query(%{"q" => "<script>"}))
    assert names(view) == []
    assert has_element?(view, "[data-testid=workflows-empty]", "Nothing fits")

    view = open(ctx.conn, @path <> "?state=draft")
    assert names(view) == ["A draft"]
  end

  # The page's filter row is one form of the table's filters: a change in it is the page's "filter" event.
  defp filter_form(view), do: form(view, "#workflows-filters-form")

  test "Starts from lists the installed trigger types only, never a chat no plugin adds", ctx do
    workflow(ctx, "Publish a post")
    view = open(ctx.conn)

    offered =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=workflows-filter-trigger] select[name=trigger] option")
      |> Enum.flat_map(&LazyHTML.attribute(&1, "value"))
      |> Enum.reject(&(&1 == ""))

    installed = :trigger_types |> MishkaAutomation.Plugins.infos() |> Enum.map(& &1.key)

    assert Enum.sort(offered) == Enum.sort(installed)
    refute "chat" in offered
    refute render(view) =~ "A chat message"
  end

  test "Level and Starts from are the table's selects and live in the address", ctx do
    workflow(ctx, "Publish a post")
    view = open(ctx.conn)

    assert has_element?(view, "[data-testid=workflows-filter-level] select[name=level]")
    assert has_element?(view, "[data-testid=workflows-filter-trigger] select[name=trigger]")

    view |> filter_form() |> render_change(%{"level" => "4"})
    assert_patch(view, @path <> "?level=4")
    render_async(view)
    assert names(view) == []

    view |> filter_form() |> render_change(%{"level" => "2", "trigger" => "schedule"})
    assert_patch(view, @path <> "?level=2&trigger=schedule")
    render_async(view)
    assert names(view) == []

    view |> filter_form() |> render_change(%{"level" => "2", "trigger" => "manual"})
    assert_patch(view, @path <> "?level=2&trigger=manual")
    render_async(view)
    assert names(view) == ["Publish a post"]

    view |> filter_form() |> render_change(%{"level" => "", "trigger" => ""})
    assert_patch(view, @path)
    render_async(view)
    assert names(view) == ["Publish a post"]

    view = open(ctx.conn, @path <> "?level=4")
    assert names(view) == []
    assert has_element?(view, "[data-testid=workflows-filter-level] option[selected][value='4']")
  end

  # The table's Project or Owner combobox: opened, its options are read as the browser asks.
  defp open_filter(view, name) do
    view
    |> element("#search-select-#{Index.table_id()}-#{name}")
    |> render_hook("relation_focus", %{"filter" => name})

    view
  end

  # A person of the site, as a picker of people says them.
  defp person(%{email: email}, ctx),
    do: "#{MishkaAutomation.People.display(email)} - #{email} - #{ctx.site.name}"

  defp filter_options(view, name) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#search-select-#{Index.table_id()}-#{name}-list [role=option]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
  end

  defp pick_filter(view, name, id, label) do
    view
    |> element("#search-select-#{Index.table_id()}-#{name}")
    |> render_hook("relation_select", %{"filter" => name, "id" => id, "label" => label})

    view
  end

  test "Project and Owner search what the reader sees, and a pick is written into the address",
       ctx do
    other = create_project!(%{name: "Ops"}, opts(ctx))
    workflow(ctx, "Publish a post")
    workflow(ctx, "Restock", true, other)

    view = open(log_in(build_conn_for_host(), ctx.admin))

    assert has_element?(view, "[data-testid=workflows-filter-project] [role=combobox]")
    assert has_element?(view, "[data-testid=workflows-filter-owner] [role=combobox]")
    refute has_element?(view, "select[name=project]")
    refute has_element?(view, "select[name=owner]")

    assert view |> open_filter("project") |> filter_options("project") == [
             "Content · 1 active",
             "Ops · 1 active"
           ]

    pick_filter(view, "project", other.id, "Ops · 1 active")
    assert_patch(view, @path <> "?project=#{other.id}")
    settled(view)
    assert names(view) == ["Restock"]

    pick_filter(view, "project", other.id, "Ops · 1 active")
    assert_patch(view, @path)
    settled(view)
    assert Enum.sort(names(view)) == ["Publish a post", "Restock"]

    assert view |> open_filter("owner") |> filter_options("owner") == [person(ctx.admin, ctx)]

    pick_filter(view, "owner", ctx.admin.id, person(ctx.admin, ctx))
    assert_patch(view, @path <> "?owner=#{ctx.admin.id}")
  end

  test "a person with a role in one project is offered only that project", ctx do
    create_project!(%{name: "Ops"}, opts(ctx))
    editor = create_user_with_permissions!([@area], site_id: ctx.site.id)

    MishkaAutomation.add_member!(%{project_id: ctx.project.id, user_id: editor.id, role: :editor},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    view = open(log_in(build_conn_for_host(), editor))

    assert view |> open_filter("project") |> filter_options("project") == ["Content · 0 active"]

    assert view |> open_filter("owner") |> filter_options("owner") |> Enum.sort() ==
             Enum.sort([person(ctx.admin, ctx), person(editor, ctx)])
  end

  test "Owner finds a person by the words of the name the list says", ctx do
    named = "lena.fischer@site.test"
    lena = create_user_with_permissions!([@area], site_id: ctx.site.id, email: named)

    MishkaAutomation.add_member!(%{project_id: ctx.project.id, user_id: lena.id, role: :editor},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    view = open(log_in(build_conn_for_host(), ctx.admin))

    search = fn words ->
      view
      |> element("#search-select-#{Index.table_id()}-owner")
      |> render_hook("relation_search", %{"filter" => "owner", "value" => words})

      filter_options(view, "owner")
    end

    open_filter(view, "owner")
    assert search.("Lena Fischer") == [person(lena, ctx)]
    assert search.("fischer@site") == [person(lena, ctx)]
    assert search.("nobody here") == []
  end

  test "a site's viewer sees the rows and none of the actions a publisher has", ctx do
    workflow(ctx, "Digest")
    viewer = create_user_with_permissions!([@area], site_id: ctx.site.id)

    MishkaAutomation.add_member!(%{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    conn = log_in(build_conn_for_host(), viewer)
    view = open(conn)

    assert names(view) == ["Digest"]
    refute has_element?(view, "[data-testid=workflow-row] button[title='Pause']")
    refute has_element?(view, "[data-testid=workflow-row] button[title='Archive']")
    refute has_element?(view, "[data-testid=workflow-site]")

    outsider = create_user_with_permissions!([@area], site_id: ctx.site.id)
    view = open(log_in(build_conn_for_host(), outsider))
    assert names(view) == []
  end

  test "a master on All sites sees every site's rows, each with its site", ctx do
    workflow(ctx, "Here")
    other = create_site!(name: "shop")

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    project =
      create_project!(%{name: "Ops"}, actor: other_admin, tenant: other.id)

    create_workflow!(%{project_id: project.id, name: "There"},
      actor: other_admin,
      tenant: other.id
    )

    view = open(ctx.conn)

    assert Enum.sort(names(view)) == ["Here", "There"]
    assert has_element?(view, "[data-testid=workflow-site][data-role=site-label]", "shop")
    assert has_element?(view, "[data-testid=workflow-site] svg")

    sites = length(MishkaCmsCore.Runtime.States.SiteState.get_active_sites())
    assert render(view) =~ "Every workflow of the #{sites} sites in one list"
  end

  test "New workflow sends a typed name as one change that reads no template, and a tab keeps it",
       ctx do
    for conn <- [log_in(build_conn_for_host(), ctx.admin), ctx.conn] do
      view = open(conn)
      render_click(view, "new_workflow", %{})
      form = element(view, "[id^=new-workflow-form] form")
      name = "[id^=new-workflow-form] input[name='form[name]']"
      assert has_element?(view, name <> "[phx-debounce='300']")

      typed = %{"form" => %{"name" => "Late parcels"}, "_target" => ["form", "name"]}
      {_html, read} = queries_anywhere(fn -> render_change(form, typed) end)
      # The names of the chosen project and owner, which the form's pickers read themselves.
      assert Enum.uniq(read) -- ["mishka_automation_projects", "users"] == []

      view |> element("[id^=new-workflow-form] [role=tab][data-step=trust]") |> render_click()
      assert has_element?(view, name <> "[value='Late parcels']")
    end
  end

  test "a master's New workflow picks the site in a combobox, also one with no project yet",
       ctx do
    shop = create_site!(name: "shop", host: "shop.localhost", active: true)
    cache_site(shop)

    view = open(ctx.conn)

    assert has_element?(view, "[id^=new-workflow-form] [role=combobox][phx-value-filter=site_id]")
    refute has_element?(view, "[id^=new-workflow-form] select[name='form[project_id]']")
    refute has_element?(view, "[id^=new-workflow-form] input[name='form[new_project]']")

    pick_site(view, shop)

    assert has_element?(
             view,
             "[id^=new-workflow-form] input[name='form[new_project]'][value='General']"
           )

    view
    |> form("[id^=new-workflow-form] form")
    |> render_submit(%{"form" => %{"start_with" => "empty", "name" => "On the shop"}})

    assert [%{site_id: site_id, project_id: project_id}] =
             Workflow
             |> Ash.Query.filter_input(%{name: "On the shop"})
             |> Ash.read!(authorize?: false, tenant: shop.id)

    assert site_id == shop.id

    assert %{name: "General"} =
             Ash.get!(MishkaAutomation.Project, project_id, authorize?: false, tenant: shop.id)
  end

  test "a site's admin is given no Site field, and the project combobox offers its projects",
       ctx do
    view = open(log_in(build_conn_for_host(), ctx.admin))

    refute has_element?(view, "[id^=new-workflow-form] [phx-value-filter=site_id]")

    assert has_element?(
             view,
             "[id^=new-workflow-form] [role=combobox][phx-value-filter=project_id]"
           )

    assert has_element?(view, "[id^=new-workflow-form] [phx-value-filter=owner_id]")

    view
    |> element("[id^=search-select-new-workflow-form][id$=-project_id]")
    |> render_hook("relation_search", %{"filter" => "project_id", "value" => "Cont"})

    assert has_element?(view, "[id^=search-select-new-workflow-form][id$=-project_id]", "Content")
    refute has_element?(view, "[id^=new-workflow-form] select[name='form[project_id]']")
  end

  describe "New workflow on a site with no project" do
    setup ctx do
      MishkaAutomation.destroy_project!(ctx.project, opts(ctx))
      :ok
    end

    test "it names a new project, which is made with the draft", ctx do
      view = ctx.conn |> open() |> pick_site(ctx.site)

      refute has_element?(view, "[id^=new-workflow-form] [phx-value-filter=project_id]")

      assert has_element?(
               view,
               "[id^=new-workflow-form] input[name='form[new_project]'][value='General']"
             )

      view
      |> form("[id^=new-workflow-form] form")
      |> render_submit(%{
        "form" => %{"start_with" => "empty", "name" => "First one", "new_project" => "Shop"}
      })

      assert [%{name: "Shop"} = shop] = Ash.read!(MishkaAutomation.Project, opts(ctx))

      assert [%{project_id: project_id}] =
               Workflow
               |> Ash.Query.filter_input(%{name: "First one"})
               |> Ash.read!(opts(ctx))

      assert project_id == shop.id
      assert_opens_editor(view, "First one")
    end

    test "the empty page gives the first step, and says a project is made with it", ctx do
      view = open(ctx.conn)

      assert has_element?(view, "[data-testid=workflows-first]", "Create your first workflow")
      assert has_element?(view, "[data-testid=workflows-first]", "One named General is made")
      assert has_element?(view, "[data-testid=workflows-first-new]")
    end

    test "a project made after the page opened is picked when the form opens, not named again",
         ctx do
      view = ctx.conn |> open() |> pick_site(ctx.site)
      assert has_element?(view, "[id^=new-workflow-form] input[name='form[new_project]']")

      general = create_project!(%{name: "General"}, opts(ctx))
      view |> element("[data-testid=workflows-first-new]") |> render_click()

      refute has_element?(view, "[id^=new-workflow-form] input[name='form[new_project]']")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_submit(%{"form" => %{"start_with" => "empty", "name" => "Second one"}})

      assert [%{project_id: project_id}] =
               Workflow
               |> Ash.Query.filter_input(%{name: "Second one"})
               |> Ash.read!(opts(ctx))

      assert project_id == general.id
      assert [_general] = Ash.read!(MishkaAutomation.Project, opts(ctx))
    end

    test "a person who may not make a project is told who can give them a role, and offered no button",
         ctx do
      person = create_user_with_permissions!([@area], site_id: ctx.site.id)
      view = open(log_in(build_conn_for_host(), person))

      assert has_element?(
               view,
               "[data-testid=workflows-no-role]",
               "Someone who manages this site's projects can add you to one."
             )

      refute has_element?(view, "[data-testid=workflows-first]")
      refute has_element?(view, "[data-testid=workflows-new]")
      refute has_element?(view, "[data-testid=workflows-from-template]")
      refute has_element?(view, "[id^=new-workflow-form] input[name='form[new_project]']")
    end

    test "a create their role forbids says a sentence on the form, and the log no warning", ctx do
      person = create_user_with_permissions!([@area], site_id: ctx.site.id)
      view = open(log_in(build_conn_for_host(), person))

      log =
        ExUnit.CaptureLog.capture_log([level: :warning], fn ->
          view
          |> form("[id^=new-workflow-form] form")
          |> render_submit(%{"form" => %{"start_with" => "empty", "name" => "Mine"}})
        end)

      assert unmarked(render(view)) =~ "Your role does not let you do this"
      refute log =~ "Unhandled error in form submission"
      assert Ash.read!(Workflow, opts(ctx)) == []
    end
  end

  test "who has no project on a site that has some names one of their own, not a second General",
       ctx do
    person =
      create_user_with_permissions!([@area, "admin:dashboard:automation:project"],
        site_id: ctx.site.id
      )

    view = open(log_in(build_conn_for_host(), person))
    name = "General (#{MishkaAutomation.People.display(person)})"

    assert has_element?(
             view,
             "[id^=new-workflow-form] input[name='form[new_project]'][value='#{name}']"
           )
  end

  test "the head leads to Projects for who may open them, and nobody else", ctx do
    projects = "[data-testid=workflows-open-projects][href='#{Routes.projects_path()}']"

    keeper =
      create_user_with_permissions!([@area, "admin:dashboard:automation:project"],
        site_id: ctx.site.id
      )

    reader = create_user_with_permissions!([@area], site_id: ctx.site.id)

    assert build_conn_for_host() |> log_in(keeper) |> open() |> has_element?(projects)
    refute build_conn_for_host() |> log_in(reader) |> open() |> has_element?(projects)
  end

  test "a role given while the page is open brings the button without a reload", ctx do
    person = create_user_with_permissions!([@area], site_id: ctx.site.id)
    view = open(log_in(build_conn_for_host(), person))

    refute has_element?(view, "[data-testid=workflows-new]")

    refute has_element?(
             view,
             "[data-testid=workflows-no-role]",
             "This site has no project yet"
           )

    MishkaAutomation.add_member!(%{project_id: ctx.project.id, user_id: person.id, role: :editor},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    settled(view)
    assert has_element?(view, "[data-testid=workflows-new]")
  end

  test "a master on All sites reads the count of every active site before the page connects",
       ctx do
    shop = create_site!(name: "shop")
    cache_site(shop)

    html = ctx.conn |> get(@path) |> html_response(200)

    assert html =~ "Every workflow of the 2 sites in one list"
    refute html =~ "the 0 sites"
  end

  test "a bulk start says how many it skips, and starts only the workflows that can run", ctx do
    lanes = for n <- 1..2, do: workflow(ctx, "Lane #{n}")
    draft = workflow(ctx, "Only a draft", false)

    paused =
      ctx
      |> workflow("Paused")
      |> MishkaAutomation.pause_workflow!(%{reason: "Holiday"}, opts(ctx))

    view = open(ctx.conn)
    Enum.each([draft, paused | lanes], &tick(view, &1))
    view |> element("[data-testid=workflows-bulk-run_now]") |> render_click()

    asked = unmarked(render(view))
    assert asked =~ "Run 2 workflows now?"
    assert asked =~ "2 of the 4 are paused or drafts and are skipped."
    render_submit(view, "question_confirm", %{})

    assert unmarked(render(view)) =~ "2 runs started. 2 were skipped: paused or a draft."
    started = MishkaAutomation.Run |> Ash.read!(opts(ctx)) |> Enum.map(& &1.workflow_id)
    assert Enum.sort(started) == lanes |> Enum.map(& &1.id) |> Enum.sort()

    # With nothing that can run it asks nothing and starts nothing.
    view = open(ctx.conn)
    Enum.each([draft, paused], &tick(view, &1))
    view |> element("[data-testid=workflows-bulk-run_now]") |> render_click()
    assert unmarked(render(view)) =~ "All 2 are paused or drafts, so nothing can run."
    assert MishkaAutomation.Run |> Ash.read!(opts(ctx)) |> Enum.count() == 2
  end

  test "a bulk Turn on leaves the drafts and says why", ctx do
    draft = workflow(ctx, "Only a draft", false)

    paused =
      ctx
      |> workflow("Paused")
      |> MishkaAutomation.pause_workflow!(%{reason: "Holiday"}, opts(ctx))

    view = open(ctx.conn)
    tick(view, :rows, [draft, paused])
    view |> element("[data-testid=workflows-bulk-resume]") |> render_click()

    assert unmarked(render(view)) =~
             "1 draft was skipped: a draft is published from its own page."

    states = Workflow |> Ash.read!(opts(ctx)) |> Map.new(&{&1.name, &1.state})
    assert %{"Only a draft" => :draft, "Paused" => :active} = states
  end

  describe "changes that are not published" do
    defp waits(workflow, seconds) do
      put_in(workflow.draft, ["steps", Access.at(0), "settings", "seconds"], seconds)
    end

    defp marked(view) do
      for name <- names(view),
          has_element?(
            view,
            "[data-testid=workflow-row]:has([data-testid=workflow-unpublished])",
            name
          ),
          do: name
    end

    test "mark the workflow in the list and on its page until they are published", ctx do
      live = workflow(ctx, "Live as it is")
      changed = workflow(ctx, "Half changed")
      workflow(ctx, "Only a draft", false)

      # A save of the very draft is no change; one the builder writes in more words is none either.
      live = MishkaAutomation.save_draft!(live, live.draft, opts(ctx))
      changed = MishkaAutomation.save_draft!(changed, waits(changed, 9), opts(ctx))

      for workflow <- [live, changed] do
        said = Ash.load!(workflow, :live_version, opts(ctx))
        assert workflow.unpublished == MishkaAutomation.Builder.Publishing.changed?(said)
      end

      view = open(ctx.conn)
      assert marked(view) == ["Half changed"]

      # On a line of its own, so it cuts no word of how the workflow starts.
      refute has_element?(view, ".truncate [data-testid=workflow-unpublished]")

      assert ctx.conn |> open(@path <> "?version=changes") |> names() == ["Half changed"]

      assert ctx.conn |> open(@path <> "?version=live") |> names() == ["Live as it is"]
      assert ctx.conn |> open(@path <> "?version=never") |> names() == ["Only a draft"]

      page = open(ctx.conn, @path <> "/#{changed.id}")
      page |> element("[data-testid=workflow-unpublished]") |> render_click()
      field = "[data-testid=version-drawer-live] [data-testid=version-change-field]"
      assert has_element?(page, field, "5")
      assert has_element?(page, field, "9")

      page = open(ctx.conn, @path <> "/#{live.id}")
      refute has_element?(page, "[data-testid=workflow-unpublished]")

      changed = MishkaAutomation.publish_workflow!(changed, opts(ctx))
      assert changed.unpublished == false
      assert marked(open(ctx.conn)) == []
    end

    test "the open comparison marks the words that differ and follows a publish", ctx do
      live = workflow(ctx, "Greets")
      log = %{"type" => "flow.log", "id" => "say", "name" => "Say"}

      says = fn text ->
        update_in(live.draft, ["steps", Access.at(0)], fn step ->
          step |> Map.merge(log) |> Map.put("settings", %{"message" => text})
        end)
      end

      publish = fn text ->
        live
        |> MishkaAutomation.save_draft!(says.(text), opts(ctx))
        |> MishkaAutomation.publish_workflow!(opts(ctx))
      end

      publish.("Good morning to all")
      MishkaAutomation.save_draft!(live, says.("Good evening to all"), opts(ctx))

      page = open(ctx.conn, @path <> "/#{live.id}")
      page |> element("[data-testid=workflow-unpublished]") |> render_click()
      field = "[data-testid=version-drawer-live] [data-testid=version-change-field]"

      assert has_element?(page, field <> " [data-changed]", "morning")
      assert has_element?(page, field <> " [data-changed]", "evening")
      refute has_element?(page, field <> " [data-changed]", "Good")

      # The text starts where its box does.
      assert render(element(page, field)) =~ ~r/<dd[^>]*><span[^>]*>Good /

      publish.("Good evening to all")
      _heard = :sys.get_state(page.pid)
      refute has_element?(page, field)

      assert has_element?(
               page,
               "[data-testid=version-drawer-live]",
               "The same as the live version"
             )
    end

    test "are read with the row: a page of marked rows costs the queries of one", ctx do
      for n <- 1..2 do
        made = workflow(ctx, "Changed #{n}")
        MishkaAutomation.save_draft!(made, waits(made, 9), opts(ctx))
      end

      counted = fn ->
        SidebarStatus.changed(ctx.site.id)
        queries_anywhere(fn -> open(ctx.conn) end)
      end

      {view, few} = counted.()
      GenServer.stop(view.pid)

      for n <- 3..8 do
        made = workflow(ctx, "Changed #{n}")
        MishkaAutomation.save_draft!(made, waits(made, 9), opts(ctx))
      end

      {view, many} = counted.()
      assert length(marked(view)) == 8
      assert Enum.frequencies(many) == Enum.frequencies(few)
    end

    test "of a workflow that was live before they were kept are said when a node starts", ctx do
      changed = workflow(ctx, "Half changed")
      changed = MishkaAutomation.save_draft!(changed, waits(changed, 9), opts(ctx))
      same = workflow(ctx, "Live as it is")

      [%{updated_at: at}, _same] =
        for workflow <- [changed, same], do: Ash.Seed.update!(workflow, %{unpublished: nil})

      assert %{cron: "@reboot"} = AshOban.Info.oban_scheduled_action(Workflow, :mark_unpublished)

      assert :ok =
               Oban.Testing.perform_job(MishkaAutomation.Engine.Workers.MarkUnpublished, %{},
                 repo: Application.fetch_env!(:mishka_cms_core, :repo)
               )

      read = &Ash.get!(Workflow, &1.id, opts(ctx))

      assert %{unpublished: true, updated_at: ^at} = read.(changed)
      assert %{unpublished: false} = read.(same)
    end
  end

  test "a page of rows costs the queries one row does", ctx do
    workflow(ctx, "Lane 0")

    # The sidebar keeps its count of failed jobs for a while: both openings start without it.
    counted = fn ->
      SidebarStatus.changed(ctx.site.id)
      queries_anywhere(fn -> open(ctx.conn) end)
    end

    {view, few} = counted.()
    # An open list reads each new row as it hears of it.
    GenServer.stop(view.pid)
    for n <- 1..12, do: workflow(ctx, "Lane #{n}")
    {view, many} = counted.()

    assert length(names(view)) == 13
    assert Enum.frequencies(many) == Enum.frequencies(few)
  end

  test "three ticked rows pause together, and Undo turns them on again", ctx do
    workflows = for n <- 1..3, do: workflow(ctx, "Lane #{n}")
    workflow(ctx, "Untouched")
    view = open(ctx.conn)

    Enum.each(workflows, &tick(view, &1))
    assert has_element?(view, "[data-testid=workflows-selection-count]", words("3 selected"))

    ref = watch_telemetry([Index.bulk_event()])
    view |> element("[data-testid=workflows-bulk-pause]") |> render_click()
    assert unmarked(render(view)) =~ "Pause 3 workflows?"
    render_submit(view, "question_confirm", %{})

    assert_received {[:mishka_cms, :automation_bulk], ^ref, %{picked: 3, done: 3},
                     %{kind: "pause"}}

    states = fn -> Workflow |> Ash.read!(opts(ctx)) |> Map.new(&{&1.name, &1.state}) end
    assert %{"Lane 1" => :paused, "Lane 2" => :paused, "Lane 3" => :paused} = states.()
    assert states.()["Untouched"] == :active
    assert unmarked(render(view)) =~ "3 workflows are paused."

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    render(view)
    assert %{"Lane 1" => :active, "Lane 2" => :active, "Lane 3" => :active} = states.()
  end

  test "a page past the last one says so, with the way to the last", ctx do
    for n <- 1..21, do: workflow(ctx, "Workflow #{n}", false)
    view = open(ctx.conn, @path <> "?page=99")
    past = "[data-testid=workflows-past-last]"

    assert has_element?(view, past, words("The list ends at page 2."))
    refute has_element?(view, "[data-testid=workflows-empty]")

    view |> element(past <> " button") |> render_click()
    settled(view)
    assert length(names(view)) == 1
    refute has_element?(view, past)
  end

  test "a window the address opens on Start empty or Describe it puts the focus in that way's field",
       ctx do
    focused = "#new-workflow-window [data-panel-focus]"

    for {new, field} <- [{"empty", "name"}, {"describe", "wish"}] do
      view = open(ctx.conn, @path <> "?new=" <> new)
      assert has_element?(view, focused <> " [name='form[#{field}]']")
    end
  end

  test "a list of one project starts a new workflow in it", ctx do
    support = create_project!(%{name: "Support"}, opts(ctx))

    conn = log_in(build_conn_for_host(), ctx.admin)

    project = "[id^=search-select-new-workflow-form][id$=-project_id]"

    for {query, name} <- [
          {"", "Content"},
          {"&project=" <> support.id, "Support"},
          {"&project=" <> Ash.UUID.generate(), "Content"}
        ] do
      view = open(conn, @path <> "?new=empty" <> query)
      assert has_element?(view, "#{project} input[value='#{name}']")
    end
  end

  test "a paused workflow's row offers no Run now, and one never run is not called healthy",
       ctx do
    off = workflow(ctx, "Off")
    view = open(ctx.conn)
    run_now = "[data-testid=workflow-row] button[title='Run now']"
    assert has_element?(view, run_now)
    assert has_element?(view, "[data-testid=workflow-state]", "Not run yet")

    MishkaAutomation.pause_workflow!(off, %{}, opts(ctx))
    refute has_element?(open(ctx.conn), run_now)
  end

  test "the selection bar offers only what fits the open view, and says how many ticked rows it hides",
       ctx do
    on = workflow(ctx, "On")
    off = ctx |> workflow("Off") |> MishkaAutomation.pause_workflow!(%{}, opts(ctx))
    draft = workflow(ctx, "Idea", false)

    offered = fn view ->
      for kind <- ~w(run_now pause resume move archive),
          has_element?(view, "[data-testid=workflows-bulk-#{kind}]"),
          do: kind
    end

    view = open(ctx.conn)
    tick(view, :rows, [on, off, draft])
    assert has_element?(view, "[data-testid=workflows-selection-count]", words("3 selected"))
    assert offered.(view) == ~w(run_now pause resume move archive)

    for {chip, fitting} <- [
          paused: ~w(resume move archive),
          draft: ~w(move archive),
          healthy: ~w(run_now pause move archive)
        ] do
      view |> element("[data-testid=workflows-chip-#{chip}]") |> render_click()
      settled(view)
      assert offered.(view) == fitting

      assert has_element?(
               view,
               "[data-testid=workflows-selection-count]",
               words("1 selected, 2 hidden by the filters")
             )
    end
  end

  test "the rows a page are the sizes the table declares, and another one is not taken", ctx do
    workflow(ctx, "Lane")
    view = open(ctx.conn, @path <> "?per=50")
    sizes = view |> element("[data-testid=workflows-per]") |> render() |> LazyHTML.from_fragment()

    declared = MishkaGervaz.Resource.Info.Table.page_size_options(Workflow)

    assert sizes |> LazyHTML.query("option") |> LazyHTML.attribute("value") ==
             Enum.map(declared, &to_string/1)

    assert has_element?(view, "[data-testid=workflows-per] option[value='50'][selected]")
    view |> form("#workflows-per-form", %{"per" => "20"}) |> render_change()
    settled(view)
    assert has_element?(view, "[data-testid=workflows-per] option[value='20'][selected]")

    view = open(ctx.conn, @path <> "?per=7")
    assert has_element?(view, "[data-testid=workflows-per] option[value='20'][selected]")
  end

  for {filter, path} <- [search: "?q=Lane", state: "?state=healthy", none: ""],
      ticked <- [:rows, :page] do
    test "archived together, the ticked rows leave the list and nothing stays ticked (#{filter}, #{ticked})",
         ctx do
      workflows = for n <- 1..2, do: workflow(ctx, "Lane #{n}")
      view = open(ctx.conn, @path <> unquote(path))

      tick(view, unquote(ticked), workflows)
      view |> element("[data-testid=workflows-bulk-archive]") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => "No longer needed"})

      # The browser empties the selection with an event sent from an element of the page. Until it
      # is answered that element is as it was before, so the rows must not be in it: they would
      # come back over their own removal.
      assert_push_event(view, "gervaz:exec-js", %{target: target, js: js})
      assert js =~ "clear_selection"
      assert has_element?(view, "##{target}")
      refute has_element?(view, "##{target} [data-testid=workflows-rows]")

      view |> with_target("#workflows-table") |> render_click("clear_selection", %{})
      render_async(view)

      assert names(view) == []
      refute has_element?(view, "[data-testid=workflows-selection-count]")
      assert has_element?(view, "[data-testid=workflows-empty]")
    end
  end

  test "a bulk archive asks of the runs only when one of them ran", ctx do
    [_quiet, ran] = workflows = for name <- ["Quiet", "Ran"], do: workflow(ctx, name)

    asked = fn ->
      view = open(ctx.conn)
      tick(view, :rows, workflows)
      view |> element("[data-testid=workflows-bulk-archive]") |> render_click()
      render(view)
    end

    assert asked.() =~ "They leave this list and start nothing. You can restore them."
    start_run!(%{workflow_id: ran.id}, opts(ctx))
    assert asked.() =~ "Their runs are kept, and you can restore them."
  end

  test "a bulk archive leaves the one another tab archived while it asked, names it, and undoes only its own",
       ctx do
    for conn <- [ctx.conn, log_in(build_conn_for_host(), ctx.admin)] do
      [mine, theirs] = workflows = for name <- ["Mine", "Theirs"], do: workflow(ctx, name)
      view = open(conn)
      tick(view, :rows, workflows)
      view |> element("[data-testid=workflows-bulk-archive]") |> render_click()

      MishkaAutomation.archive_workflow!(theirs, %{reason: "First"}, opts(ctx))
      render_submit(view, "question_confirm", %{"reason" => "Again"})

      assert unmarked(render(view)) =~ "1 workflow was archived. Archived before this: Theirs."
      assert stored(ctx, theirs).archived_reason == "First"
      assert stored(ctx, mine).archived_reason == "Again"

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      render(view)
      # Live again, as it was.
      assert stored(ctx, mine).state == :active
      assert stored(ctx, theirs).state == :archived
      MishkaAutomation.archive_workflow!(stored(ctx, mine), %{reason: "Done"}, opts(ctx))
    end
  end

  for {action, said} <- [
        pause: "Nothing was changed. Paused before this: Lane 1, Lane 2.",
        archive: "Nothing was changed. Archived before this: Lane 1, Lane 2."
      ] do
    test "a bulk #{action} of workflows another tab moved while it asked offers no Undo", ctx do
      workflows = for n <- 1..2, do: workflow(ctx, "Lane #{n}")
      view = open(ctx.conn)
      tick(view, :rows, workflows)
      view |> element("[data-testid=workflows-bulk-#{unquote(action)}]") |> render_click()

      move = unquote(action)

      for workflow <- workflows,
          do: {:ok, _moved} = moved(workflow, move, %{reason: "First"}, ctx.admin)

      render_submit(view, "question_confirm", %{"reason" => "Again"})

      assert unmarked(render(view)) =~ unquote(said)
      refute has_element?(view, "[data-role=gervaz-toast-undo]")
      for workflow <- workflows, do: assert("First" in reasons(ctx, workflow))
    end
  end

  test "Archive on one workflow another tab archived says so and keeps its reason", ctx do
    workflow = workflow(ctx, "Lane 1")
    view = open(ctx.conn)
    send(view.pid, {:row_action, "archive", %{"id" => workflow.id}})
    render(view)
    MishkaAutomation.archive_workflow!(workflow, %{reason: "First"}, opts(ctx))
    render_submit(view, "question_confirm", %{"reason" => "Again"})

    assert unmarked(render(view)) =~ "It is archived already. Nothing was changed."
    refute has_element?(view, "[data-role=gervaz-toast-undo]")
    assert stored(ctx, workflow).archived_reason == "First"
  end

  defp moved(workflow, :archive, params, person),
    do: MishkaAutomation.Scope.archive(workflow, params, person)

  defp moved(workflow, action, params, person),
    do: MishkaAutomation.Scope.update(workflow, action, params, person)

  defp stored(ctx, workflow), do: MishkaAutomation.get_workflow!(workflow.id, opts(ctx))

  defp reasons(ctx, workflow),
    do: ctx |> stored(workflow) |> Map.take([:paused_reason, :archived_reason]) |> Map.values()

  test "a bulk action on workflows that all left the list since says so and empties the selection",
       ctx do
    workflow = workflow(ctx, "Lane 1")

    for conn <- [ctx.conn, log_in(build_conn_for_host(), ctx.admin)] do
      view = open(conn)
      send(view.pid, {:workflows_picked, :run_now, []})

      assert unmarked(render(view)) =~
               "None of the workflows you picked is in this list any more."

      assert_push_event(view, "gervaz:exec-js", %{target: "workflows-unpick"})
      refute has_element?(view, "[data-role=admin-question-confirm]")
      assert names(view) == [workflow.name]
    end
  end

  test "a selection whose rows are all out of the list draws no bar" do
    state = %{
      select_all?: false,
      selected_ids: MapSet.new(["a"]),
      hidden_ids: MapSet.new(["a"]),
      excluded_ids: MapSet.new(),
      shown_ids: MapSet.new(),
      total_count: 0
    }

    bar = &render_component(&1, state: &2, static: %{bulk_actions: []}, myself: nil)
    chrome = &MishkaAutomationWeb.Templates.WorkflowChrome.selection_bar/1

    refute bar.(chrome, state) =~ "workflows-selection"
    assert bar.(chrome, %{state | hidden_ids: MapSet.new()}) =~ "workflows-selection"
  end

  test "Change the budget opens the budget form of Trust and budgets with the ticked workflows",
       ctx do
    [one, two] = for n <- 1..2, do: workflow(ctx, "Lane #{n}")
    view = open(ctx.conn)

    tick(view, one)
    tick(view, two)
    view |> element("[data-testid=workflows-bulk-budget]") |> render_click()

    {path, _flash} = assert_redirect(view)
    uri = URI.parse(path)
    assert uri.path == "/admin/dashboard/automation/trust"
    query = URI.decode_query(uri.query)
    assert query["budget"] == "new"
    assert query["workflows"] |> String.split(",") |> Enum.sort() == Enum.sort([one.id, two.id])
  end

  describe "the bulk window's forms" do
    defp bulk_form(view), do: form(view, "[id^=bulk-form-] form")

    test "Lower the level asks why, then lowers each ticked workflow above the level", ctx do
      workflows = for n <- 1..2, do: workflow(ctx, "Lane #{n}")
      view = open(ctx.conn)

      Enum.each(workflows, &tick(view, &1))
      view |> element("[data-testid=workflows-bulk-lower_level]") |> render_click()
      assert unmarked(render(view)) =~ "Lower the level of 2 workflows"
      assert has_element?(view, "[data-testid=bulk-form] select[name='form[level]']")

      html = bulk_form(view) |> render_submit(%{"form" => %{"level" => "1", "reason" => " "}})
      assert unmarked(html) =~ "Please say why, in a few words."
      assert Enum.all?(Ash.read!(Workflow, opts(ctx)), &(&1.level == 2))

      ref = watch_telemetry([Index.bulk_event()])

      bulk_form(view)
      |> render_submit(%{"form" => %{"level" => "1", "reason" => "A check started to fail"}})

      # The form hands its answer to the page, which acts on it next.
      render(view)

      assert_received {[:mishka_cms, :automation_bulk], ^ref, %{picked: 2, done: 2},
                       %{kind: "lower_level"}}

      assert Enum.all?(Ash.read!(Workflow, opts(ctx)), &(&1.level == 1))
      assert unmarked(render(view)) =~ "2 workflows are at level 1 or lower now."
      refute has_element?(view, "[data-testid=bulk-form]")
    end

    test "Cancel, Escape and Back ask over a typed reason to lower the level", ctx do
      tick_and_open = fn view, workflow ->
        tick(view, workflow)
        view |> element("[data-testid=workflows-bulk-lower_level]") |> render_click()
      end

      workflow = workflow(ctx, "Lane 1")
      view = open(ctx.conn)
      tick_and_open.(view, workflow)
      refute Leaving.armed?(view)

      bulk_form(view) |> render_change(%{"form" => %{"reason" => "Too many wrong answers"}})
      view |> element("[data-testid=bulk-cancel]") |> render_click()
      assert Leaving.asks?(view)
      render_click(view, "question_cancel", %{})
      Leaving.assert_close_asks(view, Index.window_ids().bulk)

      Leaving.assert_window_held(view, Routes.overview_path(), "[data-testid=bulk-form]")
      refute has_element?(view, "[data-testid=bulk-form]")
      assert [%{level: 2}] = Ash.read!(Workflow, opts(ctx))
    end

    test "Move picks the project in a combobox of the site's projects, then moves them", ctx do
      ops = %{name: "Ops"} |> create_project!(opts(ctx)) |> twin_project!(opts(ctx))
      workflows = for n <- 1..2, do: workflow(ctx, "Lane #{n}")
      view = open(ctx.conn)

      Enum.each(workflows, &tick(view, &1))
      view |> element("[data-testid=workflows-bulk-move]") |> render_click()
      assert has_element?(view, "[data-testid=bulk-form] [role=combobox]")
      refute has_element?(view, "select[name=project_id]")

      view
      |> element("[id^=search-select-bulk-form][id$=-project_id]")
      |> render_hook("relation_search", %{"filter" => "project_id", "value" => "Op"})

      assert has_element?(view, "[id^=search-select-bulk-form][id$=-project_id]", words("Ops"))

      view
      |> element("[id^=search-select-bulk-form][id$=-project_id]")
      |> render_hook("relation_select", %{
        "filter" => "project_id",
        "id" => ops.id,
        "label" => "Ops (2)"
      })

      bulk_form(view) |> render_submit(%{})
      render(view)

      assert Workflow |> Ash.read!(opts(ctx)) |> Enum.map(& &1.project_id) == [ops.id, ops.id]
      assert unmarked(render(view)) =~ "2 workflows moved to Ops (2)."
    end

    test "Cancel closes the window and changes nothing", ctx do
      workflow = workflow(ctx, "Lane 1")
      view = open(ctx.conn)

      tick(view, workflow)
      view |> element("[data-testid=workflows-bulk-move]") |> render_click()
      view |> element("[data-testid=bulk-cancel]") |> render_click()

      refute has_element?(view, "[data-testid=bulk-form]")
      assert [%{project_id: project_id}] = Ash.read!(Workflow, opts(ctx))
      assert project_id == ctx.project.id
    end
  end

  describe "a bulk action over more workflows than a page changes at once" do
    setup do
      before = Application.get_env(:mishka_automation, :workflows, [])
      Application.put_env(:mishka_automation, :workflows, bulk_at_once: 2)
      on_exit(fn -> Application.put_env(:mishka_automation, :workflows, before) end)
    end

    defp bulk_job, do: Oban.drain_queue(queue: :automation, with_recursion: true)

    defp pause(view, workflows) do
      Enum.each(workflows, &tick(view, &1))
      view |> element("[data-testid=workflows-bulk-pause]") |> render_click()
      asked = unmarked(render(view))
      render_submit(view, "question_confirm", %{})
      asked
    end

    defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

    test "goes on in the background: its progress, what it left and why, and Undo", ctx do
      lanes = for n <- 1..3, do: workflow(ctx, "Lane #{n}")
      draft = workflow(ctx, "Only a draft", false)
      view = open(ctx.conn)

      assert pause(view, [draft | lanes]) =~
               "It is done in the background, so you can leave this page."

      assert has_element?(view, "[data-testid=bulk-work]", words("Pausing 4 workflows"))
      assert has_element?(view, "[data-testid=bulk-work]", words("0 of 4 done."))
      assert has_element?(view, "[data-testid=bulk-stop]")

      # A page opened anew shows the same work.
      again = open(ctx.conn)
      assert has_element?(again, "[data-testid=bulk-work][data-state=working]")

      bulk_job()
      render(view)
      assert has_element?(view, "[data-testid=bulk-work]", words("3 workflows are paused."))

      assert has_element?(
               view,
               "[data-testid=bulk-work]",
               words("1 workflow was left as it was.")
             )

      refute has_element?(view, "[data-testid=bulk-stop]")

      press(view, "bulk-left")
      render_async(view)
      row = view |> element("[data-testid=bulk-left-row]") |> render() |> unmarked()
      assert row =~ "Only a draft"
      assert row =~ "It is a draft, so it can&#39;t be paused."

      view
      |> element("[data-testid=bulk-left-table] form")
      |> render_change(%{"q" => "no such name"})

      render_async(view)
      assert has_element?(view, "[data-testid=bulk-left-empty]")

      press(view, "bulk-undo")
      bulk_job()
      render(view)
      assert has_element?(view, "[data-testid=bulk-work]", words("3 workflows are on."))
      refute has_element?(view, "[data-testid=bulk-undo]")

      states = Workflow |> Ash.read!(opts(ctx)) |> Enum.map(& &1.state) |> Enum.sort()
      assert states == [:active, :active, :active, :draft]

      press(view, "bulk-close")
      refute has_element?(view, "[data-testid=bulk-work]")
    end

    test "Stop leaves the rest as it was, and Go on does it", ctx do
      lanes = for n <- 1..3, do: workflow(ctx, "Lane #{n}")
      view = open(ctx.conn)
      pause(view, lanes)
      press(view, "bulk-stop")
      bulk_job()

      assert has_element?(view, "[data-testid=bulk-work][data-state=stopped]", words("Stopped."))
      assert Enum.all?(Ash.read!(Workflow, opts(ctx)), &(&1.state == :active))

      press(view, "bulk-go-on")
      assert has_element?(view, "[data-testid=bulk-work][data-state=working]")
      refute has_element?(view, "[data-testid=bulk-go-on]")
      bulk_job()
      render(view)

      assert has_element?(view, "[data-testid=bulk-work]", words("3 workflows are paused."))
      refute has_element?(view, "[data-testid=bulk-go-on]")
      assert Enum.all?(Ash.read!(Workflow, opts(ctx)), &(&1.state == :paused))
    end

    test "a master on All sites changes both sites' workflows, and sees each one's site", ctx do
      shop = create_site!(name: "shop")
      cache_site(shop)
      seller = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)
      there = %{admin: seller, site: shop}
      project = create_project!(%{name: "Shop"}, opts(there))
      theirs = workflow(Map.put(there, :project, project), "Shop lane")
      draft = workflow(Map.put(there, :project, project), "Shop draft", false)
      mine = workflow(ctx, "Lane 1")

      view = open(ctx.conn)
      pause(view, [theirs, draft, mine])
      bulk_job()
      render(view)

      assert has_element?(view, "[data-testid=bulk-work]", words("2 workflows are paused."))
      press(view, "bulk-left")
      render_async(view)
      assert has_element?(view, "[data-testid=bulk-left-row]", "Shop draft")
      assert has_element?(view, "[data-testid=bulk-left-site]", "shop")

      # A site's admin sees nothing of it.
      other = open(log_in(build_conn_for_host(), ctx.admin))
      refute has_element?(other, "[data-testid=bulk-work]")
    end
  end

  test "a question that asks why has a Cancel button that says so", ctx do
    workflow = workflow(ctx, "Lane 1")
    view = open(ctx.conn)

    for action <- ~w(pause archive) do
      send(view.pid, {:row_action, action, %{"id" => workflow.id}})

      assert view
             |> element("[data-role=admin-question] button[phx-click=question_cancel]")
             |> render() =~ "Cancel"

      view
      |> element("[data-role=admin-question] button[phx-click=question_cancel]")
      |> render_click()
    end
  end

  test "a pause the workflow refuses says the rule's sentence in the toast, never \"Validation failed\"",
       ctx do
    draft = workflow(ctx, "Never published", false)
    view = open(ctx.conn)

    view |> render_hook("do_pause", %{"id" => draft.id, "reason" => ""})

    toast = view |> element("[data-role=gervaz-toast][data-tone=error]") |> render()
    refute unmarked(toast) =~ "Validation failed"
    assert unmarked(toast) =~ "It is a draft, so it can&#39;t be paused."
  end

  test "Select all that match reaches every match, and the bulk question names them", ctx do
    for n <- 1..21, do: workflow(ctx, "Lane #{n}")
    view = open(ctx.conn)

    view |> element("[data-testid=workflows-tick-page]") |> render_click()
    view |> element("[data-testid=workflows-select-all-match]") |> render_click()

    assert has_element?(
             view,
             "[data-testid=workflows-selection-count]",
             words("All 21 that match")
           )

    view |> element("[data-testid=workflows-bulk-pause]") |> render_click()
    assert unmarked(render(view)) =~ "Pause 21 workflows?"
  end

  test "a new draft is made from the form and comes first", ctx do
    workflow(ctx, "Old one")
    view = ctx.conn |> open() |> pick_site(ctx.site) |> pick_project(ctx.project)
    assert has_element?(view, "[id^=new-workflow-form] form", "At most 60 characters.")

    view
    |> form("[id^=new-workflow-form] form")
    |> render_submit(%{"form" => %{"start_with" => "empty", "name" => "Answer late parcels"}})

    assert [%{name: "Answer late parcels", state: :draft} = made] =
             Workflow
             |> Ash.Query.filter_input(%{name: "Answer late parcels"})
             |> Ash.read!(opts(ctx))

    assert {path, flash} = assert_redirect(view)
    assert path == MishkaAutomationWeb.Routes.builder_path(made.id)
    assert flash["info"] =~ "was created as a draft."

    # The builder is a page load: the guard lets go first, so the browser asks nothing.
    assert_push_event(view, "gervaz:exec-js", %{target: "admin-leave-guard", js: js})
    assert js =~ ~s("data-armed","false")
  end

  describe "the ways into the Templates page" do
    @templates "/admin/dashboard/automation/templates"
    @picker "[id^=search-select-new-workflow-form][id$=-template]"

    defp start_empty(view) do
      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"start_with" => "empty"}})

      view
    end

    defp start_from_template(view) do
      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"start_with" => "template"}})

      view
    end

    defp offered(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#{@picker} [role=option]")
      |> Enum.map(&String.trim(LazyHTML.text(&1)))
    end

    test "From a template in the head opens the gallery", ctx do
      view = open(ctx.conn)

      {:ok, gallery, _html} =
        view
        |> element("[data-testid=workflows-from-template]", "From a template")
        |> render_click()
        |> follow_redirect(ctx.conn, @templates)

      assert has_element?(gallery, "[data-testid=templates-page]")
    end

    test "New workflow offers From a template first, picked, then Start empty, and the picker shows only for templates",
         ctx do
      view = new_window(ctx.conn)

      assert view
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("input[name='form[start_with]']")
             |> LazyHTML.attribute("value") == ["template", "empty", "describe"]

      assert has_element?(view, "input[name='form[start_with]'][value=template][checked]")
      assert has_element?(view, @picker)
      refute has_element?(view, "[data-role=automation-info]", "You get an empty canvas")

      start_empty(view)
      refute has_element?(view, @picker)
      assert has_element?(view, "[data-role=automation-info]", "You get an empty canvas")
    end

    test "?new=1, as the Templates page's buttons open it, opens New workflow on From a template",
         ctx do
      {:ok, view, _html} = live(ctx.conn, "/admin/dashboard/automation/workflows?new=1")
      render_async(view)

      assert has_element?(view, "input[name='form[start_with]'][value=template][checked]")
      assert has_element?(view, @picker)
    end

    test "?new=empty, as the Templates page's Start empty opens it, opens New workflow on Start empty",
         ctx do
      {:ok, view, _html} = live(ctx.conn, "/admin/dashboard/automation/workflows?new=empty")
      render_async(view)

      assert_push_event(view, "gervaz:exec-js", %{target: "new-workflow-window"})
      assert has_element?(view, "input[name='form[start_with]'][value=empty][checked]")
      refute has_element?(view, @picker)
    end

    test "the picker searches by name and group, and picking one opens its one-click window",
         ctx do
      view = ctx.conn |> new_window() |> start_from_template()

      view |> element(@picker) |> render_hook("relation_focus", %{"filter" => "template"})
      assert "Watch a site and tell a person" in offered(view)

      view
      |> element(@picker)
      |> render_hook("relation_search", %{"filter" => "template", "value" => "ADDRESSES"})

      assert offered(view) == ["Check a list of addresses"]

      view
      |> element(@picker)
      |> render_hook("relation_search", %{"filter" => "template", "value" => "operations"})

      assert offered(view) == ["Call a service after one approval"]

      view
      |> element(@picker)
      |> render_hook("relation_select", %{
        "filter" => "template",
        "id" => "watch_site",
        "label" => "Watch a site and tell a person"
      })

      assert_redirect(view, @templates <> "?template=watch_site&use=1")

      {:ok, gallery, _html} = live(ctx.conn, @templates <> "?template=watch_site&use=1")
      assert has_element?(gallery, "[data-testid=template-use-window]")
    end

    test "the picker reads a page at a time, so a long list is never drawn whole", ctx do
      for number <- 1..16 do
        MishkaAutomation.save_template!(
          %{
            workflow_id: workflow(ctx, "Source #{number}", false).id,
            name: "Saved #{String.pad_leading("#{number}", 2, "0")}",
            who: :site
          },
          actor: ctx.admin,
          tenant: ctx.site.id
        )
      end

      view = ctx.conn |> new_window() |> pick_site(ctx.site) |> start_from_template()
      view |> element(@picker) |> render_hook("relation_focus", %{"filter" => "template"})
      assert length(offered(view)) == 15

      view |> element(@picker) |> render_hook("relation_load_more", %{"filter" => "template"})

      usable =
        %{actor: ctx.admin, site_id: ctx.site.id}
        |> MishkaAutomation.Template.list()
        |> Enum.count(&is_nil(&1.refused))

      assert usable > 16
      assert length(offered(view)) == min(usable, 30)
    end

    test "the three newest templates sit under the search, a saved one first, and one press opens it",
         ctx do
      MishkaAutomation.save_template!(
        %{workflow_id: workflow(ctx, "Source", false).id, name: "Saved just now", who: :site},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      view = ctx.conn |> new_window() |> pick_site(ctx.site) |> start_from_template()
      cards = "input[name='form[recent_template]']"

      assert view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query(cards) |> Enum.count() ==
               3

      assert has_element?(view, "[data-testid=new-workflow-start-templates]", "The newest")
      assert has_element?(view, "[data-value^='saved.']", "Saved just now")

      assert has_element?(
               view,
               "[data-testid=new-workflow-every-template] a[href='#{@templates}']",
               "See every template"
             )

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{
        "_target" => ["form", "recent_template"],
        "form" => %{"start_with" => "template", "recent_template" => "watch_site"}
      })

      assert_redirect(view, @templates <> "?template=watch_site&use=1")
    end

    test "the site's featured templates sit under the search instead, the newest featured first, live",
         ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      {:ok, _row} = MishkaAutomation.feature_template("check_addresses", opts)
      {:ok, _row} = MishkaAutomation.feature_template("call_after_approval", opts)

      view = ctx.conn |> new_window() |> pick_site(ctx.site) |> start_from_template()
      featured = "[data-testid=new-workflow-start-templates][data-kind=featured]"
      assert has_element?(view, featured, "Featured")

      assert view
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("#{featured} input[name='form[recent_template]']")
             |> Enum.map(&LazyHTML.attribute(&1, "value"))
             |> List.flatten() == ["call_after_approval", "check_addresses"]

      assert has_element?(view, "#{featured} [data-testid=template-featured-check_addresses]")

      ref = watch_telemetry([Template.event(:featured)])
      {:ok, _row} = MishkaAutomation.unfeature_template("call_after_approval", opts)
      {:ok, _row} = MishkaAutomation.unfeature_template("check_addresses", opts)
      assert_received {[:mishka_cms, :automation_templates, :featured], ^ref, _count, _meta}

      assert has_element?(view, "[data-testid=new-workflow-start-templates][data-kind=newest]")
    end

    test "Create with From a template chosen and nothing picked makes no workflow", ctx do
      view = ctx.conn |> new_window() |> pick_site(ctx.site) |> pick_project(ctx.project)

      view
      |> form("[id^=new-workflow-form] form")
      |> render_submit(%{"form" => %{"name" => "Nothing picked", "start_with" => "template"}})

      assert render(view) =~ "Pick a template in the list"

      assert [] =
               Workflow
               |> Ash.Query.filter_input(%{name: "Nothing picked"})
               |> Ash.read!(opts(ctx))
    end
  end

  describe "the New workflow window's footer" do
    defp open_new(conn) do
      view = open(conn)
      # The button's own press, then what the window says once it is open.
      render_click(view, "new_workflow", %{})
      render_click(view, "window_opened", %{"id" => "new-workflow-window"})
      view
    end

    defp shown_tab(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[id^=new-workflow-form] [role=tab][aria-selected=true]")
      |> LazyHTML.attribute("data-step")
    end

    test "Next opens the next tab, and is gone on the last", ctx do
      view = open_new(ctx.conn)
      assert shown_tab(view) == ["start"]

      for step <- ~w(basics trigger trust people) do
        view |> element("[data-testid=new-workflow-next]") |> render_click()
        assert shown_tab(view) == [step]
      end

      refute has_element?(view, "[data-testid=new-workflow-next]")
    end

    test "Cancel closes the window at once when nothing was typed", ctx do
      view = open_new(ctx.conn)
      view |> element("[data-testid=new-workflow-cancel]") |> render_click()

      assert_push_event(view, "gervaz:exec-js", %{target: "new-workflow-window"})
      refute render(view) =~ "Discard your changes?"
    end

    test "the address ?new=1 opens the form, as One step type's Use it in a new workflow asks",
         ctx do
      {:ok, view, _html} = live(ctx.conn, "/admin/dashboard/automation/workflows?new=1")
      assert_push_event(view, "gervaz:exec-js", %{target: "new-workflow-window"})
    end

    test "Cancel asks first when the form holds changes", ctx do
      view = open_new(ctx.conn)

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"name" => "Half typed"}})

      view |> element("[data-testid=new-workflow-cancel]") |> render_click()

      refute_push_event(view, "gervaz:exec-js", %{target: "new-workflow-window"})
      assert render(view) =~ "Discard your changes?"
    end

    test "Escape asks first too, and closes at once when nothing was typed", ctx do
      view = open_new(ctx.conn)
      refute press_escape(view) =~ "Discard your changes?"
      assert_push_event(view, "gervaz:exec-js", %{target: "new-workflow-window"})

      view = open_new(ctx.conn)

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"name" => "Half typed"}})

      assert press_escape(view) =~ "Discard your changes?"
      refute_push_event(view, "gervaz:exec-js", %{target: "new-workflow-window"})
      assert has_element?(view, "[id^=new-workflow-form] input[value='Half typed']")
    end

    test "Back and a link ask over a typed form as Escape does, and Discard closes the window",
         ctx do
      view = open_new(ctx.conn)
      type_name(view, "Half typed")
      home = Routes.overview_path()

      Leaving.assert_window_held(view, home, "[id^=new-workflow-form] input[value='Half typed']")
      assert_push_event(view, "gervaz:exec-js", %{target: "new-workflow-window", js: hidden})
      assert hidden =~ "hide"
      refute has_element?(view, "[id^=new-workflow-form] input[value='Half typed']")

      view = open_new(ctx.conn)
      type_name(view, "Half typed")
      Leaving.leave(view, home)
      assert Leaving.asks?(view)
      render_submit(view, "question_confirm", %{})
      assert_redirect(view, home)
    end

    test "Back goes at once over a window with nothing typed, and once the window is closed",
         ctx do
      view = open_new(ctx.conn)
      refute Leaving.armed?(view)
      Leaving.leave(view, Routes.overview_path(), step: true)
      refute Leaving.asks?(view)
      assert_push_event(view, "pb:leave-step", %{})

      type_name(view, "Half typed")
      view |> element("[data-testid=new-workflow-cancel]") |> render_click()
      render_submit(view, "question_confirm", %{})
      refute Leaving.armed?(view)
      Leaving.leave(view, Routes.overview_path(), step: true)
      refute Leaving.asks?(view)
      assert_push_event(view, "pb:leave-step", %{})
    end

    test "Back to the same page keeps the window and what is typed, with no question", ctx do
      view = open_new(ctx.conn)
      type_name(view, "Half typed")
      Leaving.leave(view, @path <> "?scope=archived", step: true, patch: true)
      refute Leaving.asks?(view)
      assert_push_event(view, "pb:leave-step", %{})
      assert has_element?(view, "[id^=new-workflow-form] input[value='Half typed']")

      Leaving.leave(view, @path <> "?new=1", step: true, patch: true)
      assert Leaving.asks?(view)
    end

    test "a second Back over the open question closes the window with it", ctx do
      view = open_new(ctx.conn)
      type_name(view, "Half typed")
      Leaving.leave(view, @path <> "?new=1", step: true, patch: true)
      assert Leaving.asks?(view)
      render_patch(view, @path <> "?new=1")
      refute Leaving.asks?(view)
      refute Leaving.armed?(view)
    end

    defp type_name(view, name) do
      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"name" => name}})
    end

    test "Create the draft saves the form from any tab", ctx do
      view = ctx.conn |> open_new() |> pick_site(ctx.site) |> pick_project(ctx.project)

      for _step <- 1..4, do: view |> element("[data-testid=new-workflow-next]") |> render_click()
      assert shown_tab(view) == ["people"]

      form_id =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[id^=new-workflow-form] form")
        |> LazyHTML.attribute("id")

      assert has_element?(view, "[data-testid=new-workflow-create][form='#{hd(form_id)}']")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_submit(%{"form" => %{"start_with" => "empty", "name" => "From the last tab"}})

      assert [%{state: :draft}] =
               Workflow
               |> Ash.Query.filter_input(%{name: "From the last tab"})
               |> Ash.read!(opts(ctx))
    end
  end

  describe "Try it in the sandbox first and Tell the owner" do
    defp create_from_form(ctx, name, answers) do
      view = ctx.conn |> open_new() |> pick_site(ctx.site) |> pick_project(ctx.project)

      view
      |> form("[id^=new-workflow-form] form")
      |> render_submit(%{
        "form" => Map.merge(%{"start_with" => "empty", "name" => name}, answers)
      })

      [workflow] =
        Workflow
        |> Ash.Query.filter_input(%{name: name})
        |> Ash.Query.load(MishkaAutomation.Workflow.ToDo.loads())
        |> Ash.read!(opts(ctx))

      {view, workflow}
    end

    test "the form asks both, the sandbox on and the owner told in the admin", ctx do
      view = ctx.conn |> open_new() |> pick_site(ctx.site) |> pick_project(ctx.project)
      html = render(view)

      assert html =~ "Try it in the sandbox first"
      assert html =~ "Tell the owner"
      assert html =~ "In the admin and by email"
    end

    test "kept on, the draft's to-do asks for a sandbox try", ctx do
      {_view, workflow} = create_from_form(ctx, "Kept on", %{"tell_owner" => "email"})

      assert workflow.tell_owner == :email
      assert MishkaAutomation.Workflow.ToDo.sandbox_first?(workflow.draft)
      assert "sandbox" in Enum.map(MishkaAutomation.Workflow.ToDo.items(workflow), & &1.key)
    end

    test "turned off, the to-do leaves the sandbox try out", ctx do
      {_view, workflow} = create_from_form(ctx, "Turned off", %{"sandbox_first" => "false"})

      assert workflow.tell_owner == :admin
      refute MishkaAutomation.Workflow.ToDo.sandbox_first?(workflow.draft)
      refute "sandbox" in Enum.map(MishkaAutomation.Workflow.ToDo.items(workflow), & &1.key)
    end
  end

  test "Run now opens its form and starts a run", ctx do
    live = workflow(ctx, "Digest")
    view = open(ctx.conn)

    view |> element("[data-testid=workflow-row] button[title='Run now']") |> render_click()
    assert has_element?(view, "[data-testid=run-note]", "Level")

    view
    |> form("[id^=run-form] form")
    |> render_submit(%{"form" => %{"reason" => "Try it"}})

    assert [%{reason: "Try it"} = run] = MishkaAutomation.list_runs!(opts(ctx))
    assert run.workflow_id == live.id
    assert render(view) =~ "started."
  end

  describe "the Run now window" do
    defp open_run(ctx) do
      workflow(ctx, "Digest")
      view = open(ctx.conn)
      press_run(view)
    end

    defp press_run(view) do
      view |> element("[data-testid=workflow-row] button[title='Run now']") |> render_click()
      assert_push_event(view, "gervaz:exec-js", %{target: "run-window"})
      render_click(view, "window_opened", %{"id" => "run-window"})
      view
    end

    test "its footer bar starts the run, and its body holds no button row", ctx do
      view = open_run(ctx)

      refute has_element?(view, "[id^=run-form] [data-role=gervaz-form-submit]")

      form_id =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[id^=run-form] form")
        |> LazyHTML.attribute("id")

      assert has_element?(view, "[data-testid=run-start][form='#{hd(form_id)}']")

      view
      |> form("[id^=run-form] form")
      |> render_submit(%{"form" => %{"input" => %{"input" => "hello"}, "sandbox" => "true"}})

      assert [%{input: %{"input" => "hello"}, sandbox: true}] =
               MishkaAutomation.list_runs!(opts(ctx))
    end

    test "the list a For each goes through is a row, and only a list is taken for it", ctx do
      each = %{
        "key" => "rows",
        "name" => "Rows",
        "mode" => "for_each",
        "rules" => %{"items" => "input.rows"}
      }

      say = %{"id" => "say", "group" => "rows", "type" => "flow.log", "name" => "Say"}

      draft = %{
        "meta" => %{"name" => "Clean rows"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [each],
        "steps" => [Map.put(say, "settings", %{"level" => "info", "message" => "{{item}}"})]
      }

      published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      view = ctx.conn |> open() |> press_run()
      assert has_element?(view, "[data-role=automation-run-input] label", "rows")

      send_rows = fn rows ->
        view
        |> form("[id^=run-form] form")
        |> render_submit(%{"form" => %{"input" => %{"rows" => rows}}})
      end

      assert unmarked(send_rows.("a, b")) =~ "Write it as JSON, such as"
      assert [] = MishkaAutomation.list_runs!(opts(ctx))

      _html = send_rows.(~s(["a", "b"]))
      assert [%{input: %{"rows" => ["a", "b"]}}] = MishkaAutomation.list_runs!(opts(ctx))
    end

    test "each name of the input is a row that labels its value, and a blank value is left out",
         ctx do
      view = open_run(ctx)

      assert has_element?(view, "[data-role=automation-run-input] label", "input")

      assert has_element?(
               view,
               "[data-role=automation-run-input] input[name='form[input][input]']"
             )

      view
      |> form("[id^=run-form] form")
      |> render_submit(%{"form" => %{"input" => %{"input" => " "}}})

      assert [%{input: input}] = MishkaAutomation.list_runs!(opts(ctx))
      assert input == %{}
    end

    test "a name of the input with a default shows the default as its box's placeholder", ctx do
      draft =
        @draft
        |> Map.put("meta", %{"name" => "Digest"})
        |> Map.put("inputs", %{
          "fields" => [
            %{"name" => "topic", "type" => "string", "label" => "Topic", "default" => "news"},
            %{"name" => "count", "type" => "integer", "label" => "Count", "default" => 3},
            %{"name" => "note", "type" => "string", "label" => "Note"}
          ]
        })

      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

      view = ctx.conn |> open() |> press_run()
      row = "[data-role=automation-run-input] input"

      assert has_element?(view, "#{row}[name='form[input][topic]'][placeholder='news']")
      assert has_element?(view, "#{row}[name='form[input][count]'][placeholder='3']")
      assert has_element?(view, "#{row}[name='form[input][note]'][placeholder='value']")
    end

    test "with no input shape, the rows are the names its steps read under input", ctx do
      step = fn id, settings ->
        %{
          "id" => id,
          "group" => "main",
          "type" => "condition",
          "name" => id,
          "settings" => settings
        }
      end

      draft = %{
        "meta" => %{"name" => "Tidy up"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          step.("named", %{"rules" => [%{"path" => "input.library", "op" => "not_empty"}]}),
          step.("old", %{
            "rules" => [
              %{"path" => "input.library.version", "op" => "not_empty"},
              %{"path" => "input.days", "op" => "not_empty"},
              %{"path" => "trigger.type", "op" => "not_empty"}
            ]
          })
        ]
      }

      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

      view = ctx.conn |> open() |> press_run()

      names =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-role=automation-run-input] [data-key]")
        |> LazyHTML.attribute("data-key")

      assert names == ["library", "days"]
    end

    test "a value the workflow's input refuses is said under its own row", ctx do
      draft =
        @draft
        |> Map.put("meta", %{"name" => "Digest"})
        |> Map.put("inputs", %{
          "fields" => [
            %{"name" => "topic", "type" => "string", "label" => "Topic", "required" => true},
            %{"name" => "count", "type" => "integer", "label" => "Count"}
          ]
        })

      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

      view = ctx.conn |> open() |> press_run()

      view
      |> form("[id^=run-form] form")
      |> render_submit(%{"form" => %{"input" => %{"topic" => " ", "count" => "many"}}})

      assert MishkaAutomation.list_runs!(opts(ctx)) == []

      doc = view |> render() |> LazyHTML.from_fragment()

      under = fn name ->
        doc
        |> LazyHTML.query(~s|[data-role=automation-run-input] [data-key="#{name}"] p|)
        |> Enum.map(&String.trim(LazyHTML.text(&1)))
      end

      assert [topic] = under.("topic")
      assert unmarked(topic) =~ "Topic"
      assert under.("count") == ["Count must be a whole number."]
    end

    test "a live version that no longer builds is said in the window, and starts nothing", ctx do
      ctx |> workflow("Digest") |> MishkaAutomation.Test.StaleVersion.make!()
      view = ctx.conn |> open() |> press_run()

      ExUnit.CaptureLog.capture_log(fn ->
        view |> form("[id^=run-form] form") |> render_submit()
      end)

      assert has_element?(
               view,
               "#run-window [role=alert]",
               MishkaAutomation.Test.StaleVersion.refusal()
             )

      assert MishkaAutomation.list_runs!(opts(ctx)) == []
    end

    test "Cancel closes it at once, and asks first once something was typed", ctx do
      view = open_run(ctx)
      view |> element("[data-testid=run-cancel]") |> render_click()
      assert_push_event(view, "gervaz:exec-js", %{target: "run-window", js: js})
      assert js =~ "#run-window-panel"
      refute render(view) =~ "Discard your changes?"

      press_run(view)

      view
      |> form("[id^=run-form] form")
      |> render_change(%{"form" => %{"reason" => "Half typed"}})

      view |> element("[data-testid=run-cancel]") |> render_click()
      refute_push_event(view, "gervaz:exec-js", %{target: "run-window"})
      assert render(view) =~ "Discard your changes?"
    end
  end

  describe "the New workflow window's tabs" do
    defp go_to(view, step) do
      view
      |> element("[id^=new-workflow-form] [role=tab][data-step=#{step}]")
      |> render_click()

      view
    end

    defp new_window(conn) do
      view = open(conn)
      # The button's own press, then what the window says once it is open.
      render_click(view, "new_workflow", %{})
      render_click(view, "window_opened", %{"id" => "new-workflow-window"})
      view
    end

    test "starting empty and starting by hand each explain themselves in an info box", ctx do
      view = new_window(ctx.conn)
      refute has_element?(view, "[data-role=automation-info]", "You get an empty canvas")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"start_with" => "empty"}})

      assert has_element?(view, "[data-role=automation-info]", "You get an empty canvas")

      go_to(view, "trigger")
      assert has_element?(view, "[data-role=automation-info]", "presses Run now")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"trigger_type" => "schedule"}})

      refute has_element?(view, "[data-role=automation-info]", "presses Run now")
    end

    test "What starts it offers the installed trigger types only, never a chat no plugin adds",
         ctx do
      view = ctx.conn |> new_window() |> go_to("trigger")

      offered =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[id^=new-workflow-form] input[name='form[trigger_type]']")
        |> Enum.flat_map(&LazyHTML.attribute(&1, "value"))

      assert Enum.sort(offered) ==
               :trigger_types
               |> MishkaAutomation.Plugins.infos()
               |> Enum.map(& &1.key)
               |> Enum.sort()

      refute "chat" in offered
    end

    test "a picked CMS event names the fields it hands the run, as the Triggers tab does", ctx do
      view = ctx.conn |> new_window() |> pick_site(ctx.site) |> go_to("trigger")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"trigger_type" => "event"}})

      refute has_element?(view, "[data-role=automation-info]", "This event hands the run")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{
        "form" => %{"trigger_type" => "event", "event" => "cms_core:media:any_create"}
      })

      assert has_element?(view, "[data-role=automation-info]", "This event hands the run")
      assert has_element?(view, "[data-role=automation-info]", "name")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"trigger_type" => "manual"}})

      refute has_element?(view, "[data-role=automation-info]", "This event hands the run")
    end

    test "a signal's name starts empty with an example to follow, so what is typed is all it holds",
         ctx do
      view =
        ctx.conn
        |> new_window()
        |> pick_site(ctx.site)
        |> pick_project(ctx.project)
        |> go_to("trigger")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_change(%{"form" => %{"trigger_type" => "signal"}})

      assert has_element?(view, "input[name='form[signal]'][placeholder='issue.labeled']")
      refute has_element?(view, "input[name='form[signal]'][value]")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_submit(%{
        "form" => %{
          "start_with" => "empty",
          "name" => "On deploy",
          "trigger_type" => "signal",
          "signal" => "deploy.done"
        }
      })

      assert [%{draft: %{"triggers" => [%{"settings" => %{"name" => "deploy.done"}}]}}] =
               Workflow
               |> Ash.Query.filter_input(%{name: "On deploy"})
               |> Ash.read!(opts(ctx))
    end

    test "a schedule asks its day and its time, says its next starts and keeps the line of them",
         ctx do
      view =
        ctx.conn
        |> new_window()
        |> pick_site(ctx.site)
        |> pick_project(ctx.project)
        |> go_to("trigger")

      typed = fn values ->
        view
        |> form("[id^=new-workflow-form] form")
        |> render_change(%{"form" => Map.put(values, "trigger_type", "schedule")})
      end

      refute has_element?(view, "[data-role=automation-info]", "Next starts")
      typed.(%{})
      assert has_element?(view, "[data-role=automation-info]", "2:00")
      refute has_element?(view, "select[name='form[weekday]']")

      typed.(%{"how_often" => "week"})
      assert has_element?(view, "select[name='form[weekday]']")

      typed.(%{"how_often" => "hour"})
      refute has_element?(view, "select[name='form[weekday]']")
      assert has_element?(view, "[data-role=automation-info]", "Next starts")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_submit(%{
        "form" => %{
          "start_with" => "empty",
          "name" => "Friday report",
          "trigger_type" => "schedule",
          "how_often" => "week",
          "weekday" => "5",
          "at" => "09:30"
        }
      })

      assert [%{draft: %{"triggers" => [%{"settings" => %{"cron" => "30 9 * * 5"}}]}}] =
               Workflow
               |> Ash.Query.filter_input(%{name: "Friday report"})
               |> Ash.read!(opts(ctx))
    end

    test "levels 3 and 4 are shown but closed, and level 2 can be picked", ctx do
      view =
        ctx.conn
        |> new_window()
        |> pick_site(ctx.site)
        |> pick_project(ctx.project)
        |> go_to("trust")

      for level <- ~w(3 4),
          do: assert(has_element?(view, "input[name='form[level]'][value='#{level}'][disabled]"))

      refute has_element?(view, "input[name='form[level]'][value='2'][disabled]")

      view
      |> form("[id^=new-workflow-form] form")
      |> render_submit(%{
        "form" => %{"start_with" => "empty", "name" => "Level two", "level" => "2"}
      })

      assert [%{level: 2}] =
               Workflow
               |> Ash.Query.filter_input(%{name: "Level two"})
               |> Ash.read!(opts(ctx))
    end

    test "the window's body keeps one height on every tab, so its footer stays put", ctx do
      view = new_window(ctx.conn)

      for step <- ~w(start basics trigger trust people) do
        go_to(view, step)

        [body_class] =
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("#new-workflow-window [class*='sm:h-[min(460px']")
          |> LazyHTML.attribute("class")

        classes = String.split(body_class)
        assert "sm:flex-none" in classes, "a growing flex body would ignore its height"
      end
    end

    test "who owns it and who answers its cards search the site's people, many answerers at once",
         ctx do
      mate =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id,
          email: "mate.one@site.test"
        )

      buyer = create_user!(site_id: ctx.site.id, email: "mate.buyer@site.test")
      elsewhere = create_site!(name: "elsewhere")
      stranger = create_user!(site_id: elsewhere.id, email: "mate.two@elsewhere.test")

      view =
        ctx.admin |> then(&log_in(build_conn_for_host(), &1)) |> new_window() |> go_to("people")

      assert has_element?(
               view,
               "#new-workflow-form-0-field-answered_by",
               MishkaAutomation.People.display(ctx.admin.email)
             )

      view
      |> element("[id^=multi-select-new-workflow-form][id$=-answered_by]")
      |> render_hook("relation_search", %{"filter" => "answered_by", "value" => "mate"})

      assert has_element?(
               view,
               "#new-workflow-form-0-field-answered_by",
               MishkaAutomation.People.display(mate.email)
             )

      for left_out <- [stranger, buyer] do
        refute has_element?(
                 view,
                 "#new-workflow-form-0-field-answered_by",
                 MishkaAutomation.People.display(left_out.email)
               )
      end
    end

    test "a master in one site reads the owner by name, and finds that site's people and the masters",
         ctx do
      boss =
        MishkaCmsCore.Accounts.User
        |> Ash.Query.filter_input(%{email: "boss@example.com"})
        |> Ash.read_one!(authorize?: false)

      :ok = MishkaCmsCore.Accounts.AdminSite.keep(boss, ctx.site.id)
      chief = create_user!(email: "chief@example.com")
      mate = create_user!(site_id: ctx.site.id, email: "mate.one@site.test")

      stranger =
        create_user!(site_id: create_site!(name: "elsewhere").id, email: "mate.two@else.test")

      view = ctx.conn |> new_window() |> go_to("people")
      owner = "#new-workflow-form-0-field-owner_id"

      assert has_element?(view, owner <> " input[name=owner_id][value='#{boss.id}']")

      assert has_element?(
               view,
               owner <> " input[name=_search_owner_id][value='Boss - boss@example.com - master']"
             )

      for {typed, found} <- [{"mate", mate}, {"chief", chief}] do
        view
        |> element("[id^=search-select-new-workflow-form][id$=-owner_id]")
        |> render_hook("relation_search", %{"filter" => "owner_id", "value" => typed})

        assert has_element?(view, owner, MishkaAutomation.People.display(found.email))
        refute has_element?(view, owner, MishkaAutomation.People.display(stranger.email))
      end
    end
  end

  test "the Board shows its columns with live counts, each as tall as its own cards", ctx do
    for n <- 1..5, do: workflow(ctx, "Draft #{n}", false)
    workflow(ctx, "Live")
    view = open(ctx.conn, @path <> "?view=board")

    assert has_element?(view, "[data-testid=board-column-paused]", words("5"))
    assert has_element?(view, "[data-testid=board-column-healthy]", words("1"))
    assert Enum.count(names_on_board(view), &String.starts_with?(&1, "Draft")) == 4

    refute has_element?(view, "[data-testid=board-more-healthy]")
    assert has_element?(view, "[data-testid=board-more-paused]", words("1 more"))
    assert has_element?(view, "[data-testid=board-foot-failing]", words("None"))

    # Each card and each column's foot is a cell of its own column, on the column's grey.
    doc = view |> render() |> LazyHTML.from_fragment()

    for cell <- LazyHTML.query(doc, "[data-testid=board-cell][data-column=paused]"),
        do: assert(unmarked(cell |> LazyHTML.attribute("class") |> hd()) =~ "col-start-5")

    [foot] =
      doc |> LazyHTML.query("[data-testid=board-foot-paused]") |> LazyHTML.attribute("class")

    assert unmarked(foot) =~ "col-start-5"
    assert unmarked(foot) =~ "self-start"
  end

  test "<n> more adds the column's next cards under its own, keeps the Board, until none is left",
       ctx do
    for n <- 1..27, do: workflow(ctx, "Draft #{n}", false)
    workflow(ctx, "Live")
    view = open(ctx.conn, @path <> "?view=board")

    assert drafts_on_board(view) == 4
    assert has_element?(view, "[data-testid=board-more-paused]", words("23 more"))

    more(view, :paused)

    assert drafts_on_board(view) == 24
    assert has_element?(view, "[data-testid=workflows-board]")
    assert has_element?(view, "[data-testid=board-more-paused]", words("3 more"))
    assert names_on_board(view) |> MapSet.new() |> MapSet.size() == 25
    assert "Live" in names_on_board(view)

    more(view, :paused)

    assert drafts_on_board(view) == 27
    refute has_element?(view, "[data-testid=board-more-paused]")
    assert has_element?(view, "[data-testid=board-column-paused]", words("27"))
    assert has_element?(view, "[data-testid=workflows-board]")
  end

  test "a card <n> more added stays on the Board when its workflow changes", ctx do
    drafts = for n <- 1..6, do: workflow(ctx, "Draft #{n}", false)
    view = open(ctx.conn, @path <> "?view=board")
    more(view, :paused)
    assert drafts_on_board(view) == 6

    # The oldest draft is not among the newest four the first read drew: <n> more added it.
    drafts
    |> hd()
    |> MishkaAutomation.update_workflow_settings!(%{name: "Draft 1, renamed"}, opts(ctx))

    render_async(view)

    assert drafts_on_board(view) == 6
    assert has_element?(view, "[data-testid=board-cell][data-column=paused]", "Draft 1, renamed")
  end

  test "a filter, a search, a state chip and Clear keep the Board", ctx do
    for n <- 1..2, do: workflow(ctx, "Digest #{n}")
    workflow(ctx, "Idea", false)
    view = open(ctx.conn, @path <> "?view=board")

    view |> filter_form() |> render_change(%{"q" => "Digest"})
    assert_patch(view, @path <> "?q=Digest&view=board")
    render_async(view)
    assert has_element?(view, "[data-testid=workflows-board]")
    assert Enum.sort(names_on_board(view)) == ["Digest 1", "Digest 2"]

    view |> element("[data-testid=workflows-chip-healthy]") |> render_click()
    assert_patch(view, @path <> "?q=Digest&state=healthy&view=board")
    render_async(view)
    assert has_element?(view, "[data-testid=workflows-board]")
    assert has_element?(view, "[data-testid=board-column-healthy]", "2")
    assert has_element?(view, "[data-testid=board-column-paused]", "0")

    view |> element("[data-testid=workflows-clear]") |> render_click()
    assert_patch(view, @path <> "?view=board")
    render_async(view)
    assert has_element?(view, "[data-testid=workflows-board]")
    assert Enum.sort(names_on_board(view)) == ["Digest 1", "Digest 2", "Idea"]
  end

  test "Lanes and Board switch through the table's own switcher, and the address keeps the view",
       ctx do
    workflow(ctx, "Digest")
    view = open(ctx.conn)
    assert has_element?(view, "[data-testid=workflows-lanes]")

    view
    |> element("[data-testid=workflows-view] button[phx-click=switch_template]", "Board")
    |> render_click()

    assert_patch(view, @path <> "?view=board")
    render_async(view)
    assert has_element?(view, "[data-testid=workflows-board]")
    assert names_on_board(view) == ["Digest"]

    assert open(ctx.conn, @path <> "?view=board") |> has_element?("[data-testid=workflows-board]")

    view
    |> element("[data-testid=workflows-view] button[phx-click=switch_template]", "Lanes")
    |> render_click()

    assert_patch(view, @path <> "?view=lanes")
    render_async(view)
    assert has_element?(view, "[data-testid=workflows-lanes]")
  end

  test "a site's admin sees only their site's cards on the Board, and <n> more reads only those",
       ctx do
    for n <- 1..6, do: workflow(ctx, "Mine #{n}", false)
    other = create_site!(name: "shop")

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    project = create_project!(%{name: "Ops"}, actor: other_admin, tenant: other.id)

    for n <- 1..6,
        do:
          create_workflow!(%{project_id: project.id, name: "Theirs #{n}"},
            actor: other_admin,
            tenant: other.id
          )

    view = open(log_in(build_conn_for_host(), ctx.admin), @path <> "?view=board")
    assert has_element?(view, "[data-testid=board-column-paused]", words("6"))
    assert has_element?(view, "[data-testid=board-more-paused]", words("2 more"))

    more(view, :paused)

    names = names_on_board(view)
    assert length(names) == 6
    assert Enum.all?(names, &String.starts_with?(&1, "Mine"))
    refute has_element?(view, "[data-testid=board-more-paused]")
  end

  test "the Board's head, columns, <n> more and chips count only what the search finds", ctx do
    for n <- 1..6, do: workflow(ctx, "Weekly digest #{n}")
    for n <- 1..2, do: workflow(ctx, "E2E memory #{n}")
    workflow(ctx, "E2E memory draft", false)

    view = open(ctx.conn, @path <> "?view=board")
    assert has_element?(view, "[data-testid=board-column-healthy]", words("8"))
    assert has_element?(view, "[data-testid=board-more-healthy]", words("4 more"))

    view = open(ctx.conn, @path <> "?view=board&q=E2E+memory")

    assert names_on_board(view) |> Enum.sort() ==
             ["E2E memory 1", "E2E memory 2", "E2E memory draft"]

    assert has_element?(view, "[data-testid=workflows-result]", words("3 workflows"))
    assert has_element?(view, "[data-testid=board-column-healthy]", words("2"))
    assert has_element?(view, "[data-testid=board-column-paused]", words("1"))
    refute has_element?(view, "[data-testid=board-more-healthy]")
    assert has_element?(view, "[data-testid=workflows-chip-healthy]", words("2"))
    assert has_element?(view, "[data-testid=workflows-chip-draft]", words("1"))
  end

  test "on a phone the Board is one list of cards with their state, under chips that scroll",
       ctx do
    for n <- 1..5, do: workflow(ctx, "Draft #{n}", false)
    workflow(ctx, "Live")
    view = open(ctx.conn, @path <> "?view=board")
    html = render(view)
    doc = LazyHTML.from_fragment(html)

    [cards] = doc |> LazyHTML.query("[id$=-cards]") |> LazyHTML.attribute("class")
    assert unmarked(cards) =~ "max-[640px]:grid-cols-1"

    assert has_element?(view, "[data-testid=board-card-state]", words("Not run yet"))
    assert has_element?(view, "[data-testid=board-card-state]", words("Draft"))

    assert has_element?(
             view,
             "[data-testid=board-more-phone-paused]",
             words("1 more: Paused and drafts")
           )

    [chips] =
      doc |> LazyHTML.query("[data-testid=workflows-chips]") |> LazyHTML.attribute("class")

    assert unmarked(chips) =~ "max-[640px]:overflow-x-auto"

    assert has_element?(
             view,
             "[data-testid=workflows-chips] [data-testid=workflows-chip-failing]"
           )
  end

  test "a count that is not read yet is drawn as loading, never as 0" do
    drawn = fn view, read ->
      state =
        Map.merge(
          %{
            archive_status: :active,
            filter_values: %{},
            sort_fields: [inserted_at: :desc],
            template: nil,
            total_count: nil
          },
          read
        )

      static = %{switchable_templates: [], ui_adapter: UIAdapter}

      render_component(&WorkflowChrome.view_row/1,
        state: state,
        static: static,
        myself: nil,
        view: view
      )
    end

    said = &(&1 |> LazyHTML.from_fragment() |> LazyHTML.text() |> unmarked())

    for view <- [:lanes, :board] do
      loading = drawn.(view, %{filter_counts: %{}})
      refute said.(loading) =~ ~r/\d|Nothing to show/
      assert loading =~ "count-loading"
    end

    counts = %{state: %{"healthy" => 3, "archived" => 2}}
    read = drawn.(:board, %{filter_counts: counts, total_count: 3})
    refute read =~ "count-loading"
    assert said.(read) =~ ~r/Archived\s+2\s+Healthy\s+3\s+Failing\s+0/
    assert said.(read) =~ "3 workflows"
  end

  test "an archived workflow is kept apart with its reason, and Restore brings it back paused",
       ctx do
    archived = workflow(ctx, "Old import")
    MishkaAutomation.archive_workflow!(archived, %{reason: "Replaced"}, opts(ctx))
    workflow(ctx, "Still here")

    view = open(ctx.conn)
    assert names(view) == ["Still here"]
    assert has_element?(view, "[data-testid=workflows-scope-archived]", "1")

    view = open(ctx.conn, @path <> "?scope=archived")
    assert has_element?(view, "[data-testid=archived-row]", "Replaced")

    view |> element("[data-testid=workflow-restore]") |> render_click()
    assert MishkaAutomation.get_workflow!(archived.id, opts(ctx)).state == :paused
    assert render(view) =~ "is back in the list, paused."
  end

  test "Restore brings a draft that was never published back as a draft, and says so", ctx do
    idea = workflow(ctx, "Idea", false)
    MishkaAutomation.archive_workflow!(idea, %{reason: "Not now"}, opts(ctx))

    view = open(ctx.conn, @path <> "?scope=archived")
    view |> element("[data-testid=workflow-restore]") |> render_click()

    assert MishkaAutomation.get_workflow!(idea.id, opts(ctx)).state == :draft
    html = render(view)
    assert html =~ "is back in the list, as a draft."
    refute html =~ "paused."
  end

  # Archived `days_ago` days ago, with `runs` sandbox runs.
  defp archived!(ctx, name, runs, days_ago \\ 0) do
    workflow = workflow(ctx, name)

    for _run <- List.duplicate(nil, runs),
        do: start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))

    archived = MishkaAutomation.archive_workflow!(workflow, %{reason: "Old"}, opts(ctx))

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_workflows SET archived_at = $1 WHERE id = $2",
      [DateTime.add(DateTime.utc_now(), -days_ago, :day), Ecto.UUID.dump!(archived.id)]
    )

    MishkaAutomation.get_workflow!(archived.id, opts(ctx))
  end

  defp delete_button(view, workflow),
    do: element(view, "[data-testid=workflow-delete][phx-value-id='#{workflow.id}']")

  defp runs_of(workflow) do
    MishkaAutomation.Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
  end

  defp confirm_delete(view, name) do
    render_change(view, "question_typed", %{"answer" => name})
    render_submit(view, "question_confirm", %{})
  end

  describe "Delete on an archived row" do
    test "a site user deletes one that never ran, and waits on one with runs, told why",
         ctx do
      never = archived!(ctx, "Never ran", 0)
      waits = archived!(ctx, "Ran twice", 2, 3)
      until = waits.archived_at |> DateTime.add(90, :day) |> Localized.date(:MMMd)
      reason = "It has 2 runs. It can be deleted on #{until}."
      editor = create_user_with_permissions!([@area], site_id: ctx.site.id)

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: editor.id, role: :publisher},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      admin_view = open(log_in(build_conn_for_host(), ctx.admin), @path <> "?scope=archived")

      assert has_element?(
               admin_view,
               "[data-testid=workflow-delete][phx-value-id='#{waits.id}'][data-may=now]"
             )

      assert has_element?(
               admin_view,
               "[data-testid=archived-sub]",
               words("you can delete it at once")
             )

      {:error, {:live_redirect, %{to: to}}} =
        admin_view
        |> element("[data-testid=archived-name][href$='#{waits.id}']", "Ran twice")
        |> render_click()

      assert unmarked(to) == "/admin/dashboard/automation/workflows/#{waits.id}"
      {:ok, page, _html} = live(log_in(build_conn_for_host(), ctx.admin), to)
      assert unmarked(render(page)) =~ "Ran twice"

      view = open(log_in(build_conn_for_host(), editor), @path <> "?scope=archived")
      assert has_element?(view, "[data-testid=archived-sub]", words("deleted 90 days later"))

      assert has_element?(
               view,
               "[data-testid=workflow-delete][phx-value-id='#{never.id}'][data-may=now]"
             )

      assert has_element?(
               view,
               "[data-testid=workflow-delete][phx-value-id='#{waits.id}'][data-may=later][aria-disabled=true][title='#{reason}']"
             )

      delete_button(view, waits) |> render_click()
      assert unmarked(render(view)) =~ reason
      refute unmarked(render(view)) =~ "Type the name of the workflow to confirm"

      render_click(view, "do_delete", %{"id" => waits.id})
      assert {:ok, _kept} = MishkaAutomation.get_workflow(waits.id, opts(ctx))
      assert length(runs_of(waits)) == 2

      delete_button(view, never) |> render_click()
      assert unmarked(render(view)) =~ "Delete &quot;Never ran&quot; for good?"
      confirm_delete(view, "Never ran")

      assert {:error, _gone} = MishkaAutomation.get_workflow(never.id, opts(ctx))
      assert unmarked(render(view)) =~ "&quot;Never ran&quot; was deleted."
      refute has_element?(view, "[data-testid=workflow-delete][phx-value-id='#{never.id}']")
    end

    test "a master deletes one inside the wait at once, with its runs, and every list follows",
         ctx do
      waits = archived!(ctx, "Ran twice", 2, 3)
      path = @path <> "?scope=archived"

      view = open(ctx.conn, path)
      other_tab = open(ctx.conn, path)
      admin_view = open(log_in(build_conn_for_host(), ctx.admin), path)

      assert has_element?(view, "[data-testid=archived-sub]", "you can delete it at once")

      assert has_element?(
               view,
               "[data-testid=workflow-delete][phx-value-id='#{waits.id}'][data-may=now]"
             )

      delete_button(view, waits) |> render_click()
      assert render(view) =~ "Its 2 runs are deleted with it"
      assert render(view) =~ "This cannot be taken back."
      confirm_delete(view, "Ran twice")

      assert {:error, _gone} = MishkaAutomation.get_workflow(waits.id, opts(ctx))
      assert runs_of(waits) == []

      for seen <- [view, other_tab, admin_view] do
        refute has_element?(seen, "[data-testid=workflow-delete][phx-value-id='#{waits.id}']")
      end
    end
  end

  defp more(view, column) do
    view |> element("[data-testid=board-more-#{column}]") |> render_click()
    render_async(view)
  end

  defp drafts_on_board(view),
    do: Enum.count(names_on_board(view), &String.starts_with?(&1, "Draft"))

  defp names_on_board(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=board-card-name]")
    |> Enum.map(&String.trim(LazyHTML.text(&1)))
  end
end
