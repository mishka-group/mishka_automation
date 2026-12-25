# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.CheckTest do
  use ExUnit.Case

  import ExUnit.CaptureLog
  import MishkaRunner.Test.Repository

  alias MishkaRunner.{Check, Loop, Pairing, Session}
  alias MishkaRunner.Test.StandInSite

  @fixture Path.expand("../fixtures/checked.json", __DIR__)

  @moduletag :tmp_dir
  @moduletag files: %{"price.txt" => "wrong\n"}

  @test_file {%{"test.sh" => "grep -q right price.txt && echo '1 test, 0 failures'"}, "a test"}
  @fix {%{"price.txt" => "right\n"}, "the fix"}
  @check %{key: "test", run: "sh test.sh", needs: nil, seconds: 60}

  setup :repository

  setup %{tmp_dir: tmp_dir} do
    docker = Path.join(tmp_dir, "docker")
    File.mkdir_p!(docker)
    env(%{"DOCKER_CONFIG" => docker, "MISHKA_RUNNER_IMAGE" => "tools:1"})
    site = StandInSite.new()
    home = Path.join(tmp_dir, "home")
    Pairing.keep(site.pairing, home)
    %{site: site, home: home, docker: docker}
  end

  defp start(%{site: site, home: home}) do
    opts = [
      home: home,
      pairing: site.pairing,
      http: StandInSite.http(site),
      grace: 1,
      report_ms: 0,
      retry_ms: 1
    ]

    start_supervised!(%{id: :runner, start: {Loop, :start, [opts]}, type: :supervisor})
    assert_receive {"poll", _first, _conn}
  end

  # The last report of a round of these checks of a patch with these commits.
  defp checked(context, commits, changes) do
    {patch, tree} = patch(context.tmp_dir, context.base, commits)
    work = StandInSite.check(context.site, patch, [base: context.base] ++ changes)
    StandInSite.hand(context.site, [work])
    {told(StandInSite.task(work)), tree}
  end

  defp told(task) do
    receive do
      {"checked", %{"task" => ^task, "ended" => nil}, _conn} -> told(task)
      {"checked", %{"task" => ^task} = report, _conn} -> report
    after
      30_000 -> flunk("The end of the checks was not told.")
    end
  end

  defp check(key, run, more \\ %{}), do: Map.merge(%{@check | key: key, run: run}, more)
  defp states(report), do: Enum.map(report["checks"], &{&1["key"], &1["at"], &1["state"]})
  defp whys(report), do: Enum.map(report["checks"], & &1["why"])

  test "the checks run on what was handed in, and the first commit alone shows the test fails",
       context do
    start(context)
    {report, tree} = checked(context, [@test_file, @fix], checks: [@check], first: "test")

    assert states(report) == [{"test", "first", "failed"}, {"test", "head", "passed"}]
    assert %{"ended" => "done", "why" => nil, "commits" => 2, "tree" => ^tree} = report
    assert [%{"lines" => []}, %{"lines" => ["1 test, 0 failures"]}] = report["checks"]

    # The site reads the shape of this file.
    shape = &{&1 |> Map.keys() |> Enum.sort(), &1["checks"] |> hd() |> Map.keys() |> Enum.sort()}
    assert shape.(report) == shape.(@fixture |> File.read!() |> JSON.decode!())

    # Nothing of it stays on the machine.
    for {pid, _value} <- Registry.lookup(MishkaRunner.Checks, report["task"]) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, _pid, _reason}
    end

    assert Path.wildcard(Session.folder(context.home, "*")) == []
  end

  test "a test that did not fail first is told as it is", context do
    start(context)
    both = {Map.merge(elem(@fix, 0), elem(@test_file, 0)), "all at once"}
    {report, _tree} = checked(context, [both], checks: [@check], first: "test")
    assert states(report) == [{"test", "first", "passed"}, {"test", "head", "passed"}]
  end

  test "what cannot say anything has no result, with the reason", context do
    start(context)

    checks = [
      check("tool", "true", %{needs: "false"}),
      check("program", "there-is-no-such-program"),
      check("slow", "echo begun; sleep 100", %{seconds: 1}),
      check("memory", "exit 137"),
      check("box", "exit 125"),
      check("fails", "echo oops >&2; exit 3")
    ]

    {report, _tree} = checked(context, [@fix], checks: checks)

    assert Enum.map(states(report), &elem(&1, 2)) ==
             ["no_result", "no_result", "no_result", "no_result", "no_result", "failed"]

    assert [
             "This repository does not have what the check needs.",
             "The box does not have the program this check runs.",
             "It did not end in 1 seconds.",
             "It was ended, most likely because it used up the box's memory.",
             "The box did not start." <> _rest,
             nil
           ] = whys(report)

    assert %{"lines" => ["begun"]} = Enum.at(report["checks"], 2)
    assert %{"lines" => ["oops"]} = Enum.at(report["checks"], 5)
  end

  test "each check sees the files as they were handed in, and what is ignored stays", context do
    start(context)
    ignores = {%{".gitignore" => "built\n"}, "ignore what is built"}

    checks = [
      check("changes", "echo mine > price.txt; touch new.txt built"),
      check("sees", "cat price.txt; ls")
    ]

    {report, _tree} = checked(context, [@fix, ignores], checks: checks)
    assert %{"lines" => ["right", "built", "price.txt"]} = List.last(report["checks"])

    # The history is closed to a check, and open to git before it.
    asked = context.docker |> Path.join("asked") |> File.read!() |> String.split("\ncreate ")
    closed? = &String.contains?(&1, ",target=/work/.git,readonly")
    refute asked |> Enum.find(&(&1 =~ " am --quiet")) |> closed?.()
    assert asked |> Enum.find(&(&1 =~ "cat price.txt")) |> closed?.()
  end

  test "a Mix project with a fault for each check, and a tool it does not have", context do
    start(context)

    project =
      {%{
         "mix.exs" => """
         defmodule Shop.MixProject do
           use Mix.Project
           def project, do: [app: :shop, version: "0.1.0"]
         end
         """,
         ".formatter.exs" => "[inputs: [\"lib/*.ex\"]]\n",
         "lib/shop.ex" => "defmodule Shop do\n  def price(  unused), do: 1\nend\n",
         "test/test_helper.exs" => "ExUnit.start()\n",
         "test/shop_test.exs" => """
         defmodule ShopTest do
           use ExUnit.Case
           test "the price", do: assert(Shop.price(1) == 2)
         end
         """
       }, "a shop"}

    checks = [
      check("format", "mix format --check-formatted"),
      check("test", "mix test"),
      check("credo", "mix credo --strict", %{needs: "mix help credo"})
    ]

    {report, _tree} = checked(context, [project], checks: checks, setup: ["mix compile"])

    assert Enum.map(states(report), &elem(&1, 2)) == ["failed", "failed", "no_result"]
    [format, test, _credo] = Enum.map(report["checks"], &Enum.join(&1["lines"], "\n"))
    assert format =~ "lib/shop.ex"
    assert test =~ "0/1 passed"
  end

  test "a round with hosts has a door, and tells what it was refused", context do
    # The path of a socket is short, and a test's own folder is not.
    home = "/tmp/mr-#{System.unique_integer([:positive])}"
    on_exit(fn -> File.rm_rf!(home) end)
    Pairing.keep(context.site.pairing, home)
    boxes = Application.fetch_env!(:mishka_runner, :boxes)
    Application.put_env(:mishka_runner, :boxes, [MishkaRunner.Test.AskingBox | boxes])
    on_exit(fn -> Application.put_env(:mishka_runner, :boxes, boxes) end)
    start(%{context | home: home})

    {patch, _tree} = patch(context.tmp_dir, context.base, [@test_file, @fix])

    [some, none] =
      for hosts <- [["hex.test"], []] do
        asks = [
          base: context.base,
          box: "asking",
          checks: [@check],
          setup: ["true"],
          hosts: hosts
        ]

        work = StandInSite.check(context.site, patch, asks)
        StandInSite.hand(context.site, [work])
        told(StandInSite.task(work))
      end

    for report <- [some, none], do: assert(states(report) == [{"test", "head", "passed"}])
    # The setup and the check asked, and git had no door to ask at.
    assert some["refused"] == [%{"host" => "not-listed.test", "times" => 2}]
    refute is_map_key(none, "refused")
  end

  test "what is told of a check is no more than the site takes", context do
    start(context)
    # Each quote is two letters on the way.
    run = "seq 100 | while read -r _; do printf '%500s' '' | tr ' ' '\"'; echo; done"
    {report, _tree} = checked(context, [@fix], checks: [check("quotes", run)])
    assert [%{"state" => "passed", "lines" => [_ | _] = lines}] = report["checks"]
    assert byte_size(JSON.encode!(lines)) <= 50_000
  end

  test "a patch that does not fit, or is not the signed one, is no result", context do
    start(context)
    {patch, _tree} = patch(context.tmp_dir, context.base, [@fix])
    other = String.replace(patch, "-wrong", "-other")

    for {given, sent, says} <- [
          {other, other, "does not fit the commit it was made for. error: price.txt"},
          {"no patch", "no patch", "does not fit the commit it was made for."},
          {patch, other, "What came is not what was handed in"},
          {patch, patch <> "more", "What came is not as long"}
        ] do
      work = StandInSite.check(context.site, given, base: context.base, checks: [@check])
      # What was signed is `given`; what the site hands out is `sent`.
      Agent.update(context.site.queue, fn queue ->
        Map.update!(queue, "patch", fn [{ref, 200, _bytes}] -> [{ref, 200, {:bytes, sent}}] end)
      end)

      StandInSite.hand(context.site, [work])

      assert %{"ended" => "no_result", "checks" => [], "why" => why} =
               report = told(StandInSite.task(work))

      assert why =~ says
      # Only a patch that does not fit goes back to the agent.
      assert Map.get(report, "fits", true) == not String.contains?(says, "does not fit")
    end
  end

  test "a setup that does not work ends the round", context do
    start(context)
    changes = [setup: ["true", "echo no packages; exit 1"], checks: [@check]]
    {report, tree} = checked(context, [@fix], changes)
    assert %{"ended" => "no_result", "checks" => [], "tree" => ^tree} = report
    assert report["why"] == "The setup did not work: echo no packages; exit 1. no packages"
  end

  test "work that names a box the machine lacks gets no other one", context do
    start(context)
    {report, _tree} = checked(context, [@fix], box: "gvisor", checks: [@check])
    assert report["ended"] == "no_result"
    assert report["why"] == "This machine does not have the box it asks for."

    refute context.docker |> Path.join("asked") |> File.read!() =~ "mishka-work=check"
  end

  test "an agent gets no box that has no way out, or that does not have it", context do
    File.touch!(Path.join(context.docker, "no-way"))
    capture_log(fn -> start(context) end)
    work = StandInSite.work(context.site, base: context.base, box: "container")
    StandInSite.hand(context.site, [work])
    assert_receive {"report", %{"ended" => "failed", "why" => why}, _conn}
    assert why == "An agent cannot reach its model from the box of this machine."
  end

  test "a stop of the site ends a round, and only an order for that round does", context do
    start(context)
    {patch, _tree} = patch(context.tmp_dir, context.base, [@fix])
    checks = [check("quick", "true"), check("slow", "sleep 1000")]
    work = StandInSite.check(context.site, patch, base: context.base, checks: checks)
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])
    assert_receive {"checked", %{"task" => ^task, "checks" => [_quick]}, _conn}

    order = %{order: "stop", task: task, attempt: 1, round: 2, why: "Mona stopped it."}
    {asks, _conn} = StandInSite.handed(context.site, [])
    assert asks["checks"] == [%{"task" => task, "attempt" => 1, "round" => 1}]
    StandInSite.hand(context.site, [], [order, %{order | round: 1}])

    assert %{"ended" => "stopped", "why" => "Mona stopped it.", "checks" => [_only]} = told(task)
  end

  test "a stop that comes while Docker makes a box leaves none", context do
    [making, made] = for name <- ["making", "made"], do: Path.join(context.docker, name)
    for pipe <- [making, made], do: {_said, 0} = System.cmd("mkfifo", [pipe])
    start(context)
    {patch, _tree} = patch(context.tmp_dir, context.base, [@fix])
    work = StandInSite.check(context.site, patch, base: context.base, checks: [@check])
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])

    # Both pipes wait for the other side.
    assert {"making\n", 0} = System.cmd("cat", [making])
    Check.stop(task, "Mona stopped it.")
    {_said, 0} = System.cmd("sh", ["-c", "echo go >\"$1\"", "sh", made])

    assert %{"ended" => "stopped", "why" => "Mona stopped it."} = told(task)
    assert context.docker |> Path.join("left") |> File.ls!() == []
  end

  test "a runner that starts again runs an unfinished round from its beginning", context do
    start(context)
    {patch, _tree} = patch(context.tmp_dir, context.base, [@fix])
    marker = Path.join(context.tmp_dir, "marker")
    checks = [check("once", "[ -f #{marker} ] || { touch #{marker}; sleep 1000; }")]
    work = StandInSite.check(context.site, patch, base: context.base, checks: checks)
    task = StandInSite.task(work)
    StandInSite.hand(context.site, [work])
    assert_receive {"checked", %{"task" => ^task, "checks" => []}, _conn}
    stop_supervised!(:runner)

    StandInSite.answers(context.site, "patch", 200, {:bytes, patch})
    File.touch!(marker)
    start(context)
    assert %{"ended" => "done", "checks" => [%{"state" => "passed"}]} = told(task)
  end

  test "a report the site did not take is sent again", context do
    start(context)
    for _time <- 1..3, do: StandInSite.answers(context.site, "checked", 503, %{})

    log =
      capture_log(fn ->
        {report, _tree} = checked(context, [@test_file, @fix], checks: [@check])
        assert states(report) == [{"test", "head", "passed"}]
      end)

    assert log =~ "The site answered 503."
  end

  test "a machine that does as much as it may takes no more", context do
    start(context)
    {patch, _tree} = patch(context.tmp_dir, context.base, [@fix])

    [one, two, three] =
      for _round <- 1..3 do
        StandInSite.check(context.site, patch,
          base: context.base,
          checks: [check("slow", "sleep 1000")]
        )
      end

    StandInSite.hand(context.site, [one, two, three])

    assert %{"ended" => "no_result", "why" => "This machine does as many" <> _rest} =
             three |> StandInSite.task() |> told()
  end
end
