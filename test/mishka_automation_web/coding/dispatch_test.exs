# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.DispatchTest do
  @moduledoc """
  The tasks a runner does (#24, ADR 0077), over its door and the hub's: signed work with a price and a limit,
  a token that opens one task, and what the runner tells back, which never finishes a task.

  The runner is this test, speaking the door's HTTP; no agent and no model runs.
  """

  # `serve_localhost!/1` caches the master site for the whole node, and the hub counts its calls there.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Dev.Generator,
    only: [generate: 1, coding_machine: 1, coding_task: 1]

  import MishkaAutomation.Test.Factory,
    only: [create_project!: 2, published_workflow!: 2, start_run!: 2]

  import MishkaAutomation.Test.Hub
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Coding.Dispatch
  alias MishkaAutomation.Coding.Dispatch.{Ready, Tried}
  alias MishkaAutomation.Coding.Machines.Price
  alias MishkaAutomation.{CodingLine, CodingMachine, CodingTask, HubClient, Run, Spend, Usage}
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Test.{CodeShelf, HandedIn}
  alias MishkaAutomationWeb.Run.Costs
  alias MishkaCmsCore.Install.Extensions

  require Ash.Query

  @moduletag :tmp_dir
  @model "claude-haiku-5-5"
  @shape %{
    "fields" => [
      %{"name" => "count", "type" => "integer", "label" => "Count", "required" => true}
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    ctx = %{site: site, admin: admin, project: project, from: stranger_address()}
    Map.put(ctx, :runner, runner!(ctx))
  end

  ## The runner

  defp runner!(ctx, opts \\ []) do
    machine =
      [kind: :runner, at_once: 2, project_ids: [ctx.project.id], agent: "claude_code"]
      |> Keyword.merge([actor: ctx.admin, tenant: ctx.site.id] ++ opts)
      |> coding_machine()
      |> generate()

    %{"key" => key, "public_key" => public} =
      ctx
      |> door("pair", Map.put(hello(), "code", machine.__metadata__.code), nil)
      |> json_response(200)

    %{id: machine.id, key: key, public: Base.decode64!(public)}
  end

  defp hello(more \\ %{}) do
    Map.merge(
      %{
        "version" => "0.0.1",
        "agents" => ["claude_code"],
        "boxes" => ["container"],
        "reach" => [%{"box" => "container", "to" => "listed"}],
        "programs" => [
          %{"agent" => "claude_code", "version" => "2.1.352", "model" => @model, "key" => true}
        ]
      },
      more
    )
  end

  defp door(ctx, path, body, key) do
    conn =
      %{build_conn_for_host() | remote_ip: ctx.from}
      |> put_req_header("content-type", "application/json")

    conn = if key, do: put_req_header(conn, "authorization", "Bearer " <> key), else: conn
    post(conn, "/automation/runner/" <> path, JSON.encode!(body))
  end

  defp priced!(ctx, price) do
    {:ok, machine} =
      ctx |> machine(ctx.runner) |> CodingMachine.change(:edit, %{price: price}, ctx.admin)

    machine
  end

  # One poll: the work, opened with the key the runner was given, each with its token, and the orders.
  defp poll(ctx, runner, more \\ %{}) do
    %{"work" => work, "orders" => orders} =
      ctx |> door("poll", hello(more), runner.key) |> json_response(200)

    opened =
      for %{"body" => body, "signature" => signature, "token" => token} <- work do
        assert :crypto.verify(:eddsa, :none, body, Base.decode64!(signature), [
                 runner.public,
                 :ed25519
               ])

        refute body =~ token
        body |> JSON.decode!() |> Map.put("token", token)
      end

    {opened, orders}
  end

  defp busy(work), do: %{"sessions" => [Map.take(work, ~w(task attempt))]}

  defp report(ctx, runner, work, more) do
    said = work |> Map.take(~w(task attempt)) |> Map.merge(more)
    ctx |> door("report", said, runner.key) |> json_response(200) |> Map.fetch!("orders")
  end

  defp tokens(calls, given \\ %{}),
    do: [Map.merge(%{"model" => @model, "calls" => calls, "in" => 1_000_000}, given)]

  ## The agent

  defp tool(work, tool, arguments \\ %{}) do
    build_conn_for_host()
    |> call_hub(work["token"], "dev", "tools/call", %{
      "name" => String.replace(tool, ".", "-"),
      "arguments" => Map.put_new(arguments, "task_id", work["task"])
    })
    |> hub_answer()
  end

  # By the tool itself, or by the hub that knows no such tool here.
  defp refused?({200, %{"isError" => true}}), do: true
  defp refused?({200, %{"error" => _no_such_tool}}), do: true
  defp refused?(_answered), do: false

  defp listed(work),
    do: build_conn_for_host() |> call_hub(work["token"], "dev", "tools/list") |> hub_answer()

  ## The task

  defp task!(ctx, opts \\ []) do
    [project_id: ctx.project.id, repository: nil, title: "Write the page"]
    |> Keyword.merge([actor: ctx.admin, tenant: ctx.site.id] ++ opts)
    |> coding_task()
    |> generate()
  end

  defp read(task), do: Ash.get!(CodingTask, task.id, tenant: task.site_id, authorize?: false)

  defp machine(ctx, runner),
    do: Ash.get!(CodingMachine, runner.id, tenant: ctx.site.id, authorize?: false)

  defp lines(task) do
    CodingLine
    |> Ash.Query.filter(task_id == ^task.id and tag in [:turn, :git])
    |> Ash.Query.sort(number: :asc)
    |> Ash.read!(tenant: task.site_id, authorize?: false)
    |> Enum.map(& &1.text)
  end

  defp spend(task) do
    Usage
    |> Ash.Query.filter(contains(key, ^task.id))
    |> Ash.read!(tenant: task.site_id, authorize?: false)
  end

  # The attempt was sent long ago, as when the work was lost on its way.
  defp long_ago!(task) do
    tried = %{Tried.of(task) | sent: System.os_time(:second) - 1000}

    task
    |> Ash.Changeset.for_update(:told, %{tried: Tried.kept(tried)},
      tenant: task.site_id,
      authorize?: false
    )
    |> Ash.update!()
  end

  describe "the work" do
    test "is one task, signed, with the price of its model, a limit and a token", ctx do
      task = task!(ctx, budget: Decimal.new(3))
      assert {[work], []} = poll(ctx, ctx.runner)

      assert %{"kind" => "start", "attempt" => 1, "agent" => "claude_code", "box" => "container"} =
               work

      assert work["task"] == task.id
      assert work["model"] == @model
      assert work["models"] == []
      assert work["dollars"] == 3.0

      assert [%{"model" => @model, "in" => read, "out" => written} = price] = work["prices"]
      assert read > 0 and written > read
      assert price["cache_read"] > 0
      assert price["cache_write"] >= read * 2

      assert work["prompt"] =~ task.id
      refute work["prompt"] =~ "Write the page"
      assert (work["ends"] - System.os_time(:second)) in 1..120

      assert %{state: :claimed, attempt: 1, starts: 1, machine_id: machine_id} = read(task)
      assert machine_id == ctx.runner.id

      # The poll that says it runs is a call of its agent, and gets no work twice.
      assert {[], []} = poll(ctx, ctx.runner, busy(work))
      assert {[], []} = poll(ctx, ctx.runner)
    end

    test "goes to one of two machines", ctx do
      other = runner!(ctx, name: "The other one")
      task!(ctx)

      assert {[_work], []} = poll(ctx, other)
      assert {[], []} = poll(ctx, ctx.runner)
    end

    test "takes the site's limit for a task that names none", ctx do
      task!(ctx)
      assert {[%{"dollars" => 5.0}], []} = poll(ctx, ctx.runner)
    end

    test "is no more than the free places of the machine", ctx do
      for _ <- 1..3, do: task!(ctx)
      assert {[one, two], []} = poll(ctx, ctx.runner)
      sessions = Enum.map([one, two], &Map.take(&1, ~w(task attempt)))
      assert {[], []} = poll(ctx, ctx.runner, %{"sessions" => sessions})
    end

    test "is none for a machine that is not ready, and the task waits", ctx do
      task = task!(ctx)
      [program] = hello()["programs"]

      # Each lack has its own sentence on the machine's page.
      for {more, words} <- [
            {%{"version" => "0.0.1-dev"}, "Its runner is older"},
            {%{"boxes" => [], "reach" => []}, "It has no sandbox to start"},
            {%{"reach" => [%{"box" => "container", "to" => "nothing"}]}, "has no way out"},
            {%{"programs" => []}, "Claude Code"},
            {%{"programs" => [%{program | "version" => "2.0.0"}]}, "Its Claude Code is 2.0.0"},
            {%{"programs" => [%{program | "key" => false}]}, "It has no key"},
            {%{"programs" => [Map.delete(program, "model")]}, "It names no model"},
            {%{"programs" => [%{program | "model" => "made-up-model-1"}]}, "No price is known"}
          ] do
        assert {more, {[], []}} == {more, poll(ctx, ctx.runner, more)}
        assert {:error, why} = ctx |> machine(ctx.runner) |> Ready.of()
        assert why =~ words
      end

      assert %{state: :ready, attempt: 0} = read(task)
    end

    test "comes for a model of no list once a person says what it costs, and the limit is kept with that",
         ctx do
      task = task!(ctx, budget: Decimal.new(10))
      [program] = hello()["programs"]
      local = %{"programs" => [%{program | "model" => "made-up-model-1"}]}
      assert {[], []} = poll(ctx, ctx.runner, local)

      priced!(ctx, %{"model" => "made-up-model-1", "in" => 3, "out" => 9})
      assert {[work], []} = poll(ctx, ctx.runner, local)

      assert [%{"model" => "made-up-model-1", "in" => 3.0, "out" => 9.0, "cache_write" => 7.5}] =
               work["prices"]

      used = [
        %{"model" => "made-up-model-1", "calls" => 1, "in" => 1_000_000, "out" => 500_000}
      ]

      assert [] = report(ctx, ctx.runner, work, %{"turn" => 1, "tokens" => used})
      assert Decimal.equal?(read(task).cost, Decimal.new("7.5"))

      more = [
        %{"model" => "made-up-model-1", "calls" => 2, "in" => 2_000_000, "out" => 500_000}
      ]

      assert [%{"order" => "stop"}] =
               report(ctx, ctx.runner, work, %{"turn" => 2, "tokens" => more})

      assert %{state: :failed, stopped_why: "It reached the most it may cost."} = read(task)
    end

    test "comes for a model that costs nothing, and its spend is nothing and known", ctx do
      task = task!(ctx)
      [program] = hello()["programs"]
      local = %{"programs" => [%{program | "model" => "made-up-model-1"}]}
      {[], []} = poll(ctx, ctx.runner, local)
      priced!(ctx, Price.free("made-up-model-1"))
      assert {[%{"dollars" => 5.0} = work], []} = poll(ctx, ctx.runner, local)

      used = [%{"model" => "made-up-model-1", "calls" => 1, "in" => 9_000_000}]

      assert [] =
               report(ctx, ctx.runner, work, %{"turn" => 1, "tokens" => used, "ended" => "done"})

      assert Decimal.equal?(read(task).cost, 0)
      assert [%{tokens_in: 9_000_000, cost_from: :price_list, cost: cost}] = spend(task)
      assert Decimal.equal?(cost, 0)

      # The runner names another model now, which nobody said a price of.
      task!(ctx)
      other = %{"programs" => [%{program | "model" => "made-up-model-2"}]}
      assert {[], []} = poll(ctx, ctx.runner, other)
      assert {:error, why} = ctx |> machine(ctx.runner) |> Ready.of()
      assert why =~ "No price is known for made-up-model-2"
    end

    test "waits while its site has no hub, where the agent would find no tools", ctx do
      task = task!(ctx)
      machine = machine(ctx, ctx.runner)
      {:ok, _why} = Switch.off(ctx.admin, ctx.site.id, "We move the site tonight")

      assert {[], []} = poll(ctx, ctx.runner)
      assert %{state: :ready, attempt: 0} = read(task)
      assert {:error, why} = Ready.of(machine)
      assert why =~ "Automation is turned off on this site"

      assert {:error, why} = Ready.of(%{machine | site_id: Ash.UUID.generate()})
      assert why =~ "Automation is not set up on this site yet"

      :ok = Switch.on(ctx.admin, ctx.site.id)
      assert {[%{"task" => _id}], []} = poll(ctx, ctx.runner)
    end

    test "from outside waits for a strict sandbox", ctx do
      task = task!(ctx, outside: true)
      assert {[], []} = poll(ctx, ctx.runner)
      assert %{state: :ready} = read(task)

      strict = %{"boxes" => ["gvisor"], "reach" => [%{"box" => "gvisor", "to" => "listed"}]}
      assert {[%{"box" => "gvisor"}], []} = poll(ctx, ctx.runner, strict)
    end

    test "is not started by a paused machine", ctx do
      task!(ctx)
      {:ok, _paused} = CodingMachine.change(machine(ctx, ctx.runner), :pause, %{}, ctx.admin)
      assert {[], []} = poll(ctx, ctx.runner)
    end

    test "names the repository at the commit it starts from, and no credential",
         %{tmp_dir: dir} = ctx do
      CodeShelf.connection!(actor: ctx.admin, tenant: ctx.site.id)
      HandedIn.repository!(dir, %{"lib/feed.ex" => "drafts\n"})
      base = HandedIn.base(dir)
      runner!(ctx, kind: :server, name: "Server runner")
      task = task!(ctx, repository: CodeShelf.key(), base: base)

      assert {[work], []} = poll(ctx, ctx.runner)
      assert %{"base" => ^base, "repository" => "https://" <> _place} = work
      assert work["branch"] == read(task).branch
      refute JSON.encode!(work) =~ CodeShelf.token()

      # The commits leave the box through its door, wherever the site is.
      assert {200, %{"structuredContent" => %{"result" => sent}}} =
               tool(work, "tasks.submit", %{"summary" => "Drafts are out."})

      assert %{"result" => "send", "command" => command} = sent
      assert command =~ "curl" and command =~ "'" <> Dispatch.submits()
      refute command =~ "/automation/"
    end
  end

  describe "the work goes out again" do
    test "when it was lost on its way, with a new attempt that ends the token before", ctx do
      task = task!(ctx)
      {[first], []} = poll(ctx, ctx.runner)
      assert {200, _context} = tool(first, "tasks.context")

      task |> read() |> long_ago!()
      assert {[%{"attempt" => 2, "kind" => "start"} = second], []} = poll(ctx, ctx.runner)
      assert {401, _refused} = tool(first, "tasks.context")
      assert {200, _context} = tool(second, "tasks.context")
    end

    test "in the same conversation, three times at most", ctx do
      task = task!(ctx)

      for attempt <- 1..3 do
        assert {[%{"attempt" => ^attempt} = work], []} = poll(ctx, ctx.runner)
        assert work["kind"] == if(attempt == 1, do: "start", else: "resume")
        report(ctx, ctx.runner, work, %{"session" => "s-1", "turn" => 2, "ended" => "done"})
        assert %{state: :claimed, turn: turn} = read(task)
        assert turn == attempt * 2
      end

      assert {[], []} = poll(ctx, ctx.runner)
      assert %{state: :failed, stopped_why: "Its agent was started" <> _why} = read(task)
    end

    test "with what is left of the limit over all its attempts", ctx do
      task = task!(ctx, budget: Decimal.new(3))
      {[work], []} = poll(ctx, ctx.runner)

      report(ctx, ctx.runner, work, %{
        "turn" => 1,
        "session" => "s-1",
        "spent" => 2.5,
        "tokens" => tokens(1, %{"in" => 10}),
        "ended" => "done"
      })

      assert {[%{"dollars" => 0.5} = work], []} = poll(ctx, ctx.runner)
      report(ctx, ctx.runner, work, %{"turn" => 1, "spent" => 0.6, "ended" => "done"})

      assert {[], []} = poll(ctx, ctx.runner)
      assert %{state: :failed} = read(task)
    end
  end

  describe "the token" do
    test "opens the tools of its one task and nothing else", ctx do
      task = task!(ctx)
      other = task!(ctx)
      {[one | _two], []} = poll(ctx, ctx.runner)
      not_mine = if one["task"] == task.id, do: other.id, else: task.id

      assert {200, %{"tools" => tools}} = listed(one)

      assert tools |> Enum.map(& &1["name"]) |> Enum.sort() ==
               ~w(call_tool tasks-ask tasks-context tasks-progress tasks-release tasks-skill tasks-submit)

      assert {200, %{"isError" => true}} = tool(one, "tasks.context", %{"task_id" => not_mine})

      assert {200, %{"isError" => true}} =
               tool(one, "tasks.skill", %{"task_id" => not_mine, "skill" => "house-style"})

      for closed <- [
            "tasks.list",
            "tasks.claim",
            "machines.pair",
            "automation:workflow:create",
            "find_tools",
            "lua_eval"
          ],
          do: assert(refused?(tool(one, closed)), closed)

      assert {401, _refused} =
               build_conn_for_host()
               |> call_hub(one["token"], "content", "tools/list")
               |> hub_answer()
    end

    test "ends when the attempt ended, the task is freed or the machine is unpaired", ctx do
      task = task!(ctx)
      {[work], []} = poll(ctx, ctx.runner)
      assert {200, _tools} = listed(work)

      report(ctx, ctx.runner, work, %{"turn" => 1, "session" => "s-1", "ended" => "stopped"})
      assert {401, _refused} = listed(work)

      {[work], []} = poll(ctx, ctx.runner)
      assert {200, _tools} = listed(work)
      {:ok, _free} = CodingTask.change(read(task), :free, %{}, ctx.admin)
      assert {401, _refused} = listed(work)

      {[work], []} = poll(ctx, ctx.runner)

      {:ok, _gone} =
        CodingMachine.change(machine(ctx, ctx.runner), :unpair, %{why: "Sold"}, ctx.admin)

      assert {401, _refused} = listed(work)
    end

    test "is nothing on another site, nor with one letter changed", ctx do
      task!(ctx)
      {[work], []} = poll(ctx, ctx.runner)
      other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
      cache_site(other)
      :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      assert {401, _refused} =
               other.host
               |> build_conn_for_host()
               |> call_hub(work["token"], "dev", "tools/list")
               |> hub_answer()

      assert {401, _refused} = listed(Map.update!(work, "token", &(&1 <> "A")))
    end

    test "acts as the owner of the machine, through one client with no key", ctx do
      task!(ctx)
      {[work], []} = poll(ctx, ctx.runner)
      %{hub_client_id: id} = machine(ctx, ctx.runner)
      client = Ash.get!(HubClient, id, tenant: ctx.site.id, authorize?: false)
      assert %{kind: :runner, group: "dev"} = client
      assert client.user_id == ctx.admin.id

      # A person who revokes it stops the agents of the machine.
      client
      |> Ash.Changeset.for_update(:revoke, %{why: "Lost"}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert {401, _refused} = listed(work)
      report(ctx, ctx.runner, work, %{"turn" => 1, "ended" => "done"})
      assert {[], []} = poll(ctx, ctx.runner)
    end
  end

  describe "the report" do
    test "keeps its lines once and cleaned, its turns and its cost", ctx do
      task = task!(ctx)
      {[work], []} = poll(ctx, ctx.runner)

      said = %{
        "turn" => 2,
        "session" => "s-1",
        "tokens" => tokens(10),
        "lines" => [
          %{"number" => 1, "turn" => 1, "text" => "Reads the page"},
          %{"number" => 2, "turn" => 2, "text" => "api_key=abcdef123456"}
        ]
      }

      assert [] = report(ctx, ctx.runner, work, said)
      assert [] = report(ctx, ctx.runner, work, said)

      assert ["Reads the page", hidden] = lines(task)
      refute hidden =~ "abcdef123456"

      assert %{turn: 2, session: "s-1", cost: cost, state: :claimed} = read(task)
      assert Decimal.gt?(cost, 0)
      assert [%{tokens_in: 1_000_000, kind: :agent, cost: spent}] = spend(task)
      assert Decimal.equal?(spent, cost)

      # The sums go on, so only what is new is spent.
      report(ctx, ctx.runner, work, %{said | "tokens" => tokens(20, %{"in" => 1_500_000})})
      assert task |> spend() |> Enum.map(& &1.tokens_in) |> Enum.sort() == [500_000, 1_000_000]
    end

    test "counts what is written to the cache for an hour at its own price", ctx do
      task = task!(ctx)
      {[work], []} = poll(ctx, ctx.runner)

      written = %{"in" => 0, "cache_write" => 1_000_000, "cache_write_hour" => 1_000_000}
      report(ctx, ctx.runner, work, %{"turn" => 1, "tokens" => tokens(10, written)})

      {:ok, %{cost: %{input: read}}} = LLMDB.model(:anthropic, @model)
      assert [%{cache_write: 1_000_000, cost: spent}] = spend(task)
      assert_in_delta Decimal.to_float(spent), 2 * read, 0.000001
      assert Decimal.equal?(read(task).cost, spent)
    end

    test "that says done finishes no task", ctx do
      task = task!(ctx)
      {[work], []} = poll(ctx, ctx.runner)
      report(ctx, ctx.runner, work, %{"turn" => 5, "session" => "s-1", "ended" => "done"})
      assert %{state: :claimed, ended_at: nil} = read(task)
    end

    test "of an agent that failed says why; one that never began gives the task back", ctx do
      task = task!(ctx)
      {[work], []} = poll(ctx, ctx.runner)
      report(ctx, ctx.runner, work, %{"ended" => "failed", "why" => "The image is gone."})
      assert %{state: :ready, machine_id: nil} = read(task)

      other = runner!(ctx, name: "The other one")
      {[work], []} = poll(ctx, other)
      report(ctx, other, work, %{"turn" => 3, "ended" => "limit", "why" => "It cost 5 dollars."})
      assert %{state: :failed, stopped_why: "It cost 5 dollars."} = read(task)
    end

    test "of an attempt that is not its own changes nothing and hears stop", ctx do
      task = task!(ctx)
      other = runner!(ctx, name: "The other one")
      {[work], []} = poll(ctx, ctx.runner)

      told = %{"turn" => 9, "lines" => [%{"number" => 1, "text" => "Not mine"}]}
      assert [%{"order" => "stop", "task" => id}] = report(ctx, other, work, told)
      assert id == task.id
      assert %{turn: 0} = read(task)
      assert [] = lines(task)

      late = %{work | "attempt" => 7}
      assert [%{"order" => "stop"}] = report(ctx, ctx.runner, late, told)
      assert %{turn: 0} = read(task)
    end
  end

  test "a session whose task a person stopped is stopped, with the reason", ctx do
    task = task!(ctx)
    {[work], []} = poll(ctx, ctx.runner)
    {:ok, _stopped} = CodingTask.change(read(task), :stop, %{why: "Not needed"}, ctx.admin)

    assert {[], [%{"order" => "stop", "attempt" => 1, "why" => why}]} =
             poll(ctx, ctx.runner, busy(work))

    assert why =~ "Not needed"
  end

  test "\"Restart the runner\" is one order, sent until the runner did it", ctx do
    task!(ctx)
    {[work], []} = poll(ctx, ctx.runner)
    {:ok, _asked} = CodingMachine.change(machine(ctx, ctx.runner), :restart, %{}, ctx.admin)

    assert {[], [%{"order" => "restart", "id" => id} = order]} = poll(ctx, ctx.runner, busy(work))
    refute order["task"]
    assert {[], [%{"id" => ^id}]} = poll(ctx, ctx.runner, busy(work))

    assert {[], []} = poll(ctx, ctx.runner, Map.put(busy(work), "done", [id]))
    assert {[], []} = poll(ctx, ctx.runner, busy(work))
    assert %{restart_at: nil} = machine(ctx, ctx.runner)

    # The next press is another order.
    {:ok, _asked} = CodingMachine.change(machine(ctx, ctx.runner), :restart, %{}, ctx.admin)
    assert {[], [%{"id" => other}]} = poll(ctx, ctx.runner, Map.put(busy(work), "done", [id]))
    assert other != id
  end

  test "a machine whose agent a person starts has no runner to restart", ctx do
    machine =
      [project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
      |> coding_machine()
      |> generate()

    assert {:error, _why} = CodingMachine.change(machine, :restart, %{}, ctx.admin)
  end

  test "a task that reached its limit fails while its agent works, and the agent is stopped",
       ctx do
    task = task!(ctx, budget: Decimal.new(1))
    {[work], []} = poll(ctx, ctx.runner)
    assert [] = report(ctx, ctx.runner, work, %{"turn" => 1, "spent" => 0.9})

    assert [%{"order" => "stop", "why" => why}] =
             report(ctx, ctx.runner, work, %{"turn" => 2, "spent" => 1.1})

    assert why == "It reached the most it may cost."
    assert %{state: :failed, turn: 2} = read(task)
  end

  test "why a push failed is heard at the door, and only from the machine that has the task",
       ctx do
    task = task!(ctx)
    {[_work], []} = poll(ctx, ctx.runner)
    Ash.Seed.update!(read(task), %{state: :opening})
    said = %{"kind" => "push", "task" => task.id, "attempt" => 1, "round" => 1}
    said = Map.merge(said, %{"ended" => "failed", "why" => "No login for this repository."})

    other = runner!(ctx, name: "Another")
    assert ctx |> door("report", said, other.key) |> json_response(200) == %{"orders" => []}
    assert read(task).push == nil

    assert ctx |> door("report", said, ctx.runner.key) |> json_response(200) == %{"orders" => []}
    assert %{push: :failed, push_why: "No login for this repository."} = read(task)

    assert ctx |> door("report", Map.delete(said, "why"), ctx.runner.key) |> json_response(400)
  end

  describe "a step's task" do
    # A run whose step "Fix it" asks an agent, and the runner has its task.
    defp step!(ctx) do
      draft = %{
        "meta" => %{"name" => "Fixes"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "fix",
            "type" => "agent.session",
            "name" => "Fix it",
            "group" => "main",
            "settings" => %{"task" => "Fix the page"}
          }
        ]
      }

      opts = [actor: ctx.admin, tenant: ctx.site.id]
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)
      run = start_run!(%{workflow_id: workflow.id}, opts)
      drain()
      {[work], []} = poll(ctx, ctx.runner)
      %{run: run, work: work}
    end

    defp handed_in!(work) do
      {200, %{"structuredContent" => _taken}} = tool(work, "tasks.submit", %{"summary" => "Done"})
      drain()
    end

    defp run_page(ctx, run) do
      path = "/admin/dashboard/automation/runs/#{run.id}?step=fix&tab=cost"
      {:ok, view, _html} = build_conn_for_host() |> log_in(ctx.admin) |> live(path)
      render_async(view)
      view
    end

    defp shown(view, testid) do
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-testid=#{testid}]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
    end

    test "costs what its agent told, once: on its row, in the run and in its workflow", ctx do
      %{run: run, work: work} = step!(ctx)

      report(ctx, ctx.runner, work, %{"turn" => 1, "tokens" => tokens(10)})
      handed_in!(work)
      more = tokens(12, %{"in" => 1_500_000, "out" => 100_000})
      report(ctx, ctx.runner, work, %{"turn" => 2, "tokens" => more, "ended" => "done"})

      cost = read(%{id: work["task"], site_id: ctx.site.id}).cost
      assert Decimal.gt?(cost, 0)

      opts = [actor: ctx.admin, tenant: ctx.site.id]
      run = Ash.get!(Run, run.id, [load: [:cost, step_runs: [:cost]]] ++ opts)
      assert run.state == :succeeded
      assert Decimal.equal?(run.cost, cost)

      # Its first line asked and waited, the second went on: the cost is on one of them.
      assert [first, second] = Enum.sort_by(run.step_runs, & &1.inserted_at, DateTime)
      assert Decimal.equal?(first.cost, cost)
      assert Decimal.equal?(second.cost, 0)

      assert Decimal.equal?(
               Spend.spent(ctx.site.id, {:workflow, run.workflow_id}, :day),
               cost
             )

      view = run_page(ctx, run)
      assert [told, "$0.00"] = shown(view, "run-step-cost")
      assert told == Costs.text(%{cost: cost, unpriced_calls: 0})

      in_three = Costs.text(%{cost: cost, unpriced_calls: 0}, 3)
      assert [tile] = shown(view, "run-cost-cost")
      assert tile == "Cost #{in_three} of #{in_three} for the run"
      assert [calls] = shown(view, "run-cost-model")
      assert calls =~ "by its agent: 1,500,000 in"
    end

    test "says that its agent told no cost, and not $0.00", ctx do
      %{run: run, work: work} = step!(ctx)
      handed_in!(work)

      view = run_page(ctx, run)
      assert shown(view, "run-step-cost") == ["", "not told"]
      assert shown(view, "run-cost-cost") == ["Cost cost not told its agent told no cost"]
    end
  end

  test "tasks.submit answers what it did not take as an error", ctx do
    task = task!(ctx, output_shape: @shape)
    {[work], []} = poll(ctx, ctx.runner)

    assert {200, %{"isError" => true, "content" => [%{"text" => text} | _more]}} =
             tool(work, "tasks.submit", %{"summary" => "Done", "output" => %{}})

    assert text =~ "count"
    assert %{fix_round: 1} = read(task)
  end
end
