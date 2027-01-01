# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.FloorPageTest do
  @moduledoc """
  The coding tasks on the page Coding agents (#40): a person makes one, an agent takes it, works and
  asks, and the page follows without a reload. What a reader, a master and another site see of it.
  """

  # The hub counts its calls on a table of the node, and the page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Dev.Generator,
    only: [generate: 1, coding_machine: 1, coding_task: 1, project_member: 1]

  import MishkaAutomation.Test.Case, only: [queries: 1]
  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]
  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2, runner!: 1]

  alias MishkaAutomation.Coding.{Floor, Machines, Tasks}
  alias MishkaAutomation.Coding.Tasks.{Ask, TaskForm}
  alias MishkaAutomation.{CodingTask, Run}
  alias MishkaAutomation.Test.CodeShelf
  alias MishkaAutomationWeb.Coding.TaskChoices
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @agents "admin:dashboard:automation:agents"

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    %{admin: admin, project: project, conn: log_in(build_conn_for_host(), admin)}
  end

  defp paired!(ctx, opts \\ []) do
    machine =
      [name: "Desk", at_once: 3, project_ids: [ctx.project.id], actor: ctx.admin]
      |> Keyword.merge(tenant: ctx.site.id)
      |> Keyword.merge(opts)
      |> coding_machine()
      |> generate()

    key = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id)
    caller = %{site_id: ctx.site.id, client_id: key.id, user_id: ctx.admin.id}
    {:ok, machine} = Machines.pair_agent(caller, machine.__metadata__.code)
    machine
  end

  defp task!(ctx, opts \\ []),
    do:
      [project_id: ctx.project.id, actor: ctx.admin, tenant: ctx.site.id]
      |> Keyword.merge(opts)
      |> coding_task()
      |> generate()

  defp member!(ctx, project, role, permissions) do
    user = create_user_with_permissions!(permissions, site_id: ctx.site.id)
    opts = [project_id: project.id, user_id: user.id, role: role]
    _member = generate(project_member(opts ++ [actor: ctx.admin, tenant: ctx.site.id]))
    user
  end

  defp claimed!(ctx, machine, opts \\ []) do
    {:ok, task} = Tasks.claim(machine, task!(ctx, opts).id)
    task
  end

  # What the checks and the pull request will write, which no action does yet.
  defp in_state!(task, state, more),
    do: Ash.Seed.update!(task, Map.merge(%{state: state}, more))

  defp open(conn, path \\ Routes.agents_path()) do
    {:ok, view, _html} = live(conn, path)
    _read = render_async(view)
    view
  end

  # The page reads at once, as it does every minute; one test below waits for what it hears itself.
  defp again(view) do
    send(view.pid, :coding_look_again)
    _read = render_async(view)
    view
  end

  # Without the marks that keep a value apart in a text of another direction.
  defp says?(view, selector, words),
    do: view |> element(selector) |> render() |> String.replace(["\u2068", "\u2069"], "") =~ words

  defp press(view, testid),
    do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp card(column, task),
    do:
      "[data-testid=coding-floor-column][data-column=#{column}] " <>
        "[data-testid=coding-task][data-task='#{task.id}']"

  defp tasks(ctx), do: Ash.read!(CodingTask, tenant: ctx.site.id, authorize?: false)

  describe "a new task" do
    # The form starts with a project a machine works for.
    setup ctx do
      if ctx[:no_machine], do: :ok, else: %{bench: paired!(ctx, name: "Bench", agent: "codex")}
    end

    defp factory!(ctx, name \\ "Fixes") do
      by = [actor: ctx.admin, tenant: ctx.site.id]

      attrs = %{
        name: name,
        project_id: ctx.project.id,
        answers: %{"repo" => CodeShelf.key(), "review" => "no"}
      }

      {:ok, live} =
        "issue_to_pr"
        |> MishkaAutomation.create_from_template!(attrs, by)
        |> MishkaAutomation.publish_workflow(%{}, by)

      live
    end

    # A pick is a value the browser keeps in a hidden box.
    defp fill(view, values) do
      {picked, typed} = Map.split(values, ["repository"])
      press(view, "agents-new-task")

      view
      |> form("#coding-task-window form", %{"form" => typed})
      |> render_submit(%{"form" => picked})
      |> tap(fn _html -> render_async(view) end)
    end

    @unconnected "#coding-task-window [data-testid=coding-unconnected]"

    test "says that the site has no connection yet, with the way to make one", ctx do
      view = open(ctx.conn)
      press(view, "agents-new-task")
      assert says?(view, @unconnected, "This site has no connection to GitHub yet")

      assert has_element?(
               view,
               "[data-testid=coding-unconnected-open][href='#{Routes.settings_path("connections")}']"
             )

      assert has_element?(view, "#coding-task-window", "There is none to pick yet.")
      assert has_element?(view, "#coding-task-window", "Write the whole owner/name.")
      refute has_element?(view, "#coding-task-window", "the connection reaches")
    end

    defp pick_project(view, project) do
      view
      |> element("#coding-task-window [id^=search-select-][id$=-project_id]")
      |> render_hook("relation_select", %{
        "filter" => "project_id",
        "id" => project.id,
        "label" => project.name
      })

      render_async(view)
    end

    test "says which connection it uses, and when none is for its project", ctx do
      by = [actor: ctx.admin, tenant: ctx.site.id]
      other = create_project!([name: "Blog"], by)
      _theirs = CodeShelf.connection!(by, %{who: :projects, project_ids: [other.id]})
      CodeShelf.stand!(%{"GET /user/repos" => [CodeShelf.repository()]})

      view = open(ctx.conn)
      press(view, "agents-new-task")
      assert says?(view, @unconnected, "No connection to GitHub is for this project")

      pick_project(view, other)
      refute has_element?(view, @unconnected)
      assert has_element?(view, "#coding-task-window", "There is one for this project.")

      _second = CodeShelf.connection!(by, %{name: "Code two"})
      view = open(ctx.conn)
      press(view, "agents-new-task")
      pick_project(view, other)
      assert has_element?(view, "#coding-task-window", "Pick one when there is more than one")
      refute has_element?(view, @unconnected)
    end

    test "says it to a master on All sites for the site they pick", ctx do
      AdminSite.keep(ctx.master, "all")
      view = open(ctx.master_conn)
      press(view, "agents-new-task")
      refute has_element?(view, @unconnected)
      assert has_element?(view, "#coding-task-window", "Pick one when there is more than one")

      view
      |> element("#coding-task-window form")
      |> render_change(%{"form" => %{"site_id" => ctx.site.id}, "_target" => ["form", "site_id"]})

      _read = render_async(view)
      assert says?(view, @unconnected, "This site has no connection to GitHub yet")
    end

    test "from an issue stands under Ready, and can be pulled", ctx do
      view = open(ctx.conn)
      assert has_element?(view, "[data-testid=coding-ready-none]")
      _html = fill(view, %{"repository" => "mishka-group/shop", "issue" => "#219"})

      assert [task] = tasks(ctx)
      assert {task.number, task.state, task.level, task.rounds} == {219, :ready, 1, 2}
      assert {task.agent, task.made_by_id} == {nil, ctx.admin.id}
      assert task.branch =~ "219"

      assert has_element?(view, card(:ready, task), "Nobody yet")
      assert has_element?(view, "[data-testid=coding-ready][data-task='#{task.id}']", "219")
      refute has_element?(view, "#coding-task-window")
    end

    defp picked_project(view) do
      [value] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#coding-task-window input[type=hidden][name=project_id]")
        |> LazyHTML.attribute("value")

      value
    end

    test "starts with a project a machine works for, and says so of one no machine does", ctx do
      # First by its name, so the form would start with it.
      blog = create_project!([name: "Blog"], actor: ctx.admin, tenant: ctx.site.id)
      _desk = paired!(ctx)
      view = open(ctx.conn)
      press(view, "agents-new-task")

      window = "#coding-task-window"
      picker = window <> " [id^=search-select-][id$=-project_id]"
      assert picked_project(view) == ctx.project.id
      refute says?(view, window, "No machine works for")

      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "project_id"})
      _read = render_async(view)
      assert says?(view, picker, "Blog · no machine works for it")
      refute says?(view, picker, "Shop · no machine works for it")

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "project_id",
        "id" => blog.id,
        "label" => "Blog"
      })

      _read = render_async(view)
      assert says?(view, window, "No machine works for this project yet, so the task would wait.")
    end

    @tag :no_machine
    test "starts with no project when no machine takes work, and says why", ctx do
      # A server runner that names no model runs checks and takes no task.
      _checks_only = runner!(ctx)
      view = open(ctx.conn)
      press(view, "agents-new-task")

      assert picked_project(view) in [nil, ""]

      assert says?(
               view,
               "#coding-task-window",
               "No machine works for a project of this site yet, so the task would wait."
             )
    end

    @tag :no_machine
    test "waits to be pulled by an agent, and a runner takes it by itself", ctx do
      desk = paired!(ctx, agent: "opencode")
      work = %{"repository" => "mishka-group/shop", "issue" => "219"}
      view = open(ctx.conn)
      _html = fill(view, work)
      assert says?(view, "[data-role=gervaz-toast]", "waits to be pulled")

      Ash.Seed.update!(desk, %{unpaired_at: DateTime.utc_now()})
      box = ready_machine!(ctx, name: "Linuxbox")
      view = open(ctx.conn)
      _html = fill(view, %{work | "issue" => "220"})
      refute says?(view, "[data-role=gervaz-toast]", "pulled")
      assert says?(view, "[data-role=gervaz-toast]", "Linuxbox takes it by itself")

      Ash.Seed.update!(box, %{programs: []})
      view = open(ctx.conn)
      _html = fill(view, %{work | "issue" => "221"})
      assert says?(view, "[data-role=gervaz-toast]", "The machine Linuxbox is not ready.")
    end

    test "says what is wrong and is not made", ctx do
      for {values, said} <- [
            {%{"repository" => "mishka-group/shop", "issue" => "the first"}, "like 219"},
            {%{"repository" => "mishka-group/shop", "issue" => ""}, "219"},
            {%{"repository" => "https://code.test/a b", "issue" => "1"}, "owner/name"}
          ] do
        view = open(ctx.conn)
        assert fill(view, values) =~ said
        assert has_element?(view, "#coding-task-window")
      end

      assert tasks(ctx) == []
    end

    test "asks for each part in a sentence of its own", ctx do
      view = open(ctx.conn)
      press(view, "agents-new-task")

      send_form = fn values ->
        view |> form("#coding-task-window form", %{"form" => values}) |> render_submit()
      end

      pick = fn from ->
        view
        |> form("#coding-task-window form", %{"form" => %{"from" => from}})
        |> render_change()
      end

      _picked = pick.("text")
      html = send_form.(%{"title" => "The feed has no language", "body" => ""})
      assert html =~ "Say what is wrong, and how to see it."
      refute html =~ "Give the work a title."
      refute html =~ "must be present"

      html = pick.("link")
      refute html =~ "must be present"
      html = send_form.(%{"link" => "code.test/1"})
      assert html =~ "A link starts with https:// and has no spaces."
      refute html =~ "Link A link"
      assert tasks(ctx) == []
    end

    test "without a repository has values, and the fields its answer must fit", ctx do
      view = open(ctx.conn)
      press(view, "agents-new-task")
      form = "#coding-task-window form"
      send_form = &(view |> element(form) |> render_submit(%{"form" => &1}))

      view |> form(form, %{"form" => %{"from" => "plain"}}) |> render_change()
      refute has_element?(view, form <> " [name='form[repository]']")
      refute has_element?(view, form <> " [name='form[workflow_id]']")

      assert send_form.(%{"from" => "plain", "title" => ""}) =~ "Say what you want back."

      work = %{
        "from" => "plain",
        "title" => "Sort the price list",
        "wanted" => "Sort it by country.",
        "input" => %{"0" => %{"name" => "Price list", "value" => "tea;4.20"}},
        "fields" => %{
          "0" => %{
            "name" => "total",
            "kind" => "number",
            "help" => "In euros",
            "needed" => "true"
          },
          "1" => %{"name" => "", "kind" => "text", "help" => ""}
        }
      }

      assert send_form.(work) =~ "a name of small letters"
      assert tasks(ctx) == []

      _html = send_form.(put_in(work, ["input", "0", "name"], "rows"))
      _read = render_async(view)
      refute has_element?(view, "#coding-task-window")

      assert [%{state: :ready, repository: nil, branch: nil} = task] = tasks(ctx)
      assert task.input == %{"rows" => "tea;4.20"}

      assert %{"fields" => [%{"name" => "total", "type" => "float", "required" => true}]} =
               task.output_shape

      assert has_element?(view, card(:ready, task), "No repository")

      {:ok, page, _html} = live(ctx.conn, Routes.coding_job_path(task.id))
      _read = render_async(page)
      assert has_element?(page, "[data-testid=job-input]", "tea;4.20")
      assert has_element?(page, "[data-testid=job-asked]", "Total")

      # The same work, in the hands of an agent.
      {:ok, held} = Tasks.claim(paired!(ctx), task.id)
      assert %{state: :claimed, input: %{"rows" => "tea;4.20"}, branch: nil} = held
    end

    test "takes a repository of the connection its project has", ctx do
      Req.Test.set_req_test_to_shared(ctx)
      CodeShelf.connection!(actor: ctx.admin, tenant: ctx.site.id)

      CodeShelf.stand!(%{
        "GET /user/repos" => [CodeShelf.repository("octo-org/shop"), CodeShelf.repository()],
        "GET /repos/octo-org/shop/issues/7" => %{
          "title" => "The cart is empty",
          "html_url" => "https://github.com/octo-org/shop/issues/7",
          "comments" => 0
        }
      })

      view = open(ctx.conn)
      press(view, "agents-new-task")
      picker = "#coding-task-window [id^=search-select-][id$=-repository]"

      ask = fn event, params ->
        view |> element(picker) |> render_hook(event, Map.put(params, "filter", "repository"))
        render_async(view)
      end

      ask.("relation_search", %{"value" => "shop"})
      assert has_element?(view, picker <> " [role=option]", "octo-org/shop")
      refute has_element?(view, picker <> " [role=option]", CodeShelf.key())
      ask.("relation_select", %{"id" => "octo-org/shop", "label" => "octo-org/shop"})

      view
      |> form("#coding-task-window form", %{"form" => %{"issue" => "7"}})
      |> render_submit()

      _read = render_async(view)
      assert [%{repository: "octo-org/shop", number: 7}] = tasks(ctx)
    end

    defp stranger_says(number, association \\ "NONE") do
      path = "GET /repos/#{CodeShelf.key()}/issues/#{number}"

      %{
        path => %{
          "title" => "The feed has no language",
          "body" => "Open /feed and look.",
          "html_url" => "https://github.com/#{CodeShelf.key()}/issues/#{number}",
          "comments" => 1,
          "author_association" => "MEMBER"
        },
        (path <> "/comments") => [
          %{
            "user" => %{"login" => "ana"},
            "body" => "Only in Firefox.",
            "author_association" => association
          }
        ]
      }
    end

    test "holds the words of its issue, read with the site's connection", ctx do
      Req.Test.set_req_test_to_shared(ctx)
      CodeShelf.connection!(actor: ctx.admin, tenant: ctx.site.id)
      CodeShelf.stand!(Map.merge(stranger_says(12, "MEMBER"), stranger_says(13)))
      work = %{"repository" => CodeShelf.key()}

      _html = fill(open(ctx.conn), Map.put(work, "issue", "#12"))
      assert [%{number: 12, outside: false} = task] = tasks(ctx)
      assert task.title == "The feed has no language"
      assert task.body == "Open /feed and look.\n\nComments:\n\nana:\nOnly in Firefox."

      _html = fill(open(ctx.conn), Map.put(work, "issue", "13"))
      assert [%{outside: true}] = Enum.filter(tasks(ctx), &(&1.number == 13))

      view = open(ctx.conn)
      assert fill(view, Map.put(work, "issue", "14")) =~ "14"
      assert has_element?(view, "#coding-task-window")
      assert length(tasks(ctx)) == 2
    end

    test "holds the words its link leads to, and leaves any other link to its agent", ctx do
      Req.Test.set_req_test_to_shared(ctx)
      connection = CodeShelf.connection!(actor: ctx.admin, tenant: ctx.site.id)
      CodeShelf.stand!(stranger_says(12, "MEMBER"))
      issue = "https://93.184.215.14/#{CodeShelf.key()}/issues/12"
      page = "https://advisories.example/12"

      for link <- [issue, page] do
        view = open(ctx.conn)
        press(view, "agents-new-task")
        form = "#coding-task-window form"
        view |> form(form, %{"form" => %{"from" => "link"}}) |> render_change()

        values = %{
          "repository" => CodeShelf.key(),
          "connection_id" => connection.id,
          "link" => link,
          "outside" => "false"
        }

        _html = view |> element(form) |> render_submit(%{"form" => values})
        _read = render_async(view)
      end

      assert %{
               issue => {"The feed has no language", false},
               page => {"Work from " <> page, false}
             } == Map.new(tasks(ctx), &{&1.source, {unmarked(&1.title), &1.outside}})

      assert Enum.find(tasks(ctx), &(&1.source == issue)).body =~ "Only in Firefox."
    end

    test "says why it has no repositories to pick from", ctx do
      view = open(ctx.conn)
      press(view, "agents-new-task")
      picker = "#coding-task-window [id^=search-select-][id$=-repository]"
      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "repository"})
      _read = render_async(view)
      assert says?(view, picker, "This site has no connection to the place its code is kept.")
    end

    test "offers the machines of the agent that is picked", ctx do
      _mine = paired!(ctx, name: "Desk", agent: "claude_code")
      _other = paired!(ctx, name: "Shelf", agent: "opencode")
      view = open(ctx.conn)
      press(view, "agents-new-task")
      picker = "#coding-task-window [id^=search-select-][id$=-machine_id]"

      for {agent, offered, not_offered} <- [
            {"claude_code", "Desk", "Shelf"},
            {"opencode", "Shelf", "Desk"}
          ] do
        view
        |> form("#coding-task-window form", %{"form" => %{"agent" => agent}})
        |> render_change()

        view |> element(picker) |> render_hook("relation_focus", %{"filter" => "machine_id"})
        _read = render_async(view)
        assert has_element?(view, picker <> " [role=option]", offered)
        refute has_element?(view, picker <> " [role=option]", not_offered)
      end
    end

    test "empties the machine that was picked when another agent is picked", ctx do
      desk = paired!(ctx, name: "Desk", agent: "claude_code")
      view = open(ctx.conn)
      press(view, "agents-new-task")
      form = "#coding-task-window form"
      picker = "#coding-task-window [id^=search-select-][id$=-machine_id]"
      picked = "#coding-task-window [name=machine_id][value='#{desk.id}']"

      view |> form(form, %{"form" => %{"agent" => "claude_code"}}) |> render_change()

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "machine_id",
        "id" => desk.id,
        "label" => "Desk"
      })

      assert has_element?(view, picked)

      view |> form(form, %{"form" => %{"rounds" => "3"}}) |> render_change()
      assert has_element?(view, picked)

      view
      |> form(form, %{"form" => %{"agent" => "opencode"}})
      |> render_change(%{"_target" => ["form", "agent"]})

      refute has_element?(view, picked)
      refute has_element?(view, picker <> " [value=Desk]")
    end

    test "keeps the connection that was picked", ctx do
      Req.Test.set_req_test_to_shared(ctx)
      connection = CodeShelf.connection!(actor: ctx.admin, tenant: ctx.site.id)
      CodeShelf.stand!(stranger_says(4))
      view = open(ctx.conn)
      press(view, "agents-new-task")

      values = %{
        "repository" => CodeShelf.key(),
        "issue" => "4",
        "connection_id" => connection.id
      }

      _html = view |> element("#coding-task-window form") |> render_submit(%{"form" => values})
      _read = render_async(view)
      assert [%{connection_id: id}] = tasks(ctx)
      assert id == connection.id
    end

    test "keeps the checks that stayed ticked, and names none when all did", ctx do
      [{_first, one} | _others] = MishkaAutomationWeb.Coding.TaskChoices.checks()
      work = %{"repository" => "mishka-group/shop", "issue" => "1"}

      _html = fill(open(ctx.conn), work)
      assert [%{checks: []}] = tasks(ctx)

      _html = fill(open(ctx.conn), Map.merge(work, %{"issue" => "2", "checks" => [one]}))
      assert [[^one]] = for(%{number: 2, checks: checks} <- tasks(ctx), do: checks)

      view = open(ctx.conn)
      press(view, "agents-new-task")

      # Nothing ticked is one empty value, as a browser sends it.
      none = %{"form" => Map.merge(work, %{"issue" => "3", "checks" => [""]})}
      html = view |> element("#coding-task-window form") |> render_submit(none)
      assert html =~ "at least one check"
    end

    defp skill!(ctx, name) do
      text = "---\nname: #{name}\ndescription: Any answer.\n---\nEnd with the line DONE."
      by = [actor: ctx.admin, tenant: ctx.site.id]

      %{title: name, files: [%{path: "SKILL.md", text: text}]}
      |> MishkaAutomation.create_skill!(by)
      |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, by)
    end

    @skills "#coding-task-window [data-testid=ai-picks-skills]"

    defp plain!(view) do
      press(view, "agents-new-task")
      form = "#coding-task-window form"
      view |> form(form, %{"form" => %{"from" => "plain"}}) |> render_change()
      _read = render_async(view)
      form
    end

    test "gives its agent the skills that are picked, for a site admin and a master", ctx do
      skill!(ctx, "house-style")
      AdminSite.keep(ctx.master, ctx.site.id)

      for {conn, title} <- [{ctx.conn, "Sort the list"}, {ctx.master_conn, "Sort it again"}] do
        view = open(conn)
        form = plain!(view)
        # The editor's colours are on this page too, or the picker would be drawn in none.
        in_colours = "#coding-task-window [data-role=pb-theme] [data-testid=ai-picks-skills]"
        assert has_element?(view, in_colours)
        view |> element(@skills <> " [data-testid=ai-pick-add]") |> render_click()
        _read = render_async(view)
        row = @skills <> " [data-testid=ai-pick-row][data-name='house-style']"
        view |> element(row) |> render_click()
        _read = render_async(view)

        assert has_element?(
                 view,
                 @skills <> " [data-testid=ai-pick-card][data-name='house-style']"
               )

        plain = %{"from" => "plain", "title" => title, "wanted" => "Sort it."}
        view |> form(form, %{"form" => plain}) |> render_submit()
        _read = render_async(view)

        assert [%{skills: [_one]} = task] = Enum.filter(tasks(ctx), &(&1.title == title))
        assert [%{slug: "house-style", version: 1}] = Tasks.Skills.of(task)
      end
    end

    test "offers no skill to a person who may not read them, and with a workflow says why not",
         ctx do
      CodeShelf.connection!([actor: ctx.admin, tenant: ctx.site.id], %{name: "GitHub"})
      skill!(ctx, "house-style")
      _workflow = factory!(ctx)

      view = open(ctx.conn)
      press(view, "agents-new-task")
      refute has_element?(view, @skills)
      assert has_element?(view, "#coding-task-window", "its step Coding agent names them")

      _form = plain!(open(ctx.conn))

      writes = [@agents, @agents <> ":write", "admin:dashboard:automation:run"]
      person = member!(ctx, ctx.project, :runner, writes)
      view = build_conn_for_host() |> log_in(person) |> open()
      _form = plain!(view)
      refute has_element?(view, @skills)
      refute has_element?(view, "#coding-task-window", "its step Coding agent names them")
    end

    test "starts the factory workflow that is picked, with what was chosen", ctx do
      CodeShelf.connection!([actor: ctx.admin, tenant: ctx.site.id], %{name: "GitHub"})
      workflow = factory!(ctx)
      machine = paired!(ctx)
      view = open(ctx.conn)

      press(view, "agents-new-task")

      _html =
        view
        |> form("#coding-task-window form", %{"form" => %{"issue" => "219"}})
        |> render_submit(%{
          "form" => %{
            "agent" => machine.agent,
            "machine_id" => machine.id,
            "rounds" => "1",
            "budget" => "0.5"
          }
        })

      _read = render_async(view)
      refute has_element?(view, "#coding-task-window")
      assert tasks(ctx) == [], "its Coding agent step makes the task"
      assert [run] = Ash.read!(Run, tenant: ctx.site.id, authorize?: false)
      assert {run.workflow_id, run.started_by_id} == {workflow.id, ctx.admin.id}

      assert run.input == %{
               "issue" => "219",
               "title" => nil,
               "text" => nil,
               "how" => %{
                 "agent" => machine.agent,
                 "machine_id" => machine.id,
                 "rounds" => 1,
                 "budget" => "0.5"
               }
             }
    end

    test "asks for no repository while a workflow is picked, and offers only live ones", ctx do
      CodeShelf.connection!([actor: ctx.admin, tenant: ctx.site.id], %{name: "GitHub"})
      live = factory!(ctx)
      paused = factory!(ctx, "Paused fixes")

      MishkaAutomation.Scope.update(paused, :pause, %{reason: "Redesign"}, ctx.admin)
      |> then(&assert {:ok, _paused} = &1)

      offered =
        MishkaAutomation.Workflow
        |> TaskChoices.factory(ctx.site.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert Enum.map(offered, & &1.id) == [live.id]

      view = open(ctx.conn)
      press(view, "agents-new-task")
      assert has_element?(view, "#coding-task-window input[value='Fixes']")
      refute has_element?(view, "#coding-task-window [name='form[repository]']")

      # Work without a repository is none of a factory workflow's.
      plain = %{"from" => "plain", "title" => "Sort the list", "wanted" => "Sort it."}

      view
      |> form("#coding-task-window form", %{"form" => %{"from" => "plain"}})
      |> render_change()

      view |> form("#coding-task-window form", %{"form" => plain}) |> render_change()
      refute has_element?(view, "#coding-task-window", "Which factory workflow runs it")

      _html =
        view
        |> element("#coding-task-window form")
        |> render_submit(%{"form" => Map.put(plain, "workflow_id", live.id)})

      _read = render_async(view)
      assert [%{repository: nil, title: "Sort the list"}] = tasks(ctx)
      assert Ash.read!(Run, tenant: ctx.site.id, authorize?: false) == []
    end

    test "is checked for its person before its issue is read", ctx do
      connection = CodeShelf.connection!(actor: ctx.admin, tenant: ctx.site.id)
      CodeShelf.silent!()
      reader = create_user_with_permissions!([@agents], site_id: ctx.site.id)
      runner = member!(ctx, ctx.project, :runner, [@agents])
      viewer = member!(ctx, ctx.project, :viewer, [@agents, @agents <> ":write"])
      blog = create_project!([name: "Blog"], actor: ctx.admin, tenant: ctx.site.id)
      elsewhere = member!(ctx, blog, :publisher, [@agents, @agents <> ":write"])
      other = MishkaCmsCore.Test.Factory.create_site!()
      theirs = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      refusal = fn person, work ->
        attrs = %{
          project_id: ctx.project.id,
          connection_id: connection.id,
          checks: TaskChoices.usual_checks()
        }

        params = Map.merge(attrs, Map.put(work, :repository, CodeShelf.key()))

        assert {:error, error} =
                 TaskForm
                 |> Ash.Changeset.for_create(:save, params, actor: person)
                 |> Ash.create()

        {error.__struct__, Enum.map(error.errors, &{&1.__struct__, Map.get(&1, :field)})}
      end

      words = %{from: :text, title: "The feed", body: "Open it."}
      link = %{from: :link, link: "https://github.com/#{CodeShelf.key()}/issues/12"}

      for person <- [reader, viewer, elsewhere, theirs],
          work <- [%{from: :issue, issue: "12"}, link, words] do
        assert {_invalid, [{_attribute, :project_id}]} = refusal.(person, work)
      end

      # The role is there, the permission to make tasks is not.
      for work <- [%{from: :issue, issue: "12"}, link, words],
          do: assert({Ash.Error.Forbidden, _policies} = refusal.(runner, work))

      assert tasks(ctx) == []
    end

    test "is made by who may start work in its project, and offers only those projects", ctx do
      blog = create_project!([name: "Blog"], actor: ctx.admin, tenant: ctx.site.id)
      runner = member!(ctx, ctx.project, :runner, [@agents, @agents <> ":write"])
      master = create_user_with_permissions!(["*"])

      params = %{project_id: ctx.project.id, from: :plain, title: "The feed", wanted: "A line."}

      for person <- [runner, ctx.admin, master] do
        params = if person == master, do: Map.put(params, :site_id, ctx.site.id), else: params

        assert %{task: %{project_id: project_id}} =
                 TaskForm
                 |> Ash.Changeset.for_create(:save, params, actor: person)
                 |> Ash.create!()

        assert project_id == ctx.project.id
      end

      # The rule is the task's own, whoever calls it.
      assert {:error, %Ash.Error.Forbidden{}} =
               CodingTask
               |> Ash.Changeset.for_create(:add, %{project_id: blog.id, title: "The feed"},
                 actor: runner,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      offered = fn person ->
        state = %{current_user: person, defaults: %{site_id: ctx.site.id}}

        MishkaAutomation.Project
        |> Ash.Query.new()
        |> TaskChoices.own_projects(state)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.map(& &1.id)
      end

      assert offered.(runner) == [ctx.project.id]
      assert blog.id in offered.(ctx.admin) and blog.id in offered.(master)
    end

    test "is not a reader's to make", ctx do
      reader = create_user_with_permissions!([@agents], site_id: ctx.site.id)
      view = open(log_in(build_conn_for_host(), reader))
      refute has_element?(view, "[data-testid=agents-new-task]")
      _pressed = render_click(view, "task_new", %{})
      refute has_element?(view, "#coding-task-window")
    end
  end

  describe "the floor" do
    test "a card that came since the last look is tinted, the ones before it are not", ctx do
      old = task!(ctx, title: "The feed shows drafts")
      view = open(ctx.conn)
      refute has_element?(view, card(:ready, old) <> ".mk-new")

      new = task!(ctx, title: "The feed has no language")
      view = again(view)
      assert has_element?(view, card(:ready, new) <> ".mk-new")
      refute has_element?(view, card(:ready, old) <> ".mk-new")
    end

    test "a card moves as its agent works, without a reload", ctx do
      machine = paired!(ctx)
      task = task!(ctx, title: "The feed shows drafts")
      view = open(ctx.conn)
      assert has_element?(view, card(:ready, task))
      assert has_element?(view, "[data-testid=coding-now-none]")

      :erlang.trace(view.pid, true, [:receive])
      {:ok, task} = Tasks.claim(machine, task.id)
      # What is heard within two seconds of the last read is read once they are up.
      assert_receive {:trace, _view, :receive, :refresh_due}
      _read = render_async(view)
      assert has_element?(view, card(:claimed, task), "Desk")

      {:ok, task} = Tasks.progress(task, "The test fails on the feed.", :writing)
      view = again(view)
      assert has_element?(view, card(:working, task))
      refute has_element?(view, card(:claimed, task))

      now = "[data-testid=coding-now-task][data-task='#{task.id}']"
      assert has_element?(view, now, "The test fails on the feed.")
      assert has_element?(view, now, task.branch)
      assert has_element?(view, "[data-testid=coding-now-open][href='#{job(task)}']")
    end

    defp job(task), do: Routes.coding_job_path(task.id)

    test "every state has its column and its words", ctx do
      task = task!(ctx)

      for {state, column, more, said} <- [
            {:checking, :checks, %{stage: :checks, fix_round: 1}, "fix round 1 of 2"},
            {:opening, :working, %{stage: :pull_request}, "Nobody yet"},
            {:failed, :person, %{ended_at: DateTime.utc_now()}, "Needs a person"},
            {:done, :ended, %{pull_request: "https://code.test/pull/1"}, "Pull request open"},
            {:stopped, :ended, %{}, "Stopped"}
          ] do
        in_state!(task, state, more)
        assert ctx.conn |> open() |> says?(card(column, task), said), "#{state}"
      end
    end

    test "what ended before today is not on it, and a failed one stays a week", ctx do
      days = fn count -> %{ended_at: DateTime.add(DateTime.utc_now(), -count, :day)} end
      done = ctx |> task!() |> in_state!(:done, days.(2))
      failed = ctx |> task!() |> in_state!(:failed, days.(2))
      old = ctx |> task!() |> in_state!(:failed, days.(8))

      view = open(ctx.conn)
      assert has_element?(view, card(:person, failed))
      for gone <- [done, old], do: refute(has_element?(view, "[data-task='#{gone.id}']"))
    end

    test "a repository and Mine narrow it together, and the address keeps both", ctx do
      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      mine = task!(ctx, repository: "mishka-group/blog")
      theirs = task!(ctx, repository: "mishka-group/blog", actor: other)
      for _ <- 1..2, do: task!(ctx, actor: other)

      view = open(ctx.conn)

      view
      |> element("[data-testid='coding-floor-repository-mishka-group/blog']")
      |> render_click()

      for task <- [mine, theirs], do: assert(has_element?(view, card(:ready, task)))
      assert has_element?(view, "[data-column=ready] [data-testid=coding-floor-count]", "2")

      press(view, "coding-floor-mine")
      assert has_element?(view, card(:ready, mine))
      refute has_element?(view, card(:ready, theirs))
      assert_patch(view, Routes.agents_path(repo: "mishka-group/blog", mine: 1))

      again = open(ctx.conn, Routes.agents_path(repo: "mishka-group/shop", mine: 1))
      assert has_element?(again, "[data-testid=coding-floor-empty]")
      press(again, "coding-floor-all")
      assert has_element?(again, card(:ready, theirs))
      assert has_element?(again, "[data-testid=coding-floor-mine][aria-pressed=false]")
    end

    test "a full column opens and folds", ctx do
      for _ <- 1..5, do: task!(ctx)
      view = open(ctx.conn)
      cards = fn -> view |> render() |> LazyHTML.from_fragment() |> count("coding-task") end
      assert cards.() == 3

      press(view, "coding-floor-more")
      assert cards.() == 5
      press(view, "coding-floor-fewer")
      assert cards.() == 3
    end

    defp count(html, testid),
      do: html |> LazyHTML.query("[data-testid=#{testid}]") |> Enum.count()

    test "costs as many reads with twenty tasks as with one", ctx do
      machine = paired!(ctx)
      task = claimed!(ctx, machine)
      {:ok, _task} = Tasks.progress(task, "I look.", :planning)
      {_floor, few} = queries(fn -> Floor.read(ctx.admin) end)

      for _ <- 1..19, do: task!(ctx)
      {floor, many} = queries(fn -> Floor.read(ctx.admin) end)
      assert length(floor.tasks) == 20
      assert many == few
    end

    test "says how many developers are connected, each once", ctx do
      connected? = &has_element?(&1, "[data-testid=coding-pull-connected]", &2)

      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      view = open(ctx.conn)
      assert connected?.(view, "No developer connected")

      # Two machines of one person, one of them with nobody named as its owner.
      paired!(ctx, owner_id: ctx.admin.id)
      paired!(ctx, name: "Laptop")
      assert view |> again() |> connected?.("1 developer connected")

      paired!(%{ctx | admin: other}, name: "Rack")
      assert view |> again() |> connected?.("2 developers connected")
    end

    test "holds nothing of another site", ctx do
      site = MishkaCmsCore.Test.Factory.create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      project = create_project!([name: "Theirs"], actor: admin, tenant: site.id)
      theirs = task!(ctx, project_id: project.id, actor: admin, tenant: site.id)

      refute ctx.conn |> open() |> has_element?("[data-task='#{theirs.id}']")
      assert Floor.read(ctx.admin).tasks == []
    end
  end

  describe "Working now" do
    test "one of the sessions is picked", ctx do
      machine = paired!(ctx)

      [first, second] =
        for name <- ["blog", "shop"] do
          {:ok, task} =
            ctx
            |> claimed!(machine, repository: "mishka-group/#{name}", title: "Fix the #{name}")
            |> Tasks.progress("I read the #{name}.", :planning)

          task
        end

      view = open(ctx.conn)

      for task <- [first, second] do
        view |> element("[data-testid=coding-now-pick-#{task.id}]") |> render_click()
        now = "[data-testid=coding-now-task][data-task='#{task.id}']"
        assert has_element?(view, now, task.title)
        assert has_element?(view, now, "I read the")
      end
    end
  end

  test "a task with no repository is on the floor and says so", ctx do
    task = task!(ctx, title: "Sort the price list", repository: nil)
    view = open(ctx.conn)
    assert has_element?(view, "[data-task='#{task.id}']", "Sort the price list")
    assert has_element?(view, "[data-task='#{task.id}']", "No repository")
  end

  describe "what the agents ask" do
    setup ctx do
      task = claimed!(ctx, paired!(ctx), title: "The feed shows drafts")
      {:ok, request} = Ask.ask(task, push("The fix is ready."), 0)
      %{task: task, request: request}
    end

    defp push(why), do: %{what: "May I push the branch?", why: why, wants: :yes}

    defp answer_of(%{task: %{id: id, site_id: site_id}}) do
      task = Ash.get!(CodingTask, id, tenant: site_id, authorize?: false)
      {:ok, request} = Ask.ask(task, push(nil), 0)
      {request.answer, request.note}
    end

    test "is approved once, on the page", ctx do
      view = open(ctx.conn)
      assert has_element?(view, "[data-testid=coding-asks]", "One request waits for a person")
      assert has_element?(view, "[data-request='#{ctx.request.id}']", "The fix is ready.")
      assert has_element?(view, card(:person, ctx.task), "Asks you")

      press(view, "coding-ask-approve")
      assert view |> element("a", "Follow it") |> render() =~ Routes.coding_job_path(ctx.task.id)
      assert view |> again() |> has_element?("[data-testid=coding-asks-none]")
      assert answer_of(ctx) == {:approved, nil}
    end

    test "is refused with a reason, which the agent hears", ctx do
      view = open(ctx.conn)
      press(view, "coding-ask-refuse")

      view
      |> form("[data-role=admin-question] form", %{"reason" => "The Atom feed too"})
      |> render_submit()

      assert view |> again() |> has_element?("[data-testid=coding-asks-none]")
      assert answer_of(ctx) == {:rejected, "The Atom feed too"}
    end

    test "is gone here when it was answered elsewhere, and a late press says so", ctx do
      view = open(ctx.conn)
      :ok = Ask.decide(ctx.request.id, :approved, ctx.admin)
      assert view |> again() |> has_element?("[data-testid=coding-asks-none]")

      assert render_click(view, "ask_approve", %{"id" => ctx.request.id}) =~
               "does not wait for you any more"
    end

    test "for their words is answered on its card in Decisions, and a plain yes is refused",
         ctx do
      asked = %{what: "Which currency is the list in?", why: nil, wants: :words}
      task = Ash.get!(CodingTask, ctx.task.id, tenant: ctx.site.id, authorize?: false)
      {:ok, words} = Ask.ask(task, asked, 0)
      view = open(ctx.conn)
      ask = "[data-request='#{words.id}']"

      assert has_element?(view, ask <> " [data-testid=coding-ask-words]", "Answer in Decisions")
      refute has_element?(view, ask <> " [data-testid=coding-ask-approve]")
      %{id: id} = words
      %{^id => card} = Ask.cards([words], ctx.admin)

      assert has_element?(
               view,
               ask <> " [data-testid=coding-ask-words][href='#{Routes.decisions_path(card.id)}']"
             )

      assert Ask.decide(id, :approved, ctx.admin) == :none
      assert Ask.decide(id, {:rejected, "No"}, ctx.admin) == :none

      # The card says how long an answer may be, before it is typed and when it was too long.
      {:ok, page, _html} = live(ctx.conn, Routes.decisions_path(card.id))
      _read = render_async(page)
      assert render(page) =~ "In your words, at most"
      form = "[id^=question-] form, form[id^=question-]"
      long = %{"form" => %{"answer" => %{"words" => String.duplicate("a", 2001)}}}
      html = page |> form(form, long) |> render_submit()
      assert html =~ "Your answer"
      assert html =~ "characters."
      refute html =~ "__value__"
    end

    test "is shown to a reader, who answers nothing", ctx do
      reader = create_user_with_permissions!([@agents], site_id: ctx.site.id)
      view = open(log_in(build_conn_for_host(), reader))
      assert has_element?(view, "[data-testid=coding-ask]", "May I push the branch?")
      refute has_element?(view, "[data-testid=coding-ask-approve]")
      assert has_element?(view, card(:person, ctx.task), "Asks a person")

      _pressed = render_click(view, "ask_approve", %{"id" => ctx.request.id})
      assert Ask.decide(ctx.request.id, :approved, reader) == :none
      assert answer_of(ctx) == {nil, nil}
    end
  end

  test "each of the six tools says what it takes and gives", ctx do
    view = open(ctx.conn)

    for tool <- ~w(tasks.list tasks.claim tasks.context tasks.progress tasks.ask tasks.submit) do
      view |> element("[data-testid=coding-verb][data-tool='#{tool}']") |> render_click()
      assert has_element?(view, "#coding-verb-drawer", tool)
    end

    _forged = render_click(view, "verb_open", %{"tool" => "tasks.none"})
    assert has_element?(view, "[data-testid=coding-pull-command]", "/mcp/dev")
  end

  test "a master on All sites sees each task's site, and picks one for a new task", ctx do
    AdminSite.keep(ctx.master, "all")
    task = task!(ctx)
    view = open(ctx.master_conn)
    assert has_element?(view, card(:ready, task) <> " [data-role=site-label]", ctx.site.name)
    assert has_element?(view, "[data-testid=coding-pull-site]")
    refute has_element?(view, "[data-testid=coding-pull-command]")

    press(view, "agents-new-task")
    assert has_element?(view, "#coding-task-window [role=combobox][phx-value-filter=site_id]")
  end
end
