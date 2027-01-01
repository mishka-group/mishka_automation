# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.GitHubSetupTest do
  @moduledoc """
  The Setup of an Open a pull request step in the Builder, as a master and as a site admin: the
  Repository list is read from GitHub beside the page, searched and paged, a pick is in the draft,
  and a list that cannot be read says why. And the New connection form: "It may push" with the
  sentence that says what it means. Answers are written from GitHub's docs, not recorded
  (`MishkaAutomation.Test.CodeShelf`).
  """
  # serve_localhost!/1 caches the master site for the whole node; Req.Test's stub is shared with
  # the page's tasks.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.CodeShelf
  import MishkaAutomation.Test.StandInRunner, only: [runner!: 1]
  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Test.EditorSession
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log
  @picker "[id^=search-select-][id$=-repository]"

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_admin("github-setup-master@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Code"}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{
      opts: opts,
      admin: admin,
      project: project,
      connection: connection!(opts),
      conns: [log_in(build_conn_for_host(), master), log_in(build_conn_for_host(), admin)]
    }
  end

  defp builder!(ctx, conn, settings \\ %{"connection" => "Code"}, type \\ "github.pull_request") do
    draft = %{
      "meta" => %{"name" => "Hand it in"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "mode" => "in_order"}],
      "steps" => [
        %{
          "id" => "open",
          "group" => "main",
          "type" => type,
          "name" => "Open it",
          "settings" => settings
        }
      ]
    }

    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "open"))
    {view, workflow}
  end

  defp ask(view, event, params \\ %{}) do
    view |> element(@picker) |> render_hook(event, Map.put(params, "filter", "repository"))
    render_async(view)
  end

  defp type!(view, values),
    do: view |> element("#step-setup-open-form") |> render_change(%{"form" => values})

  defp listed(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(@picker <> " [role=option]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
  end

  defp settings(workflow) do
    %{document: document} = EditorSession.session(workflow)
    data = MishkaCmsBuilder.Graph.get(document, "open").data
    MishkaAutomation.Shapes.to_data(data)["settings"]
  end

  test "the repositories are listed, paged, searched and picked into the draft", ctx do
    stand!(%{
      "GET /user/repos" => fn %{query: query} ->
        case {query["per_page"], query["page"]} do
          {"20", "1"} -> for n <- 1..20, do: repository("octo-org/site-#{n}")
          {"20", "2"} -> [repository("octo-org/last")]
          {"100", "1"} -> [repository("octo-org/shop"), repository("octo-org/site-1")]
        end
      end
    })

    for conn <- ctx.conns do
      {view, workflow} = builder!(ctx, conn)
      ask(view, "relation_focus")
      assert length(listed(view)) == 20

      ask(view, "relation_load_more")
      assert length(listed(view)) == 21
      assert List.last(listed(view)) =~ "octo-org/last"

      ask(view, "relation_search", %{"value" => "SHOP"})
      assert [shop] = listed(view)
      assert shop =~ "octo-org/shop"

      ask(view, "relation_select", %{"id" => "octo-org/shop", "label" => "octo-org/shop"})
      assert %{"repository" => "octo-org/shop", "connection" => "Code"} = settings(workflow)
    end
  end

  test "a Coding agent step works on a repository of the same list, with the checks ticked",
       ctx do
    stand!(%{"GET /user/repos" => [repository("octo-org/shop")]})

    for conn <- ctx.conns do
      {view, workflow} = builder!(ctx, conn, %{"task" => "Fix the cart"}, "agent.session")
      refute has_element?(view, @picker)
      type!(view, %{"connection" => "Code"})
      assert has_element?(view, @picker)

      ask(view, "relation_focus")
      assert [shop] = listed(view)
      assert shop =~ "octo-org/shop"
      ask(view, "relation_select", %{"id" => "octo-org/shop", "label" => "octo-org/shop"})
      type!(view, %{"checks" => ["test"], "from" => "main"})

      assert %{"connection" => "Code", "repository" => "octo-org/shop", "checks" => ["test"]} =
               kept = settings(workflow)

      assert kept["from"] == "main"

      # Without a connection it works on no code.
      type!(view, %{"connection" => ""})
      refute has_element?(view, @picker)
      refute view |> render() |> unmarked() =~ "Starts from the branch"
      assert %{"checks" => []} = left = settings(workflow)
      refute left["repository"] || left["from"]
    end
  end

  test "a Coding agent step picks skills of the Library, which its card names", ctx do
    text = "---\nname: house-style\ndescription: Any answer.\n---\nEnd with the line DONE."

    %{title: "House style", files: [%{path: "SKILL.md", text: text}]}
    |> MishkaAutomation.create_skill!(ctx.opts)
    |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, ctx.opts)

    skills = "[data-testid=ai-picks-skills] "

    for conn <- ctx.conns do
      {view, workflow} = builder!(ctx, conn, %{"task" => "Name a city"}, "agent.session")
      render_async(view)
      view |> element(skills <> "[data-testid=ai-pick-add]") |> render_click()
      render_async(view)

      view
      |> element(skills <> "[data-testid=ai-pick-row][data-name='house-style']")
      |> render_click()

      render_async(view)
      assert %{"skills" => ["house-style"], "task" => "Name a city"} = settings(workflow)

      card = skills <> "[data-testid=ai-pick-card][data-name='house-style']"
      assert view |> element(card) |> render() |> unmarked() =~ "tokens with the task"
      assert has_element?(view, "[data-step=open]", words("skill: house-style"))

      # Another field that is typed leaves it, and it can be taken off.
      type!(view, %{"task" => "Name two cities"})
      assert %{"skills" => ["house-style"]} = settings(workflow)
      view |> element(skills <> "[data-testid=ai-pick-drop]") |> render_click()
      render_async(view)
      assert %{"skills" => []} = settings(workflow)
    end
  end

  test "a skill that is off, or only a draft, is not picked, and a step that names it says what a run does",
       ctx do
    made =
      for name <- ["house-style", "only-draft"], into: %{} do
        text = "---\nname: #{name}\ndescription: Any answer.\n---\nEnd with the line DONE."
        file = %{path: "SKILL.md", text: text}
        {name, MishkaAutomation.create_skill!(%{title: name, files: [file]}, ctx.opts)}
      end

    made["house-style"]
    |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, ctx.opts)
    |> MishkaAutomation.turn_skill_off!("Out of date", ctx.opts)

    skills = "[data-testid=ai-picks-skills] "
    row = skills <> "[data-testid=ai-pick-row]"
    [%{slug: shipped} | _more] = MishkaAutomation.Skills.plugins()
    card = skills <> "[data-testid=ai-pick-card]"

    for conn <- ctx.conns do
      {view, workflow} = builder!(ctx, conn, %{"task" => "Name a city"}, "agent.session")
      render_async(view)
      view |> element(skills <> "[data-testid=ai-pick-add]") |> render_click()
      render_async(view)

      assert has_element?(
               view,
               row <> "[data-name='house-style'][disabled]",
               words("Turned off in the Library: no run gets its rules")
             )

      refute has_element?(view, row <> "[data-name='only-draft']")

      # A forged press puts neither on the step.
      for name <- Map.keys(made),
          do:
            view |> element(row <> "[data-name='#{shipped}']") |> render_click(%{"name" => name})

      assert settings(workflow)["skills"] in [nil, []]

      named = %{"task" => "Name a city", "skills" => Map.keys(made)}
      {view, _workflow} = builder!(ctx, conn, named, "agent.session")
      render_async(view)

      assert has_element?(
               view,
               card <> "[data-name='house-style'] [data-testid=ai-pick-off]",
               words("the agent gets the task without these rules")
             )

      assert has_element?(
               view,
               card <> "[data-name='only-draft'] [data-testid=ai-pick-gone]",
               words("This site has no live skill of this name, so no agent gets the task.")
             )
    end
  end

  test "the checks of JavaScript take the folder of its project and the most its bundle may weigh",
       ctx do
    stand!(%{"GET /user/repos" => [repository("octo-org/shop")]})
    code = %{"task" => "Fix it", "connection" => "Code", "repository" => "octo-org/shop"}

    for conn <- ctx.conns do
      {view, workflow} = builder!(ctx, conn, code, "agent.session")
      type!(view, %{"js_folder" => "assets", "js_most_kb" => "120"})
      assert %{"js_folder" => "assets", "js_most_kb" => 120} = settings(workflow)

      type!(view, %{"connection" => ""})
      left = settings(workflow)
      refute left["js_folder"] || left["js_most_kb"]
    end
  end

  test "packs of code are offered to a step on a repository, once a server runner is there",
       ctx do
    stand!(%{"GET /user/repos" => [repository("octo-org/shop")]})
    code = %{"task" => "Fix it", "connection" => "Code", "repository" => "octo-org/shop"}

    packs = fn conn, settings, type ->
      {view, _workflow} = builder!(ctx, conn, settings, type)
      view |> element("#step-chip-checks") |> render_click()
      view |> element("[data-testid=step-checks]") |> render() |> unmarked()
    end

    for conn <- ctx.conns do
      offered = packs.(conn, code, "agent.session")
      refute offered =~ "TypeScript"
      assert offered =~ "once this site has a server runner"
    end

    runner!(ctx)

    for conn <- ctx.conns do
      offered = packs.(conn, code, "agent.session")
      assert offered =~ "Elixir" and offered =~ "JS and TypeScript"
      refute offered =~ "The packs that check code"
      offered = packs.(conn, Map.take(code, ["task"]), "agent.session")
      refute offered =~ "TypeScript"
      assert offered =~ "once this step has a repository"
      offered = packs.(conn, %{"prompt" => "Hello"}, "ai.generate")
      refute offered =~ "TypeScript" or offered =~ "The packs that check code"
    end
  end

  test "the page answers while GitHub is slow, and says that it reads", ctx do
    test = self()

    stand!(%{
      "GET /user/repos" => fn _request ->
        send(test, {:held, self()})

        receive do
          :go -> [repository()]
        end
      end
    })

    {view, _workflow} = builder!(ctx, List.last(ctx.conns))
    view |> element(@picker) |> render_hook("relation_focus", %{"filter" => "repository"})
    assert_receive {:held, github}
    assert listed(view) == ["Reading the repositories…"]

    send(github, :go)
    render_async(view)
    assert [only] = listed(view)
    assert only =~ key()
  end

  test "a list that cannot be read says why, in one line with nothing to pick", ctx do
    [_master, conn] = ctx.conns
    stand!(%{"GET /user/repos" => {401, %{"message" => "Bad credentials"}}})
    {view, _workflow} = builder!(ctx, conn)
    ask(view, "relation_focus")
    assert ["GitHub does not take this token" <> _why] = listed(view)

    refute has_element?(view, "[data-role=gervaz-relation-list] button", "Load more")

    silent!()
    {view, _workflow} = builder!(ctx, conn, %{})
    ask(view, "relation_focus")
    assert ["Pick a connection first."] = listed(view)
  end

  test "nobody reads names through a connection that is not for the workflow", ctx do
    silent!()
    [_master, conn] = ctx.conns
    other = create_project!(%{name: "Elsewhere"}, ctx.opts)

    MishkaAutomation.update_connection!(
      ctx.connection,
      %{who: :projects, project_ids: [other.id]},
      ctx.opts
    )

    {view, _workflow} = builder!(ctx, conn)
    ask(view, "relation_focus")
    assert ["This connection may not be used here."] = listed(view)
    {view, _workflow} = builder!(ctx, conn, %{"connection" => "Somebody's"})
    ask(view, "relation_focus")
    assert ["This connection is not one you may choose here."] = listed(view)
  end

  test "the New connection form says what \"It may push\" means, and saves it off", ctx do
    typed = %{
      "form" => %{
        "name" => "Our code",
        "kind" => "github",
        "base_url" => base(),
        "secret" => token(),
        "ends_in" => "never"
      }
    }

    [master, admin] = ctx.conns

    for conn <- [master, admin] do
      {:ok, view, _html} = live(conn, Routes.settings_path("connections"))
      render_async(view)
      view |> element("[data-testid=settings-connections-new]") |> render_click()
      refute has_element?(view, "#connection-window", "It may push")

      html = view |> form("#connection-window form") |> render_change(typed)
      assert html =~ "It may push"
      assert html =~ "a token that can change the code itself is taken too"
    end

    {:ok, view, _html} = live(admin, Routes.settings_path("connections"))
    render_async(view)
    view |> element("[data-testid=settings-connections-new]") |> render_click()
    view |> form("#connection-window form") |> render_change(typed)
    view |> form("#connection-window form") |> render_submit(typed)
    refute render(view) =~ token()

    assert %{kind: "github", options: %{"may_push" => false}} =
             ctx.opts
             |> MishkaAutomation.list_connections!()
             |> Enum.find(&(unmarked(to_string(&1.name)) == "Our code"))
  end
end
