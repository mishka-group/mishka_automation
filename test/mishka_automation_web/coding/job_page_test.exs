# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.JobPageTest do
  @moduledoc """
  The page of one coding task (#70): what each state offers and what its buttons do, the conversation
  with its agent, what the agent asked, and what a reader, a master and another site see of it. Its
  changes and checks are in `MishkaAutomationWeb.Coding.ChecksTest`.
  """

  # The hub counts its calls on a table of the node, and the page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Dev.Generator,
    only: [generate: 1, coding_machine: 1, coding_message: 1, coding_task: 1, project_member: 1]

  import MishkaAutomation.Test.Case, only: [queries: 1]
  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.CodeShelf, only: [connection!: 2]
  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]
  import MishkaAutomation.Test.Knowledge, only: [memory!: 1]
  import MishkaAutomation.Test.StandInAgent, only: [hour!: 2]
  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]

  alias MishkaAutomation.Coding.{Job, Machines, Opening, Tasks}
  alias MishkaAutomation.Coding.Tasks.Ask
  alias MishkaAutomation.{CodingMachine, CodingMessage, CodingTask, People}
  alias MishkaAutomationWeb.Coding.JobHead
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @agents "admin:dashboard:automation:agents"

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    ctx = %{site: site, admin: admin, project: project}

    %{
      admin: admin,
      project: project,
      conn: log_in(build_conn_for_host(), admin),
      desk: desk!(ctx)
    }
  end

  defp desk!(ctx, opts \\ []) do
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

  defp claimed!(ctx, opts \\ []) do
    {:ok, task} = Tasks.claim(ctx.desk, task!(ctx, opts).id)
    task
  end

  defp skill!(ctx, name, title) do
    text = "---\nname: #{name}\ndescription: Any answer.\n---\nEnd with the line DONE."
    by = [actor: ctx.admin, tenant: ctx.site.id]

    %{title: title, files: [%{path: "SKILL.md", text: text}]}
    |> MishkaAutomation.create_skill!(by)
    |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, by)
  end

  test "says which skills its agent has, and the version, to an admin and to a master", ctx do
    skill!(ctx, "house-style", "House style")
    skill!(ctx, "short-words", "Short words")
    with_skills = task!(ctx, skill_names: ["house-style", "short-words"])
    plain = task!(ctx)

    for conn <- [ctx.conn, ctx.master_conn] do
      {:ok, view, _html} = live(conn, Routes.coding_job_path(with_skills.id))
      _read = render_async(view)

      for {slug, said} <- [
            {"house-style", "House style, version 1"},
            {"short-words", "Short words, version 1"}
          ] do
        chip = "[data-testid=job-facts] [data-testid=job-skill][href*='/skills/#{slug}?site=']"
        assert view |> element(chip) |> render() |> unmarked() =~ said
      end

      {:ok, view, _html} = live(conn, Routes.coding_job_path(plain.id))
      _read = render_async(view)
      refute has_element?(view, "[data-testid=job-skill]")
    end
  end

  test "lists the lessons its agent is told, ten first, each a link to its note", ctx do
    at = %{site: ctx.site, site_admin: ctx.admin, memory: memory!(ctx.site)}

    lesson = fn text ->
      note!(at,
        title: text,
        text: text,
        kind: :lesson,
        scope: :project,
        project_id: ctx.project.id,
        actor: ctx.admin
      )
    end

    for n <- 1..11, do: lesson.("Rule #{n}.")
    last = lesson.("Name test files after the module they test.")
    task = task!(ctx)
    row = "[data-testid=job-facts] [data-testid=job-lesson]"

    for conn <- [ctx.conn, ctx.master_conn] do
      {:ok, view, _html} = live(conn, Routes.coding_job_path(task.id))
      _read = render_async(view)

      said =
        view |> element(row <> ":has(a[href$='/notes/#{last.id}'])") |> render() |> unmarked()

      assert said =~ "Name test files after the module they test."
      assert said =~ "Version 1, this project."
      refute has_element?(view, "#job-lessons-rest a[href$='/notes/#{last.id}']")
      assert view |> element("#job-lessons-rest") |> render() =~ "Rule 1."
      assert view |> element("#job-lessons-all") |> render() |> unmarked() =~ "Show all 12"
    end

    {:ok, _old} =
      MishkaAutomation.Scope.update(last, :make_old, %{why: "No longer so."}, ctx.admin)

    {:ok, view, _html} = live(ctx.conn, Routes.coding_job_path(task.id))
    _read = render_async(view)

    assert view |> element(row <> ":has(a[href$='/notes/#{last.id}'])") |> render() =~
             "its agent is not told it"

    reader = member!(ctx, ctx.project, :viewer, [@agents])

    {:ok, view, _html} =
      live(log_in(build_conn_for_host(), reader), Routes.coding_job_path(task.id))

    _read = render_async(view)
    assert has_element?(view, "[data-testid=job-facts]")
    refute has_element?(view, "[data-testid=job-lesson]")
  end

  # What the checks decide, without a round of them.
  defp failed!(ctx, opts \\ []) do
    ctx
    |> claimed!(opts)
    |> Ash.Seed.update!(%{
      state: :failed,
      stage: :checks,
      fix_round: 2,
      ended_at: DateTime.utc_now()
    })
  end

  defp now(%{id: id, site_id: site_id}),
    do: Ash.get!(CodingTask, id, tenant: site_id, authorize?: false)

  defp open(conn, task, tab \\ nil) do
    {:ok, view, _html} = live(conn, Routes.coding_job_path(task.id, tab))
    view
  end

  # The page reads at once, as it does every minute; the tests of what it hears wait for that itself.
  defp again(view) do
    send(view.pid, :coding_look_again)
    _read = render(view)
    view
  end

  # Without the marks that keep a value apart in a text of another direction.
  defp plain(html), do: String.replace(html, ["\u2068", "\u2069"], "")
  defp says?(view, selector, words), do: view |> element(selector) |> render() |> plain() =~ words
  defp one(testid), do: "[data-testid=#{testid}]"
  defp press(view, testid), do: view |> element(one(testid)) |> render_click()

  defp yes(view), do: view |> form("[data-role=gervaz-question] form") |> render_submit()

  defp answer(view, reason) do
    view
    |> form("[data-role=admin-question] form", %{"reason" => reason})
    |> render_submit()
  end

  # Undo is a message the toast sends to the page; the next render follows it.
  defp undo(view) do
    view |> element("button", "Undo") |> render_click()
    render(view)
  end

  defp buttons(view) do
    for testid <- ~w(job-approve job-refuse job-words job-give job-take job-again job-stop),
        has_element?(view, one(testid)),
        do: testid
  end

  describe "a task nobody has" do
    test "is taken by a runner itself, or says why the runner cannot", ctx do
      Ash.Seed.update!(ctx.desk, %{unpaired_at: DateTime.utc_now()})
      box = ready_machine!(ctx, name: "Linuxbox")
      task = task!(ctx, title: "The feed shows drafts")

      view = open(ctx.conn, task)
      assert says?(view, one("job-banner"), "Linuxbox takes it by itself in a few seconds.")
      refute says?(view, one("job-banner"), "through the hub")

      Ash.Seed.update!(box, %{programs: []})
      view = open(ctx.conn, task)
      assert says?(view, one("job-banner"), "The machine Linuxbox is not ready.")

      assert has_element?(
               view,
               one("job-banner") <> " a[href='#{Routes.machine_path(box.id)}']",
               "Open the machine"
             )
    end

    test "is given to one agent on one machine, and no other may take it", ctx do
      task = task!(ctx, title: "The feed shows drafts")
      other = desk!(ctx, name: "Laptop")
      view = open(ctx.conn, task)

      assert buttons(view) == ~w(job-give job-stop)

      assert has_element?(
               view,
               "[data-testid=job-banner][data-state=ready]",
               "Nobody took it yet"
             )

      press(view, "job-give")

      view
      |> form("#job-form-window form", %{"form" => %{"agent" => "claude_code"}})
      |> render_submit(%{"form" => %{"machine_id" => ctx.desk.id}})

      refute has_element?(view, "#job-form-window")
      assert %{state: :ready, agent: "claude_code"} = given = now(task)
      assert given.machine_id == ctx.desk.id
      assert says?(view, one("job-banner"), "It waits for Desk")
      assert has_element?(view, one("job-log"), "A person gave it to one agent")

      assert {:error, _why} = Tasks.claim(other, task.id)
      assert {:ok, _task} = Tasks.claim(ctx.desk, task.id)
    end

    test "opens on the agent a machine of its project runs, when none was named", ctx do
      blog = create_project!([name: "Blog"], actor: ctx.admin, tenant: ctx.site.id)

      [name: "Rack", agent: "opencode", project_ids: [blog.id]]
      |> Keyword.merge(actor: ctx.admin, tenant: ctx.site.id)
      |> coding_machine()
      |> generate()
      |> Ash.Seed.update!(%{paired_at: DateTime.utc_now()})

      picked = fn task ->
        view = open(ctx.conn, task)
        press(view, "job-give")

        view
        |> element("#job-form-window form")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("input[name='form[agent]'][checked]")
        |> LazyHTML.attribute("value")
      end

      assert picked.(task!(ctx, project_id: blog.id)) == ["opencode"]
      assert picked.(task!(ctx, project_id: blog.id, agent: "codex")) == ["codex"]
      assert picked.(task!(ctx)) == ["claude_code"]
    end

    test "empties the machine that was picked when another agent is picked", ctx do
      view = open(ctx.conn, task!(ctx))
      press(view, "job-give")
      form = form(view, "#job-form-window form", %{"form" => %{"agent" => "claude_code"}})
      _html = render_change(form)
      pick = %{"filter" => "machine_id", "id" => ctx.desk.id, "label" => "Desk"}
      picked = "#job-form-window [name=machine_id][value='#{ctx.desk.id}']"

      view
      |> element("#job-form-window [id^=search-select-][id$=-machine_id]")
      |> render_hook("relation_select", pick)

      assert has_element?(view, picked)

      view
      |> form("#job-form-window form", %{"form" => %{"agent" => "opencode"}})
      |> render_change(%{"_target" => ["form", "agent"]})

      refute has_element?(view, picked)
    end

    test "is not given to a machine its project may not use", ctx do
      task = task!(ctx)
      other = create_project!([name: "Blog"], actor: ctx.admin, tenant: ctx.site.id)
      closed = desk!(ctx, name: "Laptop", project_ids: [other.id])
      view = open(ctx.conn, task)
      press(view, "job-give")

      said =
        view
        |> form("#job-form-window form", %{"form" => %{"agent" => "claude_code"}})
        |> render_submit(%{"form" => %{"machine_id" => closed.id}})

      assert said =~ "may not send work to this machine"
      assert %{machine_id: nil, agent: nil} = now(task)
    end

    test "says which project no machine works for, with the way to change it", ctx do
      named = [actor: ctx.admin, tenant: ctx.site.id]
      commerce = create_project!([name: "Commerce"], named)
      task = task!(ctx, project_id: commerce.id)
      view = open(ctx.conn, task)
      says = "No paired machine that can take it works for the project &quot;Commerce&quot;."

      assert says?(view, one("job-banner"), says)
      refute says?(view, one("job-banner"), "may claim it")
      settings = Routes.machine_path(ctx.desk.id, "settings")
      assert has_element?(view, one("job-fix") <> "[href='#{settings}']", "Desk")

      reader = create_user_with_permissions!([@agents], site_id: ctx.site.id)
      view = open(log_in(build_conn_for_host(), reader), task)
      assert says?(view, one("job-banner"), "that can take it works for its project")
      refute render(view) =~ "Commerce"
      refute has_element?(view, one("job-fix"))

      {:ok, _open} =
        CodingMachine.change(ctx.desk, :edit, %{project_ids: [commerce.id]}, ctx.admin)

      refute says?(open(ctx.conn, task), one("job-banner"), "Commerce")
    end

    test "that somebody took meanwhile is not given any more, and the window says so", ctx do
      task = task!(ctx)
      view = open(ctx.conn, task)
      press(view, "job-give")
      {:ok, _task} = Tasks.claim(ctx.desk, task.id)

      assert view
             |> form("#job-form-window form", %{"form" => %{"agent" => "codex"}})
             |> render_submit() =~ "The task changed meanwhile"

      assert %{state: :claimed, agent: nil} = now(task)
    end
  end

  describe "a task an agent has" do
    test "is freed after a question, and Undo keeps it for the machine it had", ctx do
      task = claimed!(ctx)
      view = open(ctx.conn, task)
      assert buttons(view) == ~w(job-stop)
      assert says?(view, one("job-banner"), "Desk")

      press(view, "job-banner-act")
      yes(view)
      assert %{state: :ready, machine_id: nil} = now(task)
      assert has_element?(view, "[data-testid=job-banner][data-state=ready]")

      undo(view)
      assert %{state: :ready, machine_id: machine_id} = now(task)
      assert machine_id == ctx.desk.id
      assert says?(view, one("job-banner"), "It waits for Desk")
    end

    test "shows what its agent does as it does it", ctx do
      task = claimed!(ctx)
      view = open(ctx.conn, task)
      {:ok, _task} = Tasks.progress(task, "Reading the feed module", :planning)
      _heard = render(view)
      view = again(view)

      assert has_element?(view, "[data-testid=job-banner]", "Reading the feed module")
      assert has_element?(view, "[data-testid=job-progress][aria-valuenow='1']")
      assert has_element?(view, one("job-log"), "Reading the feed module")
    end

    test "is stopped with a reason, and Undo lets it go on", ctx do
      task = claimed!(ctx)
      view = open(ctx.conn, task)
      press(view, "job-stop")
      answer(view, "The issue was fixed by hand")

      assert %{state: :stopped, stopped_why: "The issue was fixed by hand"} = now(task)
      assert buttons(view) == ~w(job-again)
      assert has_element?(view, one("job-banner"), "The issue was fixed by hand")

      undo(view)
      assert %{state: :claimed, stopped_why: nil} = now(task)
    end

    test "without a repository is stopped with no word of a branch", ctx do
      for {repository, kept} <- [
            {nil, "Its log is kept"},
            {"mishka-group/shop", "Its branch and its log are kept"}
          ] do
        view = open(ctx.conn, claimed!(ctx, repository: repository))
        press(view, "job-stop")
        assert view |> element("[data-role=admin-question]") |> render() |> plain() =~ kept
      end
    end

    test "that is stopped starts again on the same branch", ctx do
      task = claimed!(ctx)
      {:ok, _task} = CodingTask.change(task, :stop, %{why: "Not now"}, ctx.admin)
      view = open(ctx.conn, task)
      press(view, "job-again")
      view |> form("#job-form-window form") |> render_submit()
      assert %{state: :ready, branch: branch} = now(task)
      assert branch == task.branch
      assert Tasks.unread(task) == []
    end

    test "that is stopped starts again with a hint, when there is one to give", ctx do
      task = claimed!(ctx)
      {:ok, _task} = CodingTask.change(task, :stop, %{why: "Not now"}, ctx.admin)
      view = open(ctx.conn, task)
      press(view, "job-banner-act")

      view
      |> form("#job-form-window form", %{"form" => %{"hint" => "Start with the feed"}})
      |> render_submit()

      assert %{state: :ready} = task = now(task)
      assert Tasks.unread(task) == ["Start with the feed"]
    end

    test "is freed or taken over once its agent is silent, whatever it was doing", ctx do
      for doing <- [nil, :planning, :writing] do
        task = claimed!(ctx)
        if doing, do: {:ok, _task} = Tasks.progress(task, "Reading", doing)
        view = open(ctx.conn, task)
        assert buttons(view) == ~w(job-stop)
        assert has_element?(view, one("job-banner-act")) == is_nil(doing)

        Ash.Seed.update!(now(task), %{
          last_call_at: DateTime.add(DateTime.utc_now(), -15, :minute)
        })

        view = open(ctx.conn, task)
        assert buttons(view) == ~w(job-take job-stop)
        assert says?(view, one("job-banner"), "so nothing moves")

        press(view, "job-banner-act")
        yes(view)
        assert %{state: :ready, machine_id: nil} = now(task)
      end
    end
  end

  describe "the step of a workflow" do
    test "is stopped for good, since its run goes on without it", ctx do
      step = ctx |> claimed!() |> Ash.Seed.update!(%{kind: :step})
      view = open(ctx.conn, step)
      press(view, "job-stop")
      assert render(view) =~ "a stop cannot be taken back"
      answer(view, "Not needed")

      assert %{state: :stopped} = stopped = now(step)
      assert buttons(view) == []
      refute has_element?(view, one("job-banner-act"))
      assert has_element?(view, one("job-banner"), "it can't start again here")
      refute has_element?(view, "button", "Undo")
      assert {:error, _over} = CodingTask.change(stopped, :again, %{}, ctx.admin)
      assert {:error, _over} = CodingTask.change(stopped, :undo_stop, %{}, ctx.admin)
    end

    test "that failed offers no new attempt", ctx do
      step = ctx |> failed!() |> Ash.Seed.update!(%{kind: :step})
      view = open(ctx.conn, step)
      refute has_element?(view, one("job-banner-act"))
      assert has_element?(view, one("job-step-over"))
    end
  end

  describe "a task that failed" do
    test "starts again with a hint, which its next agent reads first", ctx do
      task = failed!(ctx)
      view = open(ctx.conn, task)
      assert buttons(view) == ~w(job-take)
      assert says?(view, one("job-banner"), "It stopped after 2 fix rounds")

      press(view, "job-banner-act")
      form = form(view, "#job-form-window form", %{"form" => %{"hint" => "  "}})
      assert render_submit(form) =~ "Say what it should know this time."

      view
      |> form("#job-form-window form", %{
        "form" => %{"hint" => "Only in lists", "next" => "codex"}
      })
      |> render_submit()

      assert %{state: :ready, agent: "codex", fix_round: 0} = task = now(task)
      assert ["Only in lists"] = Tasks.unread(task)
    end

    test "is taken over by a person", ctx do
      task = failed!(ctx)
      view = open(ctx.conn, task)
      press(view, "job-take")
      assert render(view) =~ "with everything it tried"
      yes(view)

      assert %{state: :stopped, taken_over: true} = now(task)
      assert has_element?(view, one("job-banner"), "goes on with it by hand")
    end
  end

  describe "the conversation" do
    test "takes a person's words to the agent, which reads them once at its next call", ctx do
      task = claimed!(ctx)
      view = open(ctx.conn, task, "talk")
      form = form(view, "[data-testid=job-say] form", %{"form" => %{"say" => ""}})
      assert render_submit(form) =~ "Write something first."

      view
      |> form("[data-testid=job-say] form", %{"form" => %{"say" => "Also check the Atom feed"}})
      |> render_submit()

      mine = "[data-testid=job-said][data-side=person]"
      assert has_element?(view, mine, "Also check the Atom feed")
      assert says?(view, mine, "not read yet")

      assert ["Also check the Atom feed"] = Tasks.unread(task)
      assert Tasks.unread(task) == []
      refute view |> again() |> says?(mine, "not read yet")
    end

    test "offers no field while nobody has the task", ctx do
      view = open(ctx.conn, task!(ctx), "talk")
      refute has_element?(view, one("job-say-send"))
      assert has_element?(view, one("job-say-note"), "when an agent holds the task")
      assert has_element?(view, one("job-talk-none"))
    end

    test "shows the latest, and the earlier ones when asked", ctx do
      task = claimed!(ctx)

      task =
        Enum.reduce(1..32, task, fn number, task ->
          {:ok, task} = Tasks.progress(task, "Step #{number} done", :writing)
          task
        end)

      view = open(ctx.conn, task, "talk")
      assert has_element?(view, one("job-said"), "Step 32 done")
      refute has_element?(view, one("job-said"), "Desk took it")
      press(view, "job-earlier")
      assert has_element?(view, one("job-said"), "Step 1 done")
      refute has_element?(view, one("job-earlier"))
    end
  end

  describe "what its agent asks" do
    setup ctx do
      task = claimed!(ctx)
      asked = %{what: "May I push the branch?", why: "The fix is ready.", wants: :yes}
      {:ok, request} = Ask.ask(task, asked, 0)
      %{task: task, request: request}
    end

    defp answer_of(ctx) do
      asked = %{what: "May I push the branch?", why: nil, wants: :yes}
      {:ok, request} = ctx.task |> now() |> Ask.ask(asked, 0)
      {request.answer, request.note}
    end

    test "is approved from the head", ctx do
      view = open(ctx.conn, ctx.task)
      assert buttons(view) == ~w(job-approve job-refuse job-stop)
      assert says?(view, one("job-banner"), "It asks: May I push the branch?")
      press(view, "job-approve")
      refute has_element?(view, one("job-approve"))
      assert answer_of(ctx) == {:approved, nil}
    end

    test "is refused from its drawer on Approvals, with a reason", ctx do
      view = open(ctx.conn, ctx.task, "approvals")
      assert has_element?(view, one("job-request"), "Waits for a person")
      press(view, "job-request")
      assert has_element?(view, "#job-request-drawer", "The fix is ready.")
      press(view, "job-request-refuse")
      answer(view, "The Atom feed too")

      assert has_element?(view, one("job-request"), "Refused")
      assert has_element?(view, "#job-request-drawer", "The Atom feed too")
      refute has_element?(view, one("job-request-approve"))
      assert answer_of(ctx) == {:rejected, "The Atom feed too"}
    end

    test "for a person's words leads to its card in Decisions", ctx do
      asked = %{what: "Which currency?", why: nil, wants: :words}
      {:ok, _request} = ctx.task |> now() |> Ask.ask(asked, 0)
      :ok = Ask.decide(ctx.request.id, :approved, ctx.admin)
      view = open(ctx.conn, ctx.task)
      assert buttons(view) == ~w(job-words job-stop)
      assert view |> element(one("job-words")) |> render() =~ "/decisions"
    end

    test "is shown with every answer it can have, in the list and in its drawer", ctx do
      %{constraints: kept} = Ash.Resource.Info.attribute(CodingMessage, :answer)

      cases = for answer <- [nil | kept[:one_of]], wants <- [:yes, :words], do: {answer, wants}

      Enum.reduce(cases, ctx.request, fn {answer, wants}, request ->
        kept = Ash.Seed.update!(request, %{answer: answer, wants: wants, note: "Euro, please."})
        view = open(ctx.conn, ctx.task, "approvals")
        press(view, "job-request")
        assert has_element?(view, "#job-request-drawer", "Euro, please.")
        assert has_element?(view, "#job-request-drawer", "This one call") == (wants == :yes)
        kept
      end)
    end

    test "is shown to a reader, who may answer nothing", ctx do
      reader = create_user_with_permissions!([@agents], site_id: ctx.site.id)
      view = open(log_in(build_conn_for_host(), reader), ctx.task, "approvals")
      assert buttons(view) == []
      assert has_element?(view, one("job-request"), "May I push the branch?")
      _pressed = render_click(view, "ask_approve", %{"id" => ctx.request.id})
      assert answer_of(ctx) == {nil, nil}
    end
  end

  test "a task is shown in every state it can have", ctx do
    task = claimed!(ctx)
    %{constraints: kept} = Ash.Resource.Info.attribute(CodingTask, :state)

    cases = for state <- kept[:one_of], kind <- [:factory, :step], do: {state, kind}

    Enum.reduce(cases, task, fn {state, kind}, task ->
      kept = Ash.Seed.update!(task, %{state: state, kind: kind})
      assert ctx.conn |> open(kept) |> has_element?(one("coding-stages"))
      kept
    end)
  end

  test "a task with no repository has the stages it goes through, and no others", ctx do
    task = claimed!(ctx, repository: nil, title: "Sort the price list")
    {:ok, task} = Tasks.progress(task, "Reading the list", :planning)
    view = open(ctx.conn, task)

    names = fn view ->
      view
      |> element(one("coding-stages"))
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=coding-stage]")
      |> LazyHTML.attribute("data-step")
    end

    assert names.(view) == ["run", "todo"]
    assert has_element?(view, one("job-pill"), "Planning")
    assert has_element?(view, one("job-progress") <> "[aria-valuemax='2']")

    for words <- ["reproduces the bug", "Only checks on the server", "a person says yes"],
        do: refute(render(view) =~ words)

    {:ok, _task} = Tasks.hand_in(task, %{answer: "Done", output: nil, files: []}, "Handed in")
    assert ctx.conn |> open(task) |> names.() == ["done", "done"]
  end

  test "its trail ends with the repository, or the task's own name when it has none", ctx do
    assert ctx.conn
           |> open(claimed!(ctx, repository: "acme/shop"))
           |> says?(one("page-trail"), "shop")

    plain = claimed!(ctx, repository: nil, title: "Sort the price list")
    assert ctx.conn |> open(plain) |> says?(one("page-trail"), "Sort the price list")
  end

  test "a task with no repository shows what its agent handed in", ctx do
    task =
      claimed!(ctx,
        repository: nil,
        title: "Sort the price list",
        body: "By price.",
        input: %{"publish_at" => nil}
      )

    assert ctx.conn |> open(task) |> render() =~ "&quot;publish_at&quot;: null"

    {:ok, _task} =
      Tasks.hand_in(
        task,
        %{
          answer: "Sorted by price.",
          output: %{"rows" => 12, "note" => nil},
          files: [%{name: "prices.csv", text: "name,price"}]
        },
        "It handed its work in"
      )

    view = open(ctx.conn, task)
    assert has_element?(view, "[data-testid=job-banner][data-state=done]", "Done")
    assert buttons(view) == []
    handed = one("job-handed-in")
    assert has_element?(view, handed, "Sorted by price.")
    assert view |> element(handed) |> render() =~ "rows"
    assert view |> element(handed) |> render() =~ "&quot;note&quot;: null"
    assert has_element?(view, handed, "name,price")
    refute has_element?(view, one("job-workspace"))
  end

  describe "a task whose pull request was approved" do
    test "shows how its branch is pushed, and who does it", ctx do
      connection!([actor: ctx.admin, tenant: ctx.site.id], %{name: "Code"})
      task = ctx |> claimed!() |> Ash.Seed.update!(%{state: :opening, stage: :pull_request})
      view = open(ctx.conn, task)

      assert has_element?(view, one("job-banner") <> "[data-state=opening]")
      assert says?(view, one("job-banner"), "Its branch may be pushed now")
      assert says?(view, one("job-banner"), "Desk")
      assert says?(view, one("job-banner"), "git push https://")
      assert says?(view, one("job-banner"), "#{task.branch}:refs/heads/#{task.branch}")
      refute "job-free" in buttons(view)

      Ash.Seed.update!(task, %{outside: true})
      assert ctx.conn |> open(task) |> says?(one("job-banner"), "a person pushes it")
    end

    test "says what the runner of its machine does, and lets a person ask again", ctx do
      connection!([actor: ctx.admin, tenant: ctx.site.id], %{name: "Code"})
      Ash.Seed.update!(ctx.desk, %{kind: :runner})

      task =
        ctx
        |> claimed!()
        |> Ash.Seed.update!(%{
          state: :opening,
          stage: :pull_request,
          asked_at: DateTime.utc_now()
        })

      pusher = one("job-pusher")
      assert ctx.conn |> open(task) |> says?(pusher, "Desk may not push to #{task.repository}")

      {:ok, address} = Opening.address(task)
      Ash.Seed.update!(ctx.desk, %{pushes: [address]})
      view = open(ctx.conn, task)
      assert says?(view, pusher, "Desk pushes the branch in a moment")
      refute has_element?(view, one("job-push-again"))

      Ash.Seed.update!(task, %{push: :failed, push_why: "The branch holds something else."})
      view = open(ctx.conn, task)
      assert says?(view, pusher, "could not push it: The branch holds something else.")
      view |> element(one("job-push-again")) |> render_click()
      assert says?(view, pusher, "Desk pushes the branch in a moment")
      assert now(task).push == nil
    end

    test "says why there is no command", ctx do
      task = ctx |> claimed!() |> Ash.Seed.update!(%{state: :opening, stage: :pull_request})
      assert ctx.conn |> open(task) |> says?(one("job-push-missing"), "no connection")
    end

    test "says that none was opened, and why", ctx do
      task = failed!(ctx)
      Ash.Seed.update!(task, %{stage: :pull_request, stopped_why: "Nobody pushed it in time."})
      view = open(ctx.conn, task)
      assert says?(view, one("job-banner"), "No pull request was opened")
      assert says?(view, one("job-banner"), "Nobody pushed it in time.")
    end
  end

  test "it names the addresses its sandbox may not reach", ctx do
    task = task!(ctx)
    refute has_element?(open(ctx.conn, task), one("job-refused"))

    refused = [
      %{"what" => "host", "name" => "docs.test", "times" => 2},
      %{"what" => "host", "name" => "files.test", "times" => 1},
      %{"what" => "model", "name" => "another-model", "times" => 1}
    ]

    task
    |> Ash.Changeset.for_update(:told, %{tried: %{"refused" => refused}},
      tenant: task.site_id,
      authorize?: false
    )
    |> Ash.update!()

    said = ctx.conn |> open(task) |> element(one("job-refused")) |> render()
    assert said =~ "docs.test, files.test"
    refute said =~ "another-model"
  end

  test "work from outside says why it waits, and then who gave it to which machine", ctx do
    task =
      task!(ctx, outside: true, body: "Fix the feed.", source: "https://code.test/shop/pull/7")

    view = open(ctx.conn, task)
    assert says?(view, one("job-banner"), "waits for a machine with a strict sandbox")
    refute has_element?(view, one("job-vouched"))

    view |> element(one("job-give")) |> render_click()

    window = view |> element("#job-form-window") |> render() |> unmarked()
    assert window =~ "your yes for this one task"
    assert window =~ "Name the machine"
    refute window =~ "any machine with this agent"
    assert view |> element(one("job-give-work")) |> render() =~ task.body
    assert has_element?(view, one("job-give-source") <> "[href='#{task.source}']")

    assert view |> element("#job-form-window form") |> render_submit() |> unmarked() =~
             "name the machine that may take it"

    assert %{agent: nil, vouched_at: nil} = now(task)

    {:ok, _given} = CodingTask.change(task, :give, %{machine_id: ctx.desk.id}, ctx.master)
    view = open(ctx.conn, task)
    assert says?(view, one("job-vouched"), "A master gave it to Desk")
    refute render(view) =~ to_string(ctx.master.email)
  end

  test "a source is a link only when it is a web address", ctx do
    link = task!(ctx, source: "https://code.test/shop/pull/7")
    assert has_element?(open(ctx.conn, link), one("job-work-link") <> "[rel~=noopener]")
    refute has_element?(open(ctx.conn, task!(ctx)), one("job-work-link"))

    for unsafe <- ["javascript:alert(1)", "http://code.test/7", "//evil.test", nil],
        do: refute(JobHead.web?(unsafe))
  end

  test "a reader sees all of it and changes nothing, also with a forged press", ctx do
    task = claimed!(ctx)
    reader = create_user_with_permissions!([@agents], site_id: ctx.site.id)
    view = open(log_in(build_conn_for_host(), reader), task, "talk")
    assert buttons(view) == []
    refute has_element?(view, one("job-banner-act"))
    refute has_element?(view, one("job-say"))

    for {event, params} <- [
          {"job_stopped", %{"reason" => "No"}},
          {"job_freed", %{}},
          {"job_taken", %{}},
          {"job_open", %{"part" => "again"}},
          {"job_open", %{"part" => "give"}}
        ],
        do: render_click(view, event, params)

    refute has_element?(view, "#job-form-window")
    assert %{state: :claimed} = now(task)
  end

  describe "who made a task" do
    test "is a link only for a reader who may open the person's page, and never for a master",
         ctx do
      viewer = member!(ctx, ctx.project, :viewer, [@agents])
      mine = task!(ctx)
      theirs = task!(ctx, actor: AdminSite.acting(ctx.master, ctx.site.id))
      maker = one("job-maker")

      page = open(ctx.conn, mine)
      assert has_element?(page, maker <> "[href='#{Routes.person_path(ctx.admin.id)}']")

      reader = open(log_in(build_conn_for_host(), viewer), mine)
      assert element(reader, maker) |> render() =~ People.display(ctx.admin)
      refute has_element?(reader, maker <> "[href]")

      for conn <- [ctx.conn, log_in(build_conn_for_host(), viewer)] do
        page = open(conn, theirs)
        assert element(page, maker) |> render() =~ "A master"
        refute has_element?(page, maker <> "[href]")
      end
    end
  end

  describe "who may have an agent or a machine work" do
    @writes [@agents, @agents <> ":write"]

    setup ctx do
      blog = create_project!([name: "Blog"], actor: ctx.admin, tenant: ctx.site.id)

      %{
        runner: member!(ctx, ctx.project, :runner, @writes),
        viewer: member!(ctx, ctx.project, :viewer, @writes),
        stranger: member!(ctx, blog, :publisher, @writes)
      }
    end

    test "is a person whose role in its project may start work", ctx do
      opening = %{state: :opening, push: :failed, push_why: "No key."}

      for {action, params, task} <- [
            {:give, %{machine_id: ctx.desk.id}, task!(ctx)},
            {:again, %{}, failed!(ctx)},
            {:check_again, %{}, failed!(ctx)},
            {:push_again, %{}, ctx |> claimed!() |> Ash.Seed.update!(opening)}
          ] do
        for person <- [ctx.viewer, ctx.stranger],
            do:
              assert(
                {:error, %Ash.Error.Forbidden{}} = CodingTask.change(task, action, params, person)
              )

        assert now(task).state == task.state
        assert {:ok, _changed} = CodingTask.change(task, action, params, ctx.runner)
      end

      add = fn person ->
        CodingTask
        |> Ash.Changeset.for_create(:add, %{project_id: ctx.project.id, title: "The feed"},
          actor: person,
          tenant: ctx.site.id
        )
        |> Ash.create()
      end

      for person <- [ctx.viewer, ctx.stranger],
          do: assert({:error, %Ash.Error.Forbidden{}} = add.(person))

      assert {:ok, _made} = add.(ctx.runner)
    end

    test "is nobody more than who may stop it: that asks for no role", ctx do
      for person <- [ctx.viewer, ctx.stranger] do
        assert {:ok, %{state: :ready}} = CodingTask.change(claimed!(ctx), :free, %{}, person)

        assert {:ok, %{state: :stopped}} =
                 CodingTask.change(claimed!(ctx), :take_over, %{}, person)

        assert {:ok, stopped} = CodingTask.change(task!(ctx), :stop, %{why: "Not now"}, person)
        assert {:ok, %{state: :ready}} = CodingTask.change(stopped, :undo_stop, %{}, person)
      end
    end

    test "sees the buttons, and another person only those that stop it", ctx do
      ready = task!(ctx)
      failed = failed!(ctx, repository: "acme/shop")
      runner = log_in(build_conn_for_host(), ctx.runner)
      viewer = log_in(build_conn_for_host(), ctx.viewer)

      assert runner |> open(ready) |> buttons() == ["job-give", "job-stop"]
      assert runner |> open(failed) |> has_element?(one("job-banner-act"))
      assert runner |> open(failed, "checks") |> has_element?(one("job-checks-again"))

      view = open(viewer, ready)
      assert buttons(view) == ["job-stop"]
      refute has_element?(view, one("job-banner-act"))

      for part <- ~w(give hint again), do: render_click(view, "job_open", %{"part" => part})
      refute has_element?(view, "#job-form-window")

      view = open(viewer, failed, "checks")
      assert buttons(view) == ["job-take"]
      refute has_element?(view, one("job-banner-act"))
      refute has_element?(view, one("job-checks-again"))
      _html = render_click(view, "job_checks_again", %{})
      assert now(failed).state == :failed
    end
  end

  test "a press nobody knows changes nothing", ctx do
    task = task!(ctx)
    view = open(ctx.conn, task)
    _html = render_click(view, "job_open", %{"part" => "all"})
    _html = render_click(view, "job_request_open", %{"id" => "none"})
    _html = render_click(view, "job_none", %{})
    refute has_element?(view, "#job-form-window")
  end

  test "a master works on the task of any site; another site's admin does not find it", ctx do
    AdminSite.keep(ctx.master, "all")
    task = claimed!(ctx)
    assert {:ok, _seen} = CodingTask.of(task.id, ctx.master, Job.loads())
    view = open(ctx.master_conn, task)
    assert has_element?(view, "[data-role=site-label]", ctx.site.name)
    press(view, "job-stop")
    answer(view, "Not now")
    assert %{state: :stopped} = now(task)

    other = MishkaCmsCore.Test.Factory.create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert {:error, _none} = CodingTask.of(task.id, stranger)
  end

  test "a ready task outside its machine's hours says when it works again, to a site admin and a master",
       ctx do
    ctx.desk
    |> Ash.Changeset.for_update(:edit, %{hours: :day}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()

    task = task!(ctx)
    says = "the machine Desk works again"
    master = log_in(build_conn_for_host(), create_user_with_permissions!(["*"]))

    hour!(ctx, 22)
    for conn <- [ctx.conn, master], do: assert(says?(open(conn, task), one("job-banner"), says))
    assert says?(open(ctx.conn, task), one("job-banner"), "08:00")

    hour!(ctx, 10)
    refute says?(open(ctx.conn, task), one("job-banner"), says)
  end

  test "costs as many reads with a long log as with a short one", ctx do
    short = claimed!(ctx)

    long =
      Enum.reduce(1..20, claimed!(ctx), fn number, task ->
        {:ok, task} = Tasks.progress(task, "Step #{number}", :writing)
        task
      end)

    for %{id: id} <- [short | List.duplicate(long, 5)],
        do: generate(coding_message(task_id: id, actor: ctx.admin, tenant: ctx.site.id))

    {:ok, short} = Tasks.progress(short, "Step 1", :writing)

    read = fn task ->
      {:ok, task} = CodingTask.of(task.id, ctx.admin, Job.loads())
      for tab <- ["overview", "talk", "approvals"], do: Job.read(task, tab, ctx.admin, 30)
    end

    _warm = read.(short)
    {_seen, few} = queries(fn -> read.(short) end)
    assert {[%{lines: lines} | _tabs], ^few} = queries(fn -> read.(long) end)
    assert length(lines) == 12
  end
end
