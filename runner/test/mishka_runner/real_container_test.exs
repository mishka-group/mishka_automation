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
  alias MishkaRunner.Test.StandInSite

  @moduletag :container
  @moduletag :tmp_dir
  @moduletag timeout: 300_000
  @moduletag files: %{"price.txt" => "wrong\n"}

  # A shell, git and nothing else.
  @image "alpine/git:v2.56.1"

  setup :repository

  setup %{tmp_dir: tmp_dir} do
    path =
      "PATH" |> System.get_env() |> String.split(":") |> Enum.reject(&(&1 =~ "test/support/bin"))

    env(%{"PATH" => Enum.join(path, ":"), "MISHKA_RUNNER_IMAGE" => @image})
    docker(["pull", "--quiet", @image])

    site = StandInSite.new()
    home = Path.join(tmp_dir, "home")
    Pairing.keep(site.pairing, home)

    opts = [
      home: home,
      pairing: site.pairing,
      http: StandInSite.http(site),
      grace: 1,
      report_ms: 0
    ]

    start_supervised!(%{id: :runner, start: {Loop, :start, [opts]}, type: :supervisor})
    %{site: site, home: home}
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
