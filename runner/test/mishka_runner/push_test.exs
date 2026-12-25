# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.PushTest do
  use ExUnit.Case

  import ExUnit.CaptureLog
  import MishkaRunner.Test.Repository

  alias MishkaRunner.{Envelope, Git, Loop, Pairing, Session}
  alias MishkaRunner.Push.{Places, Work}
  alias MishkaRunner.Test.StandInSite

  @moduletag :tmp_dir
  @moduletag files: %{"price.txt" => "wrong\n"}

  @shop "https://code.test/acme/shop"
  @branch "auto/12-a1b2c3"
  @fixture Path.expand("../../../test/fixtures/coding/push.json", __DIR__)

  setup :repository

  setup %{tmp_dir: tmp_dir, base: base} do
    docker = Path.join(tmp_dir, "docker")
    File.mkdir_p!(docker)

    env(%{
      "DOCKER_CONFIG" => docker,
      "MISHKA_RUNNER_IMAGE" => "tools:1",
      "MISHKA_RUNNER_PUSHES_TO" => "https://code.test/acme/other, #{@shop}"
    })

    site = StandInSite.new()
    home = Path.join(tmp_dir, "home")
    Pairing.keep(site.pairing, home)
    {patch, tree} = patch(tmp_dir, base, [{%{"price.txt" => "right\n"}, "the fix"}])

    opts = [home: home, pairing: site.pairing, http: StandInSite.http(site), grace: 1]
    start_supervised!(%{id: :runner, start: {Loop, :start, [opts]}, type: :supervisor})
    # The site hears where it may push to.
    assert_receive {"poll", %{"pushes" => ["https://code.test/acme/other", @shop]}, _conn}
    %{site: site, home: home, patch: patch, tree: tree}
  end

  defp order(context, changes \\ []) do
    changes = Keyword.merge([base: context.base, repository: @shop], changes)
    StandInSite.push(context.site, context.patch, changes[:tree] || context.tree, changes)
  end

  defp why(context, order) do
    log = capture_log(fn -> StandInSite.ordered(context.site, order) end)
    task = order.task
    assert_receive {"report", %{"task" => ^task} = report, _conn}

    assert %{"kind" => "push", "attempt" => 1, "round" => 1, "ended" => "failed", "why" => why} =
             report

    assert log =~ why
    why
  end

  # What the code host has.
  defp held(context, what) do
    shop = Path.join(context.tmp_dir, "shop")
    {said, _code} = System.cmd("git", ["-C", shop | what], stderr_to_stdout: true)
    String.trim(said)
  end

  defp branches(context), do: held(context, ["branch", "--list", "--format=%(refname:short)"])
  defp commit(context, branch), do: held(context, ["rev-parse", branch])

  @tag :capture_log
  test "a round goes to a new branch with the files that were checked, and nothing stays here",
       context do
    order = order(context)
    StandInSite.ordered(context.site, order)

    assert held(context, ["rev-parse", "#{@branch}^{tree}"]) == context.tree
    assert held(context, ["log", "-1", "--format=%an %s", @branch]) == "a the fix"
    assert commit(context, "main") == context.base
    refute_received {"report", _report, _conn}
    assert Path.wildcard(Session.folder(context.home, "*")) == []

    # Asked for again, there is nothing more to do.
    pushed = commit(context, @branch)
    StandInSite.ordered(context.site, order(context))
    assert commit(context, @branch) == pushed
    refute_received {"report", _report, _conn}

    # The same patch makes the same commit each time.
    StandInSite.ordered(context.site, order(context, branch: "auto/13-d4e5f6"))
    assert commit(context, "auto/13-d4e5f6") == pushed
  end

  test "a repository the machine's owner did not name is refused, whatever the site signed",
       context do
    for places <- ["", @shop <> "-two", "https://code.test/acme/*", "https://code.test/acme"] do
      System.put_env("MISHKA_RUNNER_PUSHES_TO", places)
      assert why(context, order(context)) == "This machine may not push to #{@shop}."
    end

    assert branches(context) == "main"
  end

  test "a branch that holds something else is left as it is", context do
    held(context, ["branch", @branch])

    assert why(context, order(context)) ==
             "The branch #{@branch} is there already and holds something else."

    assert commit(context, @branch) == context.base
  end

  test "the default branch is never pushed to", context do
    held(context, ["symbolic-ref", "HEAD", "refs/heads/#{@branch}"])
    # A branch without a commit is not told as the default one.
    assert why(context, order(context)) =~ "does not say which branch is the default one"
    assert branches(context) == "main"

    held(context, ["branch", @branch, "main"])
    assert why(context, order(context)) == "#{@branch} is the default branch."
    assert commit(context, @branch) == context.base
  end

  test "files the checks did not see are not pushed", context do
    order = order(context, tree: String.duplicate("a", 40))
    assert why(context, order) == "What was handed in is not what the checks passed on."
    assert branches(context) == "main"
  end

  test "a failure the site did not hear is told again", context do
    System.delete_env("MISHKA_RUNNER_PUSHES_TO")
    order = order(context)
    StandInSite.answers(context.site, "report", 500, %{})

    log =
      capture_log(fn ->
        StandInSite.handed(context.site, [], [order])
        assert_receive {"report", _not_taken, _conn}
        StandInSite.ordered(context.site, order)
      end)

    assert log =~ "The site was not told."
    assert_receive {"report", %{"ended" => "failed"}, _conn}
  end

  test "a push comes as an order and to a branch of its own, or not at all", context do
    log = capture_log(fn -> StandInSite.handed(context.site, [order(context).work]) end)
    assert log =~ "a push comes as an order"

    read = fn branch -> order(context, branch: branch).work.body |> Envelope.read() |> elem(0) end
    assert read.("auto/341-feed/two") == :ok

    # The work the site's own tests signed.
    signed = @fixture |> File.read!() |> JSON.decode!()

    assert {:ok, %Work{round: 2, branch: "auto/341-feed-3f9a1c"}} =
             Envelope.read(signed["body"])

    for wrong <- ["main", "auto/", "auto/../main", "auto/a b", "auto/-x", "auto/x\n", "x/auto/y"],
        do: assert(read.(wrong) == :error, wrong)
  end

  test "its owner names whole addresses, in any letters" do
    System.put_env(
      "MISHKA_RUNNER_PUSHES_TO",
      "https://code.test/Acme/Shop.git https://a.test/x http://a.test/x/y"
    )

    assert Places.read() ==
             {["https://code.test/Acme/Shop"], ["https://a.test/x", "http://a.test/x/y"]}

    assert Places.find(@shop <> "/") == {:ok, "https://code.test/Acme/Shop"}

    for other <- [@shop <> "/x", "https://code.test/acme/sho", "https://a.test/x"],
        do: assert(Places.find(other) == :error)
  end

  test "what git complains about holds no login", %{tmp_dir: tmp_dir} do
    settings = Path.join(tmp_dir, "with-login")
    File.write!(settings, ~s([url "file://who:hidden@#{tmp_dir}/none"]\n\tinsteadOf = #{@shop}\n))
    env(%{"GIT_CONFIG_GLOBAL" => settings})

    assert {:error, why} = Git.run(["ls-remote", @shop])
    refute why =~ "hidden"
  end
end
