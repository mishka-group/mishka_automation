# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ProjectsPageTest do
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Leaving, only: [asks?: 1, assert_close_asks: 2]
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  import ExUnit.CaptureLog

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{Project, ProjectMember}
  alias MishkaAutomation.Test.Knowledge

  @path "/admin/dashboard/automation/projects"

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    conn = log_in(build_conn_for_host(), admin)
    %{admin: admin, project: project, admin_conn: conn}
  end

  defp open(conn) do
    {:ok, view, _html} = live(conn, @path)
    render_async(view)
    view
  end

  defp names(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=project-name] .truncate.font-bold")
    |> Enum.map(&String.trim(LazyHTML.text(&1)))
  end

  defp texts(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp words_of(view, selector),
    do:
      view
      |> element(selector)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.trim()

  defp rows(view) do
    [names(view), texts(view, "project-workflows"), texts(view, "project-people")]
    |> Enum.zip()
    |> Map.new(fn {name, workflows, people} -> {name, {workflows, people}} end)
  end

  defp row_action(view, event, project) do
    send(view.pid, {:row_action, event, %{"id" => project.id}})
    render_async(view)
    view
  end

  # A table renamed inside the test's transaction: every read of it fails until it is named back,
  # and the rollback at the end of the test undoes both.
  defp rename!(from, to),
    do: Ecto.Adapters.SQL.query!(MishkaAutomation.Repo, "ALTER TABLE #{from} RENAME TO #{to}")

  test "two projects of one name are told apart in every list, and so are their memories", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    twin = twin_project!(ctx.project, opts)

    assert ctx.admin_conn |> open() |> names() |> Enum.sort() == ["Content", "Content (2)"]

    create_workflow!(%{project_id: twin.id, name: "Tidy", draft: %{}}, opts)
    {:ok, workflows, _html} = live(ctx.admin_conn, "/admin/dashboard/automation/workflows")
    assert render_async(workflows) =~ "Content (2)"

    {:ok, knowledge, _html} = live(ctx.admin_conn, "/admin/dashboard/automation/knowledge")
    assert render_async(knowledge) =~ "Content (2)"
  end

  test "a project's drawer that could not be read says so with Try again, which reads it again",
       ctx do
    view = open(ctx.admin_conn)
    ref = watch_telemetry([MishkaAutomationWeb.PageRead.failed_event()])
    rename!("mishka_automation_projects", "mishka_automation_projects_gone")

    log =
      capture_log(fn ->
        send(view.pid, {:row_action, "project_people", %{"id" => ctx.project.id}})
        render_async(view)
      end)

    assert log =~ "could not read its opened_read"
    assert_received {_event, ^ref, %{count: 1}, %{part: :opened_read}}
    assert has_element?(view, "[data-testid=project-read-error]", "could not be read")
    refute has_element?(view, "[data-testid=project-drawer]")

    rename!("mishka_automation_projects_gone", "mishka_automation_projects")
    view |> element("[data-testid=project-read-retry]") |> render_click()
    render_async(view)

    refute has_element?(view, "[data-testid=project-read-error]")
    assert has_element?(view, "[data-testid=project-drawer]")
  end

  defp task!(ctx, input) do
    [project_id: ctx.project.id]
    |> Keyword.merge(opts(ctx))
    |> Keyword.merge(input)
    |> Generator.coding_task()
    |> Generator.generate()
  end

  defp role(ctx, project, user) do
    ProjectMember
    |> Ash.Query.filter(project_id == ^project.id and user_id == ^user.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  test "the page lists the site's projects with their workflows and people", ctx do
    create_workflow!(%{name: "Digest", project_id: ctx.project.id}, opts(ctx))

    view = open(ctx.admin_conn)

    assert has_element?(view, "h1", "Projects")
    assert names(view) == ["Content"]
    assert texts(view, "project-workflows") == ["1"]
    assert has_element?(view, "[data-testid=project-people]", "1 person")
  end

  test "the archived workflows of a project stand apart from its others, for everybody who reads it",
       ctx do
    opts = opts(ctx)
    [old, _kept] = for name <- ~w(Old Kept), do: workflow!(ctx, name)
    MishkaAutomation.archive_workflow!(old, %{reason: "Done"}, opts)

    # They may read the project and none of its workflows.
    reader =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: reader.id, role: :viewer},
      opts
    )

    for conn <- [ctx.admin_conn, ctx.conn, log_in(build_conn_for_host(), reader)] do
      assert rows(open(conn))["Content"] == {"1 1 archived", "2 people"}
    end

    read = fn -> Project |> Ash.Query.for_read(:list, %{}, opts) |> Ash.read!() end
    assert {[_project], ["mishka_automation_projects"]} = queries(read)
  end

  test "an archived workflow and one brought back move the row's numbers without a reload", ctx do
    old = workflow!(ctx, "Old")
    view = open(ctx.admin_conn)

    old = MishkaAutomation.archive_workflow!(old, %{reason: "Done"}, opts(ctx))
    settled(view)
    assert {"0 1 archived" <> _held, "1 person"} = rows(view)["Content"]

    refute has_element?(
             view,
             "[data-testid=project-row-#{ctx.project.id}] [phx-value-event=project_delete]"
           )

    MishkaAutomation.unarchive_workflow!(old, opts(ctx))
    settled(view)
    assert rows(view)["Content"] == {"1", "1 person"}
  end

  defp workflow!(ctx, name),
    do: create_workflow!(%{name: name, project_id: ctx.project.id}, opts(ctx))

  test "a search no project matches says so, not that there is no project yet", ctx do
    view = open(ctx.admin_conn)

    view |> form("#projects-table_projects-filter") |> render_change(%{"q" => "nothing-has-this"})
    render_async(view)

    assert names(view) == []
    assert has_element?(view, "[data-testid=table-empty]", "No project matches")
    refute has_element?(view, "[data-testid=table-empty]", "No project yet")
  end

  test "the search finds a project in capital or small letters", ctx do
    view = open(ctx.admin_conn)

    for words <- ["cONt", "content"] do
      view |> form("#projects-table_projects-filter") |> render_change(%{"q" => words})
      render_async(view)

      assert names(view) == ["Content"]
    end
  end

  test "New project makes one, with the person as its first publisher", ctx do
    view = open(ctx.admin_conn)

    view |> element("[data-testid=projects-header-new]") |> render_click()

    view
    |> form("[id^=project-form] form")
    |> render_submit(%{"form" => %{"name" => "Shop", "description" => "Orders"}})

    assert render(view) =~ "was made. You are its first publisher."
    shop = Ash.read_one!(Ash.Query.filter_input(Project, %{name: "Shop"}), opts(ctx))
    assert role(ctx, shop, ctx.admin).role == :publisher
  end

  test "New project's What it is for suggests words that fit any project", ctx do
    view = open(ctx.admin_conn)
    view |> element("[data-testid=projects-header-new]") |> render_click()

    assert attribute_words(view, "[id^=project-form] [name='form[description]']", "placeholder") ==
             ["What the workflows in it are for"]
  end

  test "New project is offered to a holder of the project area and to a holder of all of Automation",
       ctx do
    holder =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: ctx.site.id)

    for conn <- [log_in(build_conn_for_host(), holder), ctx.admin_conn] do
      assert has_element?(open(conn), "[data-testid=projects-header-new]")
    end
  end

  test "Rename changes the name in place", ctx do
    view = open(ctx.admin_conn)
    row_action(view, "project_rename", ctx.project)

    view
    |> form("[id^=project-form] form")
    |> render_submit(%{"form" => %{"name" => "Posts"}})

    assert has_element?(view, "#gervaz-toasts", words(~s("Posts" was saved.)))
    assert unmarked(Ash.get!(Project, ctx.project.id, opts(ctx)).name) == "Posts"
  end

  test "a save of its description names it as it is now, renamed meanwhile or not", ctx do
    view = open(ctx.admin_conn)
    row_action(view, "project_rename", ctx.project)
    MishkaAutomation.update_project!(ctx.project, %{name: "Posts"}, opts(ctx))

    view
    |> form("[id^=project-form] form")
    |> render_submit(%{"form" => %{"description" => "What we write"}})

    assert has_element?(view, "#gervaz-toasts", words(~s("Posts" was saved.)))
    project = Ash.get!(Project, ctx.project.id, opts(ctx))
    assert {unmarked(project.name), project.description} == {"Posts", "What we write"}
  end

  test "Rename by two people at once: the second is told what the first made of it", ctx do
    [first, second] = for conn <- [ctx.admin_conn, ctx.conn], do: open(conn)
    for view <- [first, second], do: row_action(view, "project_rename", ctx.project)

    rename = fn view, name ->
      view
      |> form("[id^=project-form] form")
      |> render_submit(%{"form" => %{"name" => name}})
    end

    rename.(first, "Posts")
    rename.(second, "Pages")

    window = second |> element("[id^=project-form] form") |> render() |> unmarked()
    assert window =~ "Somebody changed this to “Posts” meanwhile."
    assert window =~ "What you typed is kept and nothing is saved yet."
    assert has_element?(second, "[id^=project-form] [name='form[name]'][value=Pages]")
    assert unmarked(Ash.get!(Project, ctx.project.id, opts(ctx)).name) == "Posts"

    rename.(second, "Pages")
    assert unmarked(Ash.get!(Project, ctx.project.id, opts(ctx)).name) == "Pages"

    row_action(second, "project_rename", ctx.project)
    Ash.destroy!(ctx.project, action: :destroy, authorize?: false)
    rename.(second, "Nobody's")
    assert second |> render() |> unmarked() =~ "Somebody deleted this while you had it open."
  end

  defp pick_people(view, people) do
    for person <- people do
      view
      |> element("[id^=multi-select-project-people-form][id$=-user_ids]")
      |> render_hook("relation_toggle", %{
        "filter" => "user_ids",
        "id" => person.id,
        "label" => to_string(person.email)
      })
    end

    view
  end

  test "People adds many people at once, then changes one's role and takes one out", ctx do
    ann = create_user!(site_id: ctx.site.id, email: "ann.lee@site.test")
    bob = create_user!(site_id: ctx.site.id, email: "bob@site.test")
    elsewhere = create_site!(name: "elsewhere")
    create_user!(site_id: elsewhere.id, email: "ann.ray@elsewhere.test")

    view = row_action(open(ctx.admin_conn), "project_people", ctx.project)

    assert has_element?(
             view,
             "[data-testid=project-member]",
             words(MishkaAutomation.People.display(ctx.admin.email))
           )

    view
    |> element("[id^=multi-select-project-people-form][id$=-user_ids]")
    |> render_hook("relation_search", %{"filter" => "user_ids", "value" => "ann"})

    assert has_element?(view, "[id^=multi-select-project-people-form]", words("Ann Lee"))
    refute has_element?(view, "[id^=multi-select-project-people-form]", words("Ann Ray"))

    pick_people(view, [ann, bob])
    assert_close_asks(view, "project-drawer")

    view
    |> form("[id^=project-people-form] form")
    |> render_submit(%{"form" => %{"role" => "editor"}})

    assert role(ctx, ctx.project, ann).role == :editor
    assert role(ctx, ctx.project, bob).role == :editor
    assert has_element?(view, "#gervaz-toasts", words("2 people have a role in it now."))

    member = role(ctx, ctx.project, bob)

    view
    |> element("[data-member='#{member.id}'] [data-testid=project-member-change]")
    |> render_click()

    render_async(view)

    chosen = %{"form" => %{"role" => "viewer"}}
    view |> form("[id^=project-role-form] form") |> render_change(chosen)
    assert_close_asks(view, "project-drawer")

    view
    |> form("[id^=project-role-form] form")
    |> render_submit(%{"form" => %{"role" => "viewer"}})

    assert role(ctx, ctx.project, bob).role == :viewer
    assert role(ctx, ctx.project, ann).role == :editor

    view
    |> element("[data-testid=project-member-remove][phx-value-member='#{member.id}']")
    |> render_click()

    assert has_element?(view, "h2", words("Take Bob out of Content?"))
    render_click(view, "question_confirm", %{})

    assert role(ctx, ctx.project, bob) == nil

    # Nothing of the forms saved above is left to ask about.
    render_click(view, "close_window", %{"id" => "project-drawer"})
    refute asks?(view)
  end

  test "a role picked and not saved is asked about before its form closes or another one opens",
       ctx do
    [one, two] =
      for role <- [:runner, :editor] do
        user = create_user!(site_id: ctx.site.id)
        params = %{project_id: ctx.project.id, user_id: user.id, role: role}
        MishkaAutomation.add_member!(params, opts(ctx))
      end

    view = row_action(open(ctx.admin_conn), "project_people", ctx.project)

    change = fn member ->
      view
      |> element("[data-member='#{member.id}'] [data-testid=project-member-change]")
      |> render_click()

      render_async(view)
    end

    open? = &has_element?(view, "[data-member='#{&1.id}'] [data-testid=project-member-role-form]")

    change.(one)

    # Its Save stays in the card: a drawer's sticky bar would float over the next person.
    assert view |> element("[data-testid=project-member-role-form]") |> render() =~
             "[&amp;_[data-role=gervaz-form-submit]]:!static"

    change.(one)
    refute asks?(view)
    refute open?.(one)

    change.(one)
    picked = %{"form" => %{"role" => "viewer"}}
    view |> form("[id^=project-role-form] form") |> render_change(picked)

    for member <- [one, two] do
      change.(member)
      assert asks?(view)

      assert has_element?(
               view,
               "[data-role=gervaz-question]",
               "The role you picked is not saved."
             )

      render_click(view, "question_cancel", %{})
      assert open?.(one)
    end

    change.(two)
    render_click(view, "question_confirm", %{})
    render_async(view)
    refute open?.(one)
    assert open?.(two)
    assert Ash.reload!(one, authorize?: false).role == :runner

    # The pick that was discarded is not asked about again.
    change.(two)
    refute asks?(view)
    refute open?.(two)
  end

  test "a role picked under Add people is gone after the drawer is closed with Discard", ctx do
    view = row_action(open(ctx.admin_conn), "project_people", ctx.project)
    add = "[id^=project-people-form] form"
    picked = &has_element?(view, "#{add} input[type=radio][value=#{&1}][checked]")

    view |> form(add, %{"form" => %{"role" => "editor"}}) |> render_change()
    assert picked.("editor")

    render_click(view, "close_window", %{"id" => "project-drawer"})
    assert asks?(view)
    render_click(view, "question_confirm", %{})

    assert picked.("runner")
    refute picked.("editor")
  end

  test "People says what a role allows in the words of the page People, whether cards reach a person and how far they may raise",
       ctx do
    besides = fn role, extra ->
      user = create_user!(site_id: ctx.site.id)
      params = Map.merge(%{project_id: ctx.project.id, user_id: user.id, role: role}, extra)
      member = MishkaAutomation.add_member!(params, opts(ctx))
      {member.id, role}
    end

    {answers, _role} = besides.(:editor, %{may_answer: true})
    {quiet, _role} = besides.(:runner, %{may_answer: false})
    {raises, _role} = besides.(:publisher, %{raise_to: 3})
    {stays, _role} = besides.(:publisher, %{})

    view = row_action(open(ctx.admin_conn), "project_people", ctx.project)
    said = &words_of(view, "[data-member='#{&1}'] [data-testid=project-member-besides]")

    assert said.(answers) == "May answer the project's decision cards"
    assert said.(quiet) == "Cards of this project reach them only when a card names them"
    assert said.(raises) =~ "May raise a workflow up to level 3"
    assert said.(stays) =~ "Cannot raise a level"

    for %{name: name, text: text} <- MishkaAutomationWeb.People.Page.roles() do
      assert view |> texts("project-people-part") |> hd() =~ unmarked(name)
      assert view |> texts("project-people-part") |> hd() =~ unmarked(text)
    end
  end

  test "taking a project's only publisher out says what it means, another publisher not", ctx do
    lonely = create_project!(%{name: "Lonely"}, opts(ctx))
    second = create_user!(site_id: ctx.site.id)
    params = %{project_id: ctx.project.id, user_id: second.id, role: :publisher}
    MishkaAutomation.add_member!(params, opts(ctx))

    for {project, warned?} <- [{lonely, true}, {ctx.project, false}] do
      view = row_action(open(ctx.admin_conn), "project_people", project)
      member = role(ctx, project, ctx.admin)

      view
      |> element("[data-testid=project-member-remove][phx-value-member='#{member.id}']")
      |> render_click()

      assert view |> render() |> unmarked() =~ "the only publisher of #{project.name}" == warned?
    end
  end

  test "a master on All sites gives, changes and takes roles through the master's actions", ctx do
    ann = create_user!(site_id: ctx.site.id, email: "ann@site.test")
    view = row_action(open(ctx.conn), "project_people", ctx.project)

    assert has_element?(
             view,
             "[data-testid=project-member]",
             MishkaAutomation.People.display(ctx.admin.email)
           )

    assert has_element?(view, "[id^=project-people-form] [phx-value-filter=site_id]")

    view
    |> pick_people([ann])
    |> form("[id^=project-people-form] form")
    |> render_submit(%{"form" => %{"role" => "editor"}})

    member = role(ctx, ctx.project, ann)
    assert member.role == :editor

    view
    |> element("[data-member='#{member.id}'] [data-testid=project-member-change]")
    |> render_click()

    render_async(view)

    view
    |> form("[id^=project-role-form] form")
    |> render_submit(%{"form" => %{"role" => "viewer"}})

    assert role(ctx, ctx.project, ann).role == :viewer

    view
    |> element("[data-testid=project-member-remove][phx-value-member='#{member.id}']")
    |> render_click()

    render_click(view, "question_confirm", %{})
    assert role(ctx, ctx.project, ann) == nil
  end

  test "New project on All sites picks its site in a combobox and is made there", ctx do
    shop = create_site!(name: "shop", host: "shop.localhost", active: true)
    view = open(ctx.conn)

    view |> element("[data-testid=projects-header-new]") |> render_click()
    refute has_element?(view, "[id^=project-form] select")

    view
    |> element("[id^=search-select-project-form][id$=-site_id]")
    |> render_hook("relation_select", %{"filter" => "site_id", "id" => shop.id, "label" => "shop"})

    view
    |> form("[id^=project-form] form")
    |> render_submit(%{"form" => %{"name" => "Orders"}})

    assert [%{name: "Orders"}] = Ash.read!(Project, tenant: shop.id, authorize?: false)
  end

  test "Delete is offered only for a project with no workflow, and asks first", ctx do
    busy = create_project!(%{name: "Busy"}, opts(ctx))
    create_workflow!(%{name: "Digest", project_id: busy.id}, opts(ctx))

    view = open(ctx.admin_conn)

    refute has_element?(
             view,
             "[data-testid=project-row-#{busy.id}] [phx-value-event=project_delete]"
           )

    row_action(view, "project_delete", ctx.project)
    assert has_element?(view, "h2", words(~s(Delete "Content"?)))

    assert view |> render() |> unmarked() =~
             "It holds no workflow. Its people lose their role in it. This cannot be taken back."

    render_click(view, "question_confirm", %{})

    assert has_element?(view, "#gervaz-toasts", words(~s("Content" was deleted.)))
    assert {:error, _gone} = Ash.get(Project, ctx.project.id, opts(ctx))
  end

  test "a project that holds only archived workflows says why it has no Delete", ctx do
    workflow = workflow!(ctx, "Old")
    held = "[data-testid=project-held]"
    refute has_element?(open(ctx.admin_conn), held)

    MishkaAutomation.archive_workflow!(workflow, %{reason: "Done"}, opts(ctx))
    view = open(ctx.admin_conn)
    assert has_element?(view, held, "An archived workflow still belongs to it")
    refute has_element?(view, "[phx-value-event=project_delete]")
  end

  test "Delete says what goes with it for good, and asks again when that is more by now", ctx do
    task!(ctx, title: "Fix the cart")

    memory =
      Knowledge.memory!(ctx.site, kind: :project, project_id: ctx.project.id, actor: ctx.admin)

    Knowledge.note!(memory, actor: ctx.admin)

    view = open(ctx.admin_conn)
    row_action(view, "project_delete", ctx.project)

    assert view |> render() |> unmarked() =~
             "Its people lose their role in it. " <>
               "With it go for good: 1 coding task, 1 note, and 1 memory made for it. " <>
               "A note you want to keep can go to another memory first, on its own page. " <>
               "This cannot be taken back."

    Knowledge.note!(memory, actor: ctx.admin)
    render_click(view, "question_confirm", %{})

    assert {:ok, _kept} = Ash.get(Project, ctx.project.id, opts(ctx))
    assert view |> render() |> unmarked() =~ "1 coding task, 2 notes, and 1 memory made for it."

    render_click(view, "question_confirm", %{})
    assert has_element?(view, "#gervaz-toasts", words(~s("Content" was deleted.)))
    assert {:error, _gone} = Ash.get(Project, ctx.project.id, opts(ctx))
  end

  test "Delete of a project with a coding task at work asks nothing and names the task", ctx do
    task = task!(ctx, title: "Fix the cart")
    view = open(ctx.admin_conn)
    row_action(view, "project_delete", ctx.project)
    assert has_element?(view, "h2", words(~s(Delete "Content"?)))

    # A run asks for it while the window is open: the yes deletes nothing, and says why.
    Ash.Seed.update!(task, %{kind: :step})
    render_click(view, "question_confirm", %{})
    assert has_element?(view, "#gervaz-toasts", words(~s(for a person: "Fix the cart".)))

    row_action(view, "project_delete", ctx.project)
    refute has_element?(view, "h2", words(~s(Delete "Content"?)))
    assert {:ok, _kept} = Ash.get(Project, ctx.project.id, opts(ctx))
  end

  test "a project made, renamed or deleted elsewhere reaches the open table without a reload",
       ctx do
    view = open(ctx.admin_conn)

    shop = create_project!(%{name: "Shop"}, opts(ctx))
    settled(view)
    assert Enum.sort(names(view)) == ["Content", "Shop"]

    store = MishkaAutomation.update_project!(shop, %{name: "Store"}, opts(ctx))
    settled(view)
    assert Enum.sort(names(view)) == ["Content", "Store"]

    MishkaAutomation.destroy_project!(store, opts(ctx))
    settled(view)
    assert names(view) == ["Content"]
  end

  test "a row's counts follow its workflows and its people without a reload", ctx do
    shop = create_project!(%{name: "Shop"}, opts(ctx))
    view = open(ctx.admin_conn)
    assert rows(view)["Content"] == {"0", "1 person"}

    digest = create_workflow!(%{name: "Digest", project_id: ctx.project.id}, opts(ctx))
    settled(view)
    assert rows(view)["Content"] == {"1", "1 person"}

    MishkaAutomation.move_workflow!(digest, shop.id, opts(ctx))
    settled(view)

    assert {rows(view)["Content"], rows(view)["Shop"]} ==
             {{"0", "1 person"}, {"1", "1 person"}}

    cara = create_user!(site_id: ctx.site.id, email: "cara@site.test")

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: cara.id, role: :viewer},
      opts(ctx)
    )

    settled(view)
    assert rows(view)["Content"] == {"0", "2 people"}
  end

  test "an open People drawer takes a person added elsewhere without a reload", ctx do
    view = row_action(open(ctx.admin_conn), "project_people", ctx.project)
    cara = create_user!(site_id: ctx.site.id, email: "cara@site.test")
    cara_name = words(MishkaAutomation.People.display(cara.email))
    refute has_element?(view, "[data-testid=project-member]", cara_name)

    other = create_project!(%{name: "Shop"}, opts(ctx))

    MishkaAutomation.add_member!(
      %{project_id: other.id, user_id: cara.id, role: :viewer},
      opts(ctx)
    )

    settled(view)
    refute has_element?(view, "[data-testid=project-member]", cara_name)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: cara.id, role: :viewer},
      opts(ctx)
    )

    settled(view)
    assert has_element?(view, "[data-testid=project-member]", cara_name)
  end

  test "a master on All sites sees a project made in a site arrive without a reload", ctx do
    view = open(ctx.conn)

    create_project!(%{name: "Shop"}, opts(ctx))
    settled(view)
    assert "Shop" in names(view)
  end

  test "a person without the project area is not let in", ctx do
    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    conn = log_in(build_conn_for_host(), viewer)

    assert {:error, {_redirect, _to}} = live(conn, @path)
  end

  test "a master on All sites sees each project with its site", ctx do
    view = open(ctx.conn)

    assert "Content" in names(view)
    assert has_element?(view, "[data-testid=project-site][data-role=site-label]", "localhost")
  end
end
