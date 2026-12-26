# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.ChecksTest do
  @moduledoc """
  What an agent hands in is checked by the server and nobody else (#24, #70), the whole way: the
  agent calls `tasks.submit` through the hub and sends its commits with the command it was given; the
  site's server runner polls the door, reads the signed work, fetches the commits and tells what each
  check said; the agent hears it, and the task's page shows it.

  The server runner here is this test, speaking the door's HTTP. Its real program is tested against
  the same shapes in `runner/`.
  """

  # `serve_localhost!/1` caches the master site for the whole node, and the hub counts its calls there.
  use MishkaAutomation.ConnCase, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaAutomation.Dev.Generator,
    only: [generate: 1, coding_machine: 1, coding_task: 1]

  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.Hub
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Coding.{Checks, Machines}
  alias MishkaAutomation.{CodingLine, CodingSubmit, CodingTask}
  alias MishkaAutomation.Test.{CodeShelf, HandedIn}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Install.Extensions

  require Ash.Query

  @moduletag :tmp_dir

  setup :serve_localhost!

  setup %{site: site, tmp_dir: dir} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    CodeShelf.connection!(actor: admin, tenant: site.id)

    ctx = %{admin: admin, project: project, site: site, dir: dir, from: stranger_address()}
    HandedIn.repository!(dir, %{"lib/feed.ex" => "drafts\n"})
    Map.merge(ctx, %{agent: agent!(ctx)})
  end

  ## Who calls

  defp agent!(ctx) do
    key = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id)
    machine = machine!(ctx, at_once: 3)
    called = %{site_id: ctx.site.id, client_id: key.id, user_id: ctx.admin.id}
    {:ok, _paired} = Machines.pair_agent(called, machine.__metadata__.code)
    caller(ctx.admin, ctx.site.id, client_id: key.id, group: "dev", read_only: false)
  end

  defp machine!(ctx, opts) do
    [project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
    |> Keyword.merge(opts)
    |> coding_machine()
    |> generate()
  end

  # The site's server runner: its key, and the public half of what signs its work.
  defp runner!(ctx) do
    machine = machine!(ctx, kind: :server, name: "Server runner")
    hello = Map.put(hello(), "code", machine.__metadata__.code)

    %{"key" => key, "public_key" => public} =
      ctx |> door("pair", JSON.encode!(hello)) |> json_response(200)

    %{key: key, public: Base.decode64!(public), machine: machine}
  end

  defp hello(checks \\ []) do
    checks = Enum.map(checks, &Map.take(&1, ~w(task attempt round)))
    %{"version" => "0.3.0", "agents" => [], "boxes" => ["container"], "checks" => checks}
  end

  defp door(ctx, path, body, key \\ nil) do
    conn =
      %{build_conn_for_host() | remote_ip: ctx.from}
      |> put_req_header("content-type", "application/json")

    conn = if key, do: put_req_header(conn, "authorization", "Bearer " <> key), else: conn
    post(conn, "/automation/runner/" <> path, body)
  end

  defp asked(ctx, runner, path, body),
    do: ctx |> door(path, JSON.encode!(body), runner.key) |> json_response(200)

  # The work of one poll, opened with the key the runner was given when it was paired.
  defp poll(ctx, runner, running \\ []) do
    %{"work" => work, "orders" => orders} = asked(ctx, runner, "poll", hello(running))

    opened =
      for %{"body" => body, "signature" => signature} <- work do
        signature = Base.decode64!(signature)
        assert :crypto.verify(:eddsa, :none, body, signature, [runner.public, :ed25519])
        JSON.decode!(body)
      end

    {opened, orders}
  end

  defp said(work, results, more \\ %{}) do
    work
    |> Map.take(~w(task attempt round))
    |> Map.merge(%{"tree" => nil, "commits" => nil, "ended" => "done", "why" => nil})
    |> Map.put("checks", results)
    |> Map.merge(more)
  end

  defp result(key, state, more \\ %{}) do
    Map.merge(
      %{"key" => key, "at" => "head", "state" => state, "seconds" => 2, "lines" => []},
      more
    )
  end

  defp all_passed(ctx, work) do
    results = for %{"key" => key} <- work["checks"], do: result(key, "passed")
    first = result("test", "failed", %{"at" => "first", "lines" => ["1 test, 1 failure"]})
    said(work, [first | results], %{"tree" => HandedIn.tree(ctx.dir), "commits" => 2})
  end

  defp bent(%{"checks" => [first, _format | rest]} = told, "a check that was left out"),
    do: %{told | "checks" => [first | rest]}

  defp bent(told, "no tree"), do: %{told | "tree" => nil}
  defp bent(told, "fewer commits than were handed in"), do: %{told | "commits" => 1}

  ## The agent

  defp claimed!(ctx, opts \\ []) do
    opts = Keyword.put_new_lazy(opts, :base, fn -> HandedIn.base(ctx.dir) end)

    task =
      [project_id: ctx.project.id, repository: CodeShelf.key()]
      |> Keyword.merge([actor: ctx.admin, tenant: ctx.site.id] ++ opts)
      |> coding_task()
      |> generate()

    tool!(ctx, "tasks.claim", task)
    read(task)
  end

  defp tool!(ctx, tool, task, input \\ %{}),
    do:
      ctx.agent
      |> call_tool(tool, Map.put(input, "task_id", task.id))
      |> assert_allowed()

  defp not_taken(ctx, task, more \\ %{}) do
    input = Map.merge(%{"task_id" => task.id, "summary" => "Done"}, more)
    ctx.agent |> call_tool("tasks.submit", input) |> assert_denied()
  end

  defp submit!(ctx, task),
    do: tool!(ctx, "tasks.submit", task, %{"summary" => "Feed hides drafts"})

  defp worked!(ctx) do
    ctx.dir
    |> HandedIn.commit!("test: guests see no draft", %{"test/feed_test.exs" => "assert\n"})
    |> HandedIn.commit!("fix: guests see no draft", %{"lib/feed.ex" => "published\n"})
  end

  # What the command of the answer does with curl.
  defp send_in(ctx, %{"command" => command}, bytes, type \\ "application/octet-stream") do
    assert command =~ "git format-patch"
    assert [_all, path] = Regex.run(~r{'https?://[^/]+(/[^']+)'\z}, command)

    %{build_conn_for_host() | remote_ip: ctx.from}
    |> put_req_header("content-type", type)
    |> post(path, bytes)
  end

  defp handed_in!(ctx, task) do
    worked!(ctx)
    answer = submit!(ctx, task)
    ctx |> send_in(answer, HandedIn.patch!(ctx.dir)) |> json_response(200)
  end

  ## What is kept

  defp read(task), do: Ash.get!(CodingTask, task.id, tenant: task.site_id, authorize?: false)
  defp last_round(task), do: Checks.last(task)

  defp first_round(task) do
    CodingSubmit
    |> Ash.Query.filter(task_id == ^task.id and round == 1)
    |> Ash.read_one!(tenant: task.site_id, authorize?: false)
  end

  defp log(task) do
    CodingLine
    |> Ash.Query.filter(task_id == ^task.id)
    |> Ash.Query.sort(number: :asc)
    |> Ash.read!(tenant: task.site_id, authorize?: false)
    |> Enum.map_join("\n", & &1.text)
    |> MishkaCmsCore.Test.Text.unmarked()
  end

  ## The page

  defp open(ctx, task, tab, user \\ nil) do
    conn = log_in(build_conn_for_host(), user || ctx.admin)
    {:ok, view, _html} = live(conn, Routes.coding_job_path(task.id, tab))
    _read = render_async(view)
    view
  end

  defp on_machine(ctx, runner, tab) do
    conn = log_in(build_conn_for_host(), ctx.admin)
    {:ok, view, _html} = live(conn, Routes.machine_path(runner.machine.id, tab))
    _read = render_async(view)
    view
  end

  defp states(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=job-check]")
    |> LazyHTML.attribute("data-state")
  end

  defp press_again(view) do
    view |> element("[data-testid=job-checks-again]") |> render_click()
    view |> render() |> MishkaCmsCore.Test.Text.unmarked()
  end

  describe "the whole way:" do
    test "handed in, checked by the server, passed, heard by the agent and seen by a person",
         ctx do
      runner = runner!(ctx)
      task = claimed!(ctx)

      assert %{"commits" => 2, "files" => 2, "added" => 2, "removed" => 1} =
               handed_in!(ctx, task)

      assert %{state: :checking, stage: :checks} = read(task)

      assert {[work], []} = poll(ctx, runner)
      assert work["base"] == HandedIn.base(ctx.dir)
      assert work["repository"] == "https://93.184.215.14/octo-org/site.git"
      assert Enum.map(work["checks"], & &1["key"]) == ~w(format compile test)
      assert work["first"] == "test"
      refute JSON.encode!(work) =~ CodeShelf.token()

      # The bytes are exactly what the agent sent.
      asks = JSON.encode!(Map.take(work, ~w(task attempt round)))
      bytes = ctx |> door("patch", asks, runner.key) |> response(200)
      assert bytes == HandedIn.patch!(ctx.dir)
      assert work["patch"]["sha256"] == Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

      # A round that runs is not handed out twice.
      assert {[], []} = poll(ctx, runner, [work])

      asked(ctx, runner, "checked", all_passed(ctx, work))

      assert ctx.agent
             |> call_tool("tasks.submit", %{"task_id" => task.id, "summary" => "Again"})
             |> assert_denied()
             |> inspect() =~ "Every check passed"

      assert %{state: :done, stage: :review, ended_at: %DateTime{}} = read(task)
      assert %{state: :passed, tree: tree} = last_round(task)
      assert tree == HandedIn.tree(ctx.dir)
      assert log(task) =~ "All 3 server checks passed"

      view = open(ctx, task, "checks")
      assert states(view) == List.duplicate("passed", 3)
      assert has_element?(view, "[data-testid=job-evidence]", "The failing test came first")
    end

    test "the page of the server runner shows what it checks now, and then what it checked",
         ctx do
      runner = runner!(ctx)
      task = claimed!(ctx)
      _arrived = handed_in!(ctx, task)
      {[work], _orders} = poll(ctx, runner)

      now = on_machine(ctx, runner, "overview")
      assert has_element?(now, "[data-testid=machine-now-task][data-task='#{task.id}']")

      asked(ctx, runner, "checked", all_passed(ctx, work))
      over = on_machine(ctx, runner, "overview")
      assert has_element?(over, "[data-testid=machine-now-none]")
      took = on_machine(ctx, runner, "tasks")
      assert has_element?(took, "[data-testid=machine-task][data-task='#{task.id}']")
    end

    test "what the runner told so far is on the page", ctx do
      runner = runner!(ctx)
      task = claimed!(ctx)
      assert ctx |> open(task, "checks") |> states() == List.duplicate("none", 3)
      _arrived = handed_in!(ctx, task)
      {[work], _orders} = poll(ctx, runner)

      part = said(work, [result("format", "passed")], %{"ended" => nil})
      assert %{"orders" => []} = asked(ctx, runner, "checked", part)

      assert ctx |> open(task, "checks") |> states() ==
               ["passed", "running", "none"]
    end

    test "a failed check goes back to the agent with its lines, then a person takes over", ctx do
      runner = runner!(ctx)
      task = claimed!(ctx, rounds: 1)
      _arrived = handed_in!(ctx, task)
      {[work], _orders} = poll(ctx, runner)

      key = "sk_" <> "live_" <> "51H8abcdefghijklmnopqrstuvwx"
      lines = ["1) test guests see no draft", "\e[31mgot #{key}\e[0m"]
      asked(ctx, runner, "checked", said(work, [result("test", "failed", %{"lines" => lines})]))

      assert %{"result" => "failed", "fix_rounds_left" => 0, "failed" => [one]} =
               submit!(ctx, task)

      assert %{"check" => "test", "lines" => [_name, got]} = one
      refute got =~ key or got =~ "\e"
      assert %{state: :writing, fix_round: 1} = read(task)

      view = open(ctx, task, "checks")
      assert "fixing" in states(view)
      assert has_element?(view, "[data-testid=job-checks-output]", "the failing part")
      assert has_element?(view, "[data-testid=job-round]", "Running now")

      # The second time, from the same branch with one commit more.
      HandedIn.commit!(ctx.dir, "fix: again", %{"lib/feed.ex" => "all\n"})
      ctx |> send_in(submit!(ctx, task), HandedIn.patch!(ctx.dir)) |> json_response(200)
      {[%{"round" => 2} = work], _orders} = poll(ctx, runner)
      asked(ctx, runner, "checked", said(work, [result("test", "failed")]))

      assert %{state: :failed} = read(task)
      assert log(task) =~ "a person takes over"
      view = open(ctx, task, "checks")
      assert has_element?(view, "[data-testid=job-round]", "It stopped after this one")
    end

    test "no result is nobody's proof: a person looks, and may run the checks again", ctx do
      runner = runner!(ctx)
      task = claimed!(ctx, checks: ~w(format compile test credo))
      assert ctx |> open(task, "checks") |> press_again() =~ "There is nothing to check yet"

      _arrived = handed_in!(ctx, task)
      assert ctx |> open(task, "checks") |> press_again() =~ "The checks are still running"

      {[work], _orders} = poll(ctx, runner)
      why = %{"why" => "This repository does not have what the check needs."}
      passed = for key <- ~w(format compile test), do: result(key, "passed")
      whole = %{"tree" => HandedIn.tree(ctx.dir), "commits" => 2}
      results = [result("credo", "no_result", why) | passed]
      asked(ctx, runner, "checked", said(work, results, whole))
      assert %{state: :failed, fix_round: 0} = read(task)

      assert String.replace(first_round(task).why, ["\u2068", "\u2069"], "") ==
               "Credo said nothing. This repository does not have what the check needs."

      view = open(ctx, task, "checks")
      assert "no_result" in states(view)
      assert press_again(view) =~ "server checks run again"
      assert %{state: :checking, stage: :checks} = read(task)
      assert {[%{"round" => 2} = work], _orders} = poll(ctx, runner)

      asks = JSON.encode!(Map.take(work, ~w(task attempt round)))
      assert ctx |> door("patch", asks, runner.key) |> response(200) == HandedIn.patch!(ctx.dir)
      asked(ctx, runner, "checked", all_passed(ctx, work))
      assert %{stage: :review} = read(task)
      assert %{state: :no_result} = first_round(task)
    end
  end

  describe "the site alone decides:" do
    setup ctx do
      runner = runner!(ctx)
      task = claimed!(ctx)
      _arrived = handed_in!(ctx, task)
      {[work], _orders} = poll(ctx, runner)
      %{runner: runner, task: task, work: work}
    end

    for what <- ["a check that was left out", "no tree", "fewer commits than were handed in"] do
      test "#{what} never passes", ctx do
        told = ctx |> all_passed(ctx.work) |> bent(unquote(what))
        asked(ctx, ctx.runner, "checked", told)
        assert %{state: :no_result} = last_round(ctx.task)
        assert %{state: :failed} = read(ctx.task)
      end
    end

    test "commits that do not fit are the agent's to mend", ctx do
      why = %{"ended" => "no_result", "why" => "It does not fit.", "fits" => false}
      asked(ctx, ctx.runner, "checked", said(ctx.work, [], why))
      assert %{"result" => "failed", "why" => "It does not fit."} = submit!(ctx, ctx.task)
      assert %{state: :writing, fix_round: 1} = read(ctx.task)
    end

    test "a stop ends the round, its machine is told so and heard no more", ctx do
      {:ok, stopped} = CodingTask.change(read(ctx.task), :stop, %{why: "Not now"}, ctx.admin)
      assert %{state: :closed} = last_round(ctx.task)
      assert {[], [%{"order" => "stop", "round" => 1}]} = poll(ctx, ctx.runner, [ctx.work])

      told = ctx |> all_passed(ctx.work) |> Map.put("ended", nil)
      assert %{"orders" => [%{"order" => "stop"}]} = asked(ctx, ctx.runner, "checked", told)
      assert %{state: :closed} = last_round(ctx.task)

      # Undo gives the task back to its agent, who hands in again.
      {:ok, _back} = CodingTask.change(stopped, :undo_stop, %{}, ctx.admin)
      assert %{state: :writing} = read(ctx.task)
      assert %{"result" => "send"} = submit!(ctx, ctx.task)
    end

    test "only the machine that has the round gets its bytes or is heard", ctx do
      asks = JSON.encode!(Map.take(ctx.work, ~w(task attempt round)))
      other = machine!(ctx, kind: :runner)
      hello = Map.put(hello(), "code", other.__metadata__.code)
      %{"key" => key} = ctx |> door("pair", JSON.encode!(hello)) |> json_response(200)

      assert ctx |> door("patch", asks, key) |> json_response(404)
      assert ctx |> door("patch", asks) |> json_response(401)
      assert {[], []} = poll(ctx, %{ctx.runner | key: key})

      told = ctx |> all_passed(ctx.work) |> JSON.encode!()
      assert ctx |> door("checked", told, key) |> json_response(200)
      assert %{state: :checking} = last_round(ctx.task)
      assert ctx |> door("checked", ~s({"task": 1}), ctx.runner.key) |> json_response(400)
    end

    test "a round its machine lost is sent again, three times in all", ctx do
      for sent <- 1..3 do
        assert %{sent: ^sent} = submit = last_round(ctx.task)

        # The row's own times are its actions', so a test that needs an earlier minute writes them.
        late = DateTime.add(DateTime.utc_now(), -200, :second)
        Ash.Seed.update!(submit, %{sent_at: late})
        {work, _orders} = poll(ctx, ctx.runner)
        assert length(work) == if(sent < 3, do: 1, else: 0)
      end

      assert %{state: :no_result, why: why} = last_round(ctx.task)
      assert why =~ "lost it"
      assert %{state: :failed} = read(ctx.task)
    end

    test "one nobody answers for ends by itself", ctx do
      late = DateTime.add(DateTime.utc_now(), -76, :minute)
      submit = Ash.Seed.update!(last_round(ctx.task), %{sent_at: late})
      AshOban.run_trigger(submit, :silent)
      Oban.drain_queue(queue: :automation)

      assert %{state: :no_result} = last_round(ctx.task)
      assert %{state: :failed} = read(ctx.task)
    end
  end

  describe "the address an agent sends to" do
    setup ctx do
      _runner = runner!(ctx)
      worked!(ctx)
      %{task: claimed!(ctx), bytes: HandedIn.patch!(ctx.dir)}
    end

    test "works once, and only as the newest one", ctx do
      old = submit!(ctx, ctx.task)
      new = submit!(ctx, ctx.task)
      assert ctx |> send_in(old, ctx.bytes) |> json_response(404)
      assert ctx |> send_in(new, ctx.bytes) |> json_response(200)
      assert ctx |> send_in(new, ctx.bytes) |> json_response(404) == %{"error" => "not_valid"}
    end

    test "refuses what git did not write without being used up", ctx do
      answer = submit!(ctx, ctx.task)
      wrong = ctx |> send_in(answer, "hello\n") |> json_response(422)
      assert %{"error" => "This is not what" <> _why} = wrong
      assert ctx |> send_in(answer, ctx.bytes, "text/plain") |> json_response(415)

      big = String.duplicate("a", Checks.Patch.most_bytes() + 1)
      assert ctx |> send_in(answer, big) |> json_response(413)
      assert ctx |> send_in(answer, ctx.bytes) |> json_response(200)
    end

    test "is late after ten minutes, and gone with the claim", ctx do
      answer = submit!(ctx, ctx.task)
      late = DateTime.add(DateTime.utc_now(), -1, :second)
      Ash.Seed.update!(last_round(ctx.task), %{token_ends_at: late})
      assert ctx |> send_in(answer, ctx.bytes) |> json_response(404)

      answer = submit!(ctx, ctx.task)
      {:ok, _free} = CodingTask.change(read(ctx.task), :free, %{}, ctx.admin)
      assert ctx |> send_in(answer, ctx.bytes) |> json_response(404)
    end

    test "is not guessed at leisure", ctx do
      wrong = %{"command" => "git format-patch 'http://localhost/automation/coding/submits/no'"}
      for _ <- 1..20, do: assert(ctx |> send_in(wrong, "x") |> json_response(404))
      assert ctx |> send_in(wrong, "x") |> json_response(429)
    end
  end

  test "with no server runner nothing can pass, and both the agent and a person are told", ctx do
    task = claimed!(ctx)

    assert "This site has no server runner yet." <> _next = not_taken(ctx, task)

    view = open(ctx, task, "checks")
    assert has_element?(view, "[data-testid=job-checks-no-place]")
    assert has_element?(view, "[data-testid=job-checks-pair]")
  end

  test "files belong on the branch of a task with a repository, and it stays with its agent",
       ctx do
    runner!(ctx)
    task = claimed!(ctx)
    files = [%{"name" => "a.md", "text" => "x"}]

    assert "Commit your files" <> _more = not_taken(ctx, task, %{"files" => files})

    assert read(task).state == :claimed
  end

  test "a repository the code host does not know ends the task with what is wrong", ctx do
    runner!(ctx)
    CodeShelf.stand!(%{})
    task = claimed!(ctx, base: nil)
    assert log(task) =~ "Nothing can pass here yet: "

    assert %{"clone" => nil, "problem" => problem} = tool!(ctx, "tasks.context", task)
    files = [%{"name" => "a.md", "text" => "x"}]

    assert String.starts_with?(not_taken(ctx, task, %{"files" => files}), problem)

    assert %{state: :failed, stopped_why: ^problem} = read(task)
    assert ctx |> open(task, "log") |> has_element?("[data-testid=job-banner]", problem)
  end

  test "the commit a task starts from is asked of its code host once", ctx do
    runner!(ctx)
    sha = CodeShelf.sha()

    CodeShelf.stand!(%{
      "GET /repos/octo-org/site" => CodeShelf.repository(),
      "GET /repos/octo-org/site/branches/main" => CodeShelf.branch("main")
    })

    task = claimed!(ctx, base: nil)
    assert %{"base" => ^sha, "clone" => "https://" <> _host} = tool!(ctx, "tasks.context", task)
    assert %{base: ^sha} = read(task)

    CodeShelf.silent!()
    assert %{"command" => command} = submit!(ctx, task)
    assert command =~ sha <> "..HEAD"
  end

  describe "the page of a task" do
    test "shows each changed file and its change, to copy or to download", ctx do
      runner!(ctx)
      task = claimed!(ctx)
      empty = open(ctx, task, "changes")
      assert has_element?(empty, "[data-testid=job-no-files]", "No file was changed yet")
      refute has_element?(empty, "[data-testid=job-diff-copy]")

      _arrived = handed_in!(ctx, task)
      view = open(ctx, task, "changes")
      assert has_element?(view, "[data-testid=job-files]", "2")
      refute has_element?(view, "div[class*='grid-cols-[minmax'] > .col-span-12")
      assert has_element?(view, "[data-testid=job-file][aria-current]", "test/feed_test.exs")

      view |> element("[data-testid=job-file]", "lib/feed.ex") |> render_click()
      assert has_element?(view, "[data-testid=job-diff-line][data-kind=added]", "published")
      assert has_element?(view, "[data-testid=job-diff-line][data-kind=removed]", "drafts")
      assert has_element?(view, "[data-testid=job-diff-copy]")

      path = Routes.coding_patch_path(last_round(task).id)
      file = build_conn_for_host() |> log_in(ctx.admin) |> get(path)
      assert response(file, 200) == HandedIn.patch!(ctx.dir)
    end

    test "says a job without a repository has nothing to check", ctx do
      task = claimed!(ctx, repository: nil, base: nil)

      for tab <- ~w(changes checks) do
        assert ctx |> open(task, tab) |> has_element?("[data-testid=job-no-repository]")
      end
    end

    test "is its site's own, and only a writer runs the checks again", ctx do
      runner!(ctx)
      task = claimed!(ctx)
      _arrived = handed_in!(ctx, task)

      other = MishkaCmsCore.Test.Factory.create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      project = create_project!([name: "Theirs"], actor: stranger, tenant: other.id)

      theirs =
        generate(coding_task(project_id: project.id, actor: stranger, tenant: other.id))

      assert ctx |> open(theirs, "checks") |> has_element?("[data-testid=agent-job-not-here]")

      reads = ["admin:dashboard:automation:agents"]
      reader = create_user_with_permissions!(reads, site_id: ctx.site.id)
      view = open(ctx, task, "checks", reader)
      assert has_element?(view, "[data-testid=job-checks]")
      refute has_element?(view, "[data-testid=job-checks-again]")
      assert {:error, _refused} = Checks.run_again(%{read(task) | state: :failed}, reader)

      master = create_user_with_permissions!(["*"], [])
      assert ctx |> open(task, "checks", master) |> has_element?("[data-testid=job-checks-again]")
    end

    test "one check opens in a drawer with what it printed, as text", ctx do
      runner = runner!(ctx)
      task = claimed!(ctx)
      _arrived = handed_in!(ctx, task)
      {[work], _orders} = poll(ctx, runner)
      failed = result("compile", "failed", %{"lines" => ["<script>alert(1)</script>"]})
      refused = %{"refused" => [%{"host" => "example.com", "times" => 2}]}
      asked(ctx, runner, "checked", said(work, [failed], refused))

      view = open(ctx, task, "checks")
      assert has_element?(view, "[data-testid=job-checks-again]", "Run the checks again")

      # A task nothing ran on yet has no "again".
      view_of_new =
        open(
          ctx,
          generate(
            coding_task(
              project_id: ctx.project.id,
              actor: ctx.admin,
              tenant: ctx.site.id,
              repository: task.repository
            )
          ),
          "checks"
        )

      press = view_of_new |> element("[data-testid=job-checks-again]") |> render()
      assert unmarked(press) =~ "Run the checks"
      refute unmarked(press) =~ "checks again"

      view |> element("[data-testid=job-check][phx-value-key=compile]") |> render_click()

      assert has_element?(
               view,
               "[data-testid=job-check-drawer]",
               "mix compile --warnings-as-errors"
             )

      assert has_element?(view, "[data-testid=job-check-refused]", "example.com")
      refute render(view) =~ "<script>alert(1)"
    end

    test "follows the checks as they come in", ctx do
      runner = runner!(ctx)
      task = claimed!(ctx)
      _arrived = handed_in!(ctx, task)
      {[work], _orders} = poll(ctx, runner)
      view = open(ctx, task, "checks")

      part = said(work, [result("format", "passed")], %{"ended" => nil})
      asked(ctx, runner, "checked", part)
      # It hears the change with the first render, and has read the page again before the second.
      _heard = render(view)
      assert "passed" in states(view)
    end
  end
end
