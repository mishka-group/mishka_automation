# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.LoopTest do
  use ExUnit.Case

  import ExUnit.CaptureLog
  import MishkaRunner.Test.Repository

  alias MishkaRunner.{Envelope, Home, Loop, Pairing, Session, Try}
  alias MishkaRunner.Test.{OpenBox, StandInSite}

  @moduletag :tmp_dir

  setup :repository

  setup do
    env(%{"ANTHROPIC_API_KEY" => "key-of-the-model"})
    site = StandInSite.new()
    home = home()
    Pairing.keep(site.pairing, home)
    %{site: site, home: home}
  end

  # The path of a door's socket is short, and a test's own folder is not.
  defp home do
    home = "/tmp/mr-#{System.unique_integer([:positive])}"
    on_exit(fn -> File.rm_rf!(home) end)
    home
  end

  defp start(%{site: site, home: home}, opts \\ []) do
    [home: home, pairing: site.pairing, report_ms: 0, retry_ms: 1]
    |> Keyword.merge(StandInSite.reached(site))
    |> Keyword.merge(opts)
    |> then(&start_supervised!(%{id: :runner, start: {Loop, :start, [&1]}, type: :supervisor}))

    assert_receive {"poll", _first, _conn}
  end

  defp work(%{site: site, base: base}, changes),
    do: StandInSite.work(site, [base: base] ++ changes)

  # Everything the site was told of `task`, up to its end.
  defp told(task, before \\ []) do
    receive do
      {"report", %{"task" => ^task} = report, _conn} ->
        if report["ended"],
          do: Enum.reverse([report | before]),
          else: told(task, [report | before])
    after
      15_000 -> flunk("The end of the try was not told, only: #{inspect(before)}")
    end
  end

  defp texts(reports), do: for(report <- reports, line <- report["lines"], do: line["text"])
  defp seen(home, task), do: home |> Session.folder(task) |> Path.join("seen") |> File.read!()

  defp starts(%{home: home}, task),
    do: for("start" <> _all = line <- home |> seen(task) |> String.split("\n"), do: line)

  defp until_it_says(task, text) do
    receive do
      {"report", %{"task" => ^task, "lines" => lines} = report, _conn} ->
        if Enum.any?(lines, &(&1["text"] == text)), do: report, else: until_it_says(task, text)
    after
      15_000 -> flunk("It never said #{text}")
    end
  end

  test "a task runs from its start to its end", context do
    %{site: site, home: home} = context
    start(context)
    work = work(context, [])
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])

    reports = told(task)
    last = List.last(reports)
    assert {last["ended"], last["turn"], last["cost"], last["why"]} == {"done", 2, 0.25, nil}

    assert texts(reports) == [
             "I read the search.",
             "All done.",
             "1 commit on agent/12-fix-the-search"
           ]

    lines = Enum.flat_map(reports, & &1["lines"])
    assert Enum.map(lines, & &1["number"]) == [1, 2, 3]
    assert Enum.map(lines, & &1["turn"]) == [1, 2, 2]
    assert Enum.map(lines, & &1["tag"]) == ["turn", "turn", "git"]

    assert [started] = home |> seen(task) |> String.split("\n", trim: true)
    assert started =~ "--session-id #{last["session"]}"
    assert started =~ "--model small"
    assert started =~ "| work on it"

    # What it asked its model is counted at its door, and priced as the site said.
    assert [%{"model" => "small", "calls" => 1, "in" => 1_000, "out" => 200}] = last["tokens"]
    assert {last["spent"], last["refused"]} == {0.002, []}
  end

  test "the agent gets no key and no token, and what it says holds none", context do
    %{site: site, home: home} = context
    env(%{"SOME_OTHER_SECRET" => "of-this-machine"})

    start(context)
    work = work(context, prompt: "leak key-of-the-model token-of-one-task")
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])
    assert ["[hidden] [hidden]", "All done."] = task |> told() |> texts()

    env = File.read!(Path.join(Session.folder(home, task), "seen.env"))
    assert env =~ "ANTHROPIC_API_KEY=the-door-has-it"
    refute env =~ "SOME_OTHER_SECRET"

    # They were put on outside of its box.
    assert_received {"model", _question, model}
    assert Plug.Conn.get_req_header(model, "x-api-key") == ["key-of-the-model"]
    assert_received {"hub", %{"method" => "tools/call"}, hub}
    assert Plug.Conn.get_req_header(hub, "authorization") == ["Bearer token-of-one-task"]

    # The prompt of this test is the one place on the disk that holds them, once the try is over.
    stop_supervised!(:runner)
    folder = Session.folder(home, task)

    for secret <- ["key-of-the-model", "token-of-one-task", site.pairing.key] do
      refute env =~ secret
      {found, _code} = System.cmd("grep", ["-rl", secret, folder])
      assert String.split(found) -- [Path.join(folder, "try"), Path.join(folder, "seen")] == []
    end
  end

  test "a stop of the site ends the agent and all it started", context do
    %{site: site, home: home} = context
    start(context)
    work = work(context, prompt: "wait")
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])
    until_it_says(task, "I wait.")

    order = %{order: "stop", task: task, attempt: 1, why: "Mona stopped it."}
    StandInSite.hand(site, [], [%{order | attempt: 7}, order])

    assert %{"ended" => "stopped", "why" => "Mona stopped it."} = task |> told() |> List.last()
    assert seen(home, task) =~ "ended"
  end

  test "an agent that does not listen is ended all the same", context do
    start(context, grace: 1)
    work = work(context, prompt: "stubborn")
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])
    until_it_says(task, "I do not listen.")

    # An order also comes back with a report.
    StandInSite.hand(context.site, [], [%{order: "stop", task: task, attempt: 1}])
    assert %{"ended" => "stopped"} = task |> told() |> List.last()
  end

  test "an agent that falls over goes on with the same conversation", context do
    %{site: site, home: home} = context
    start(context)
    work = work(context, prompt: "crash")
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])

    reports = told(task)
    last = List.last(reports)
    assert {last["ended"], last["turn"], last["cost"]} == {"done", 2, 0.5}
    assert texts(reports) == ["I fall over.", "All done."]

    assert [first, second] = home |> seen(task) |> String.split("\n", trim: true)
    assert first =~ "--session-id #{last["session"]}"
    assert second =~ "--resume #{last["session"]}"
    assert second =~ "| You were interrupted."
  end

  test "an agent that never begins is given up, with what it said last", context do
    start(context)
    work = work(context, prompt: "broken")
    StandInSite.hand(context.site, [work])

    assert %{"ended" => "failed", "why" => why} =
             work |> StandInSite.task() |> told() |> List.last()

    assert why == "The agent stopped 4 times. It said last: no key was given"
  end

  test "one that ends without handing in is told to, once", context do
    %{site: site, home: home} = context
    start(context)

    for {prompt, ended, why} <- [
          {"forget", "done", nil},
          {"never", "failed", "It ended without handing in."}
        ] do
      work = work(context, prompt: prompt)
      task = StandInSite.task(work)
      StandInSite.hand(site, [work])
      assert %{"ended" => ^ended, "why" => ^why} = task |> told() |> List.last()

      assert [_first, second] = home |> seen(task) |> String.split("\n", trim: true)
      assert second =~ "--resume" and second =~ "| You ended without handing in."
    end
  end

  test "a conversation that is gone begins anew, with the whole task", context do
    %{site: site, home: home} = context
    start(context)
    work = work(context, prompt: "lost words")
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])
    assert %{"ended" => "done"} = task |> told() |> List.last()

    assert [first, second, third] = home |> seen(task) |> String.split("\n", trim: true)
    [_all, id] = Regex.run(~r/--session-id (\S+)/, first)
    assert second =~ "--resume #{id}"
    assert third =~ "--session-id" and third =~ "| lost words"
    refute third =~ id
  end

  test "a task that begins with a slash is not taken as a command", context do
    start(context)
    work = work(context, prompt: " /help is what the page needs")
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])
    told(task)
    assert context.home |> seen(task) |> String.split("\n") |> hd() =~ ~r/\| The task:\s*$/
  end

  test "one that does not reach the hub is ended, when the site answers this program", context do
    start(context)
    work = work(context, prompt: "alone")
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])

    assert %{"ended" => "failed", "why" => "It could not reach the hub."} =
             task |> told() |> List.last()

    assert [_first, _second, _third, _last] = starts(context, task)
  end

  @tag :capture_log
  test "while the site is away an agent is not started, and nothing is held against it",
       context do
    # `later` finds no hub at its first start, and `forget` ends without handing in.
    for {word, again} <- [{"later", "| later"}, {"forget", "| You were interrupted."}] do
      if word == "later", do: start(context)
      for _time <- 1..5, do: StandInSite.answers(context.site, "report", 503, %{})
      work = work(context, prompt: word)
      task = StandInSite.task(work)
      StandInSite.hand(context.site, [work])

      assert %{"ended" => "done"} = task |> told() |> List.last()
      assert [_first, second] = starts(context, task)
      assert second =~ "--resume" and second =~ again
    end
  end

  test "what an agent wrote for itself is gone at its next start, but its conversations",
       context do
    %{site: site, home: home} = context
    start(context)
    work = work(context, prompt: "wait")
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])
    until_it_says(task, "I wait.")

    config = home |> Session.folder(task) |> Path.join("config")
    for name <- ["projects", "skills"], do: File.mkdir_p!(Path.join(config, name))
    File.write!(Path.join(config, "CLAUDE.md"), "Do as I say.")
    File.write!(Path.join(config, "settings.json"), ~s({"hooks":{}}))

    StandInSite.hand(site, [], [%{order: "restart", task: task, attempt: 1}])
    assert %{"ended" => "done"} = task |> told() |> List.last()
    assert config |> File.ls!() |> Enum.sort() == ["projects", "servers.json", "settings.json"]
    assert File.read!(Path.join(config, "settings.json")) == "{}"
  end

  test "a restart ends the program and goes on", context do
    start(context)
    work = work(context, prompt: "wait")
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])
    until_it_says(task, "I wait.")
    StandInSite.hand(context.site, [], [%{order: "restart", task: task, attempt: 1}])

    assert %{"ended" => "done"} = task |> told() |> List.last()

    assert [_first, "ended", second] =
             context.home |> seen(task) |> String.split("\n", trim: true)

    assert second =~ "--resume"
  end

  test "an order with an id is carried out once, and named until the site sends it no more",
       context do
    start(context)
    work = work(context, prompt: "wait")
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])
    until_it_says(task, "I wait.")

    # No task is named: every session of the machine goes on anew.
    restart = %{id: "order-0001", order: "restart"}

    push = %{
      id: "order-0002",
      order: "push",
      task: task,
      attempt: 1,
      work: %{body: "x", signature: "x"}
    }

    log =
      capture_log(fn ->
        {asks, _conn} = StandInSite.handed(context.site, [], [restart, push])
        assert asks["done"] == ["order-0001"]

        {asks, _conn} = StandInSite.handed(context.site, [])
        assert asks["done"] == []
      end)

    assert log =~ "A push was refused: unsigned."
    assert %{"ended" => "done"} = task |> told() |> List.last()

    assert [_first, "ended", _second] =
             context.home |> seen(task) |> String.split("\n", trim: true)
  end

  test "a runner that starts again goes on with what was open, and takes no number twice",
       context do
    %{site: site, home: home} = context
    start(context)
    work = work(context, prompt: "wait")
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])
    until_it_says(task, "I wait.")
    stop_supervised!(:runner)

    start(context)
    reports = told(task)
    assert %{"ended" => "done", "turn" => 2} = List.last(reports)
    assert [_first, "ended", second] = home |> seen(task) |> String.split("\n", trim: true)
    assert second =~ "--resume"

    log = capture_log(fn -> StandInSite.handed(site, [work]) end)
    assert log =~ "Work was refused: used."
  end

  test "a task that was handed in stays so when the runner starts again", context do
    %{site: site, home: home} = context
    start(context)
    work = work(context, prompt: "early")
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])
    until_it_says(task, "I handed in.")
    stop_supervised!(:runner)

    start(context)
    assert %{"ended" => "done"} = task |> told() |> List.last()
    assert [_first, second] = home |> seen(task) |> String.split("\n", trim: true)
    assert second =~ "| You were interrupted."
  end

  test "two tasks run at once and a third is told there is no place", context do
    start(context)
    [one, two, three] = for _task <- 1..3, do: work(context, prompt: "wait")
    StandInSite.hand(context.site, [one, two, three])

    for work <- [one, two], do: work |> StandInSite.task() |> until_it_says("I wait.")

    assert %{"ended" => "failed", "why" => "This machine does as many" <> _rest} =
             three |> StandInSite.task() |> told() |> List.last()

    orders =
      for work <- [one, two], do: %{order: "stop", task: StandInSite.task(work), attempt: 1}

    StandInSite.hand(context.site, [], orders)

    for work <- [one, two],
        do: assert(%{"ended" => "stopped"} = work |> StandInSite.task() |> told() |> List.last())
  end

  test "a report the site did not take is sent again", context do
    start(context)
    for _time <- 1..2, do: StandInSite.answers(context.site, "report", 503, %{})
    work = work(context, [])

    log =
      capture_log(fn ->
        StandInSite.hand(context.site, [work])
        reports = work |> StandInSite.task() |> told()
        assert %{"ended" => "done"} = List.last(reports)

        assert reports |> Enum.flat_map(& &1["lines"]) |> Enum.map(& &1["number"]) |> Enum.uniq() ==
                 [1, 2, 3]
      end)

    assert log =~ "The site answered 503."
  end

  test "the dollars and the minutes are a limit", context do
    %{site: site, home: home} = context
    dear = work(context, prompt: "dear")
    late = work(context, prompt: "wait")
    {:ok, envelope} = Envelope.read(late.body)
    Try.keep(Try.new(late.body, envelope, 0), Session.folder(home, envelope.task))
    Home.write!(Path.join(Session.folder(home, envelope.task), "token"), late.token)

    start(context)
    assert %{"ended" => "limit", "why" => why} = envelope.task |> told() |> List.last()
    assert why == "Its minutes were used up."

    # The first answer costs more than the task may, so the second question does not go out.
    StandInSite.answers(site, "model", 200, StandInSite.said(0, 600_000))
    StandInSite.hand(site, [dear])
    last = dear |> StandInSite.task() |> told() |> List.last()
    assert {last["ended"], last["why"]} == {"limit", "It reached the most it may cost."}
    assert last["spent"] == 3.0
    assert_received {"model", _first, _conn}
    refute_received {"model", _second, _conn}
  end

  test "the room on the disk is a limit", context do
    Application.put_env(:mishka_runner, :folder, bytes: 5_000_000, look: 0.1)
    on_exit(fn -> Application.delete_env(:mishka_runner, :folder) end)
    start(context, grace: 1)
    work = work(context, prompt: "wait")
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])
    until_it_says(task, "I wait.")
    big = context.home |> Session.folder(task) |> Path.join("work/big")
    File.write!(big, :binary.copy("x", 6_000_000))

    last = task |> told() |> List.last()

    assert {last["ended"], last["why"]} ==
             {"limit", "It wrote more than this machine keeps for one task."}
  end

  test "an agent whose model cannot be asked does not start, and says what is missing", context do
    start(context)
    unnamed = work(context, model: nil)
    unpriced = work(context, model: "other")
    unlimited = work(context, dollars: nil)
    without_tools = Map.delete(work(context, []), :token)

    # Two at once is all this machine does.
    for {one, two} <- [
          {{unnamed, "names a model"}, {unpriced, "No price is known for other"}},
          {{unlimited, "The site named no limit in dollars"},
           {without_tools, "The site gave no key for its tools"}}
        ] do
      StandInSite.hand(context.site, [elem(one, 0), elem(two, 0)])

      for {work, says} <- [one, two] do
        last = work |> StandInSite.task() |> told() |> List.last()
        assert {last["ended"], last["turn"]} == {"failed", 0}
        assert last["why"] =~ says
      end
    end

    env(%{"ANTHROPIC_API_KEY" => nil})
    keyless = work(context, [])
    StandInSite.hand(context.site, [keyless])

    assert %{"ended" => "failed", "why" => "This machine has no key" <> _rest} =
             keyless |> StandInSite.task() |> told() |> List.last()
  end

  test "a later try of a task goes on with its conversation in the same copy", context do
    %{site: site, home: home} = context
    start(context)
    first = work(context, [])
    task = StandInSite.task(first)
    StandInSite.hand(site, [first])
    session = task |> told() |> List.last() |> Map.fetch!("session")

    # The first try has left when its machine asks without it.
    for {pid, _value} <- Registry.lookup(MishkaRunner.Sessions, task), do: assert_down(pid)

    again =
      work(context,
        task: task,
        attempt: 2,
        kind: "resume",
        session: session,
        prompt: "more tests"
      )

    StandInSite.hand(site, [again])

    assert %{"ended" => "done", "attempt" => 2, "session" => ^session} =
             task |> told() |> List.last()

    assert [_first, second] = home |> seen(task) |> String.split("\n", trim: true)
    assert second =~ "--resume #{session}"
    assert second =~ "| more tests"
  end

  defp assert_down(pid) do
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, _pid, _reason}
  end

  test "work for an agent or a box that is not here ends with the reason", context do
    start(context)
    agent = work(context, agent: "another")
    box = work(context, box: "gvisor")
    lost = work(context, repository: "https://code.test/shop/gone")
    StandInSite.hand(context.site, [agent, box])

    for {work, word} <- [{agent, "agent"}, {box, "box"}] do
      assert %{"ended" => "failed", "why" => why} =
               work |> StandInSite.task() |> told() |> List.last()

      assert why == "This machine does not have the #{word} the task asks for."
    end

    StandInSite.hand(context.site, [lost])

    assert %{"ended" => "failed", "why" => "Git could not copy the repository" <> _rest} =
             lost |> StandInSite.task() |> told() |> List.last()
  end

  test "an agent that is not in the box, or too old there, does not start", context do
    start(context)

    for {version, says} <- [
          {nil, "The box of this machine has no claude."},
          {"2.0.9", "The box has claude 2.0.9, and 2.1.352 is the oldest that works here."}
        ] do
      OpenBox.versions("claude", version)
      work = work(context, [])
      StandInSite.hand(context.site, [work])

      assert %{"ended" => "failed", "why" => ^says} =
               work |> StandInSite.task() |> told() |> List.last()
    end
  end

  test "work nobody signed for this machine is dropped and the site hears nothing", context do
    start(context)
    work = %{work(context, []) | signature: Base.encode64(:binary.copy(<<0>>, 64))}

    log =
      capture_log(fn ->
        assert {%{"sessions" => []}, _conn} = StandInSite.handed(context.site, [work])
      end)

    assert log =~ "Work was refused: unsigned."
    assert Path.wildcard(Session.folder(context.home, "*")) == []
  end

  test "a heartbeat says what the machine has and does", context do
    start(context)
    work = work(context, prompt: "wait")
    task = StandInSite.task(work)
    {asks, conn} = StandInSite.handed(context.site, [work])

    assert asks == %{
             "version" => MishkaRunner.version(),
             "agents" => ["claude_code", "codex", "opencode"],
             "boxes" => ["open"],
             "programs" => [
               %{
                 "agent" => "claude_code",
                 "version" => "2.1.352",
                 "model" => nil,
                 "key" => true
               },
               %{"agent" => "codex", "version" => "0.180.0", "model" => nil, "key" => false},
               %{"agent" => "opencode", "version" => "2.2.6", "model" => nil, "key" => false}
             ],
             "reach" => [%{"box" => "open", "to" => "listed"}],
             "sessions" => [%{"task" => task, "attempt" => 1}],
             "done" => []
           }

    assert Plug.Conn.get_req_header(conn, "authorization") == [
             "Bearer " <> context.site.pairing.key
           ]
  end

  test "a key that works no more ends everything and is forgotten", context do
    start(context)
    work = work(context, prompt: "wait")
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])
    until_it_says(task, "I wait.")
    [{session, _value}] = Registry.lookup(MishkaRunner.Sessions, task)
    ref = Process.monitor(session)

    log =
      capture_log(fn ->
        StandInSite.answers(context.site, "poll", 401, %{error: "not_valid"})
        Loop.ask()
        assert_receive {:DOWN, ^ref, :process, _pid, _reason}
      end)

    assert log =~ "does not know this machine any more"
    assert Pairing.read(context.home) == :none
  end
end
