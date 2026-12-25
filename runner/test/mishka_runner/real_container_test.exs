# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.RealContainerTest do
  @moduledoc """
  The checks in a container of a real Docker. It runs on GitHub, and here with
  `mix test --include container` on a machine with Docker.
  """

  use ExUnit.Case

  import MishkaRunner.Test.Repository

  alias MishkaRunner.{Loop, Pairing}
  alias MishkaRunner.Test.{StandInSite, TlsHello}

  @moduletag :container
  @moduletag :tmp_dir
  @moduletag timeout: 300_000
  @moduletag files: %{"price.txt" => "wrong\n"}

  # A shell, git and nothing else. The way out needs socat too.
  @base "FROM alpine/git:v2.56.1\n"
  @bare "mishka-runner-test:bare"
  @image "mishka-runner-test:socat"

  setup :repository

  setup %{tmp_dir: tmp_dir} do
    path =
      "PATH" |> System.get_env() |> String.split(":") |> Enum.reject(&(&1 =~ "test/support/bin"))

    env(%{"PATH" => Enum.join(path, ":"), "MISHKA_RUNNER_IMAGE" => @image})
    image!(tmp_dir, @image, @base <> "RUN apk add --no-cache socat\n")

    site = StandInSite.new()
    # The path of a socket is short, and a test's own folder is not.
    home = "/tmp/mr-#{System.unique_integer([:positive])}"
    on_exit(fn -> File.rm_rf!(home) end)
    Pairing.keep(site.pairing, home)

    {:ok, host} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false])
    {:ok, port} = :inet.port(host)

    opts = [
      home: home,
      pairing: site.pairing,
      http: StandInSite.http(site),
      find: fn "hex.test" -> {:ok, [{{127, 0, 0, 1}, port}]} end,
      grace: 1,
      report_ms: 0
    ]

    start_supervised!(%{id: :runner, start: {Loop, :start, [opts]}, type: :supervisor})
    %{site: site, home: home, host: host}
  end

  # An image a build starts from is not one Docker can name afterwards, so each has its own tag.
  defp image!(tmp_dir, tag, text) do
    folder = Path.join(tmp_dir, "image")
    File.mkdir_p!(folder)
    File.write!(Path.join(folder, "Dockerfile"), text)
    docker(["build", "--quiet", "--tag", tag, folder])
  end

  defp docker(args) do
    {said, 0} = System.cmd("docker", args)
    String.trim(said)
  end

  defp check(key, run, seconds \\ 60), do: %{key: key, run: run, needs: nil, seconds: seconds}

  test "a check sees its files and nothing else, and leaves no container", context do
    %{site: site, home: home, base: base, tmp_dir: tmp_dir} = context
    assert_receive {"poll", %{"boxes" => boxes}, _conn}
    assert "container" in boxes

    {patch, tree} = patch(tmp_dir, base, [{%{"price.txt" => "right\n"}, "the fix"}])

    checks = [
      check("files", "cat price.txt"),
      check("user", "id -u"),
      check("network", "ls /sys/class/net"),
      check("root", "touch /mine"),
      check("history", "touch .git/mine"),
      check("machine", "ls #{home}"),
      check("socket", "ls /var/run/docker.sock"),
      check("rights", "grep -E 'CapEff|NoNewPrivs' /proc/self/status"),
      check("changes", "echo mine > price.txt && touch $HOME/kept /tmp/gone"),
      check("put-back", "cat price.txt; ls $HOME /tmp"),
      check("slow", "trap '' TERM; echo begun; sleep 1000", 2)
    ]

    work = StandInSite.check(site, patch, base: base, checks: checks, first: "files")
    StandInSite.hand(site, [work])
    report = told(StandInSite.task(work))
    assert %{"ended" => "done", "tree" => ^tree, "commits" => 1} = report

    results =
      for %{"at" => "head"} = one <- report["checks"],
          into: %{},
          do: {one["key"], {one["state"], one["lines"]}}

    {user, 0} = System.cmd("id", ["-u"])
    assert results["files"] == {"passed", ["right"]}
    assert results["user"] == {"passed", [String.trim(user)]}
    assert results["network"] == {"passed", ["lo"]}

    for closed <- ["root", "history", "machine", "socket"],
        do: assert({closed, elem(results[closed], 0)} == {closed, "failed"})

    assert results["rights"] == {"passed", ["CapEff:\t0000000000000000", "NoNewPrivs:\t1"]}
    assert {"passed", []} = results["changes"]
    assert {"passed", ["right" | listed]} = results["put-back"]
    assert "kept" in listed
    refute "gone" in listed
    assert {"no_result", ["begun"]} = results["slow"]

    assert docker(["ps", "--all", "--quiet", "--filter", "label=mishka-runner"]) == ""
  end

  test "a push makes its commits in the box and sends them from outside", context do
    %{site: site, home: home, base: base, tmp_dir: tmp_dir} = context
    address = "https://code.test/acme/shop"
    env(%{"MISHKA_RUNNER_PUSHES_TO" => address})
    {patch, tree} = patch(tmp_dir, base, [{%{"price.txt" => "right\n"}, "the fix"}])
    order = StandInSite.push(site, patch, tree, base: base, repository: address)

    StandInSite.ordered(site, order)
    refute_received {"report", _failed, _conn}

    pushed = ["-C", Path.join(tmp_dir, "shop"), "rev-parse", "auto/12-a1b2c3^{tree}"]
    assert System.cmd("git", pushed) == {tree <> "\n", 0}
    assert Path.wildcard(Path.join(home, "tasks/*")) == []
    assert docker(["ps", "--all", "--quiet", "--filter", "label=mishka-runner"]) == ""
  end

  test "a check reaches a host on the list, and no other", context do
    %{site: site, base: base, tmp_dir: tmp_dir, host: host} = context

    hello = TlsHello.hello("hex.test")

    # The host, outside of the box: it answers the hello of its own name.
    spawn_link(fn ->
      {:ok, box} = :gen_tcp.accept(host)
      {:ok, ^hello} = :gen_tcp.recv(box, byte_size(hello))
      :gen_tcp.send(box, "heard you\n")
      :gen_tcp.close(box)
    end)

    to = fn host, said ->
      "echo #{Base.encode64(said)} | base64 -d | socat -t 10 - PROXY:127.0.0.1:#{host}:443,proxyport=41414"
    end

    checks = [
      check("listed", to.("hex.test", hello)),
      check("other", to.("other.test", hello)),
      check("another-name", to.("hex.test", TlsHello.hello("another.test")) <> " | grep heard"),
      check("network", "ls /sys/class/net"),
      check("door", "touch /door/mine")
    ]

    {patch, _tree} = patch(tmp_dir, base, [{%{"price.txt" => "right\n"}, "the fix"}])
    work = StandInSite.check(site, patch, base: base, checks: checks, hosts: ["hex.test"])
    StandInSite.hand(site, [work])
    report = told(StandInSite.task(work))

    assert [
             {"passed", ["heard you"]},
             {"failed", _said},
             {"failed", _nothing},
             {"passed", ["lo"]},
             {"failed", _no}
           ] = Enum.map(report["checks"], &{&1["state"], &1["lines"]})

    assert report["refused"] == [
             %{"host" => "another.test", "times" => 1},
             %{"host" => "other.test", "times" => 1}
           ]
  end

  test "an image with no way out has no result for work with hosts", context do
    %{site: site, base: base, tmp_dir: tmp_dir} = context
    image!(tmp_dir, @bare, @base)
    env(%{"MISHKA_RUNNER_IMAGE" => @bare})
    {patch, _tree} = patch(tmp_dir, base, [{%{"price.txt" => "right\n"}, "the fix"}])
    asks = [base: base, checks: [check("files", "cat price.txt")]]

    work = StandInSite.check(site, patch, [hosts: ["hex.test"]] ++ asks)
    StandInSite.hand(site, [work])
    assert %{"checks" => [%{"state" => "no_result", "why" => why}]} = told(StandInSite.task(work))
    assert why =~ "The image has no socat, so it has no way out."
  end

  @node "mishka-runner-test:node"
  @lines Path.expand("../../../test/fixtures/coding/js_checks.json", __DIR__)

  # The project of the checks of the pack "JS and TypeScript", in a folder of its repository.
  @project %{
    "apps/web/package.json" => """
    {"name": "shop", "version": "1.0.0", "type": "module",
     "scripts": {"test": "node --test", "build": "mkdir -p dist && cp price.js dist/price.js"}}
    """,
    "apps/web/package-lock.json" => """
    {"name": "shop", "version": "1.0.0", "lockfileVersion": 3, "packages": {"": {"name": "shop", "version": "1.0.0"}}}
    """,
    "apps/web/price.js" => "export const price = () => 2;\n",
    "apps/web/price.test.js" => """
    import test from "node:test";
    import assert from "node:assert";
    import { price } from "./price.js";
    test("the price", () => assert.equal(price(), 1));
    """
  }

  test "the site's lines for a JavaScript project run as they are", context do
    %{site: site, base: base, tmp_dir: tmp_dir} = context
    image!(tmp_dir, @node, @base <> "RUN apk add --no-cache nodejs npm\n")
    env(%{"MISHKA_RUNNER_IMAGE" => @node})
    %{"setup" => setup, "checks" => checks} = @lines |> File.read!() |> JSON.decode!()

    fix = %{"apps/web/price.js" => "export const price = () => 1;\n"}
    {patch, _tree} = patch(tmp_dir, base, [{@project, "a failing test"}, {fix, "the fix"}])

    work =
      StandInSite.check(site, patch, base: base, setup: setup, checks: checks, first: "js.test")

    StandInSite.hand(site, [work])
    report = told(StandInSite.task(work))

    assert %{"ended" => "done", "checks" => [first, tests, bundle]} = report
    assert %{"key" => "js.test", "at" => "first", "state" => "failed"} = first
    assert Enum.any?(first["lines"], &(&1 =~ "test at price.test.js:4"))
    assert %{"key" => "js.test", "at" => "head", "state" => "passed"} = tests
    assert %{"key" => "js.bundle", "state" => "passed"} = bundle
    assert "0 KB of JavaScript, compressed. The limit is 20 KB." in bundle["lines"]
  end

  test "a stop leaves no container", %{site: site, base: base, tmp_dir: tmp_dir} do
    {patch, _tree} = patch(tmp_dir, base, [{%{"price.txt" => "right\n"}, "the fix"}])
    checks = [check("quick", "true"), check("slow", "trap '' TERM; sleep 1000")]
    work = StandInSite.check(site, patch, base: base, checks: checks)
    task = StandInSite.task(work)
    StandInSite.hand(site, [work])

    receive do
      {"checked", %{"checks" => [_quick]}, _conn} -> :ok
    after
      60_000 -> flunk("The first check was not told.")
    end

    StandInSite.hand(site, [], [%{order: "stop", task: task, attempt: 1, round: 1}])
    assert %{"ended" => "stopped"} = told(task)
    assert docker(["ps", "--all", "--quiet", "--filter", "label=mishka-runner"]) == ""
  end

  defp told(task) do
    receive do
      {"checked", %{"task" => ^task, "ended" => nil}, _conn} -> told(task)
      {"checked", %{"task" => ^task} = report, _conn} -> report
    after
      120_000 -> flunk("The end of the checks was not told.")
    end
  end
end
