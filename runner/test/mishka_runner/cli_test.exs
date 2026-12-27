# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.CLITest do
  use ExUnit.Case

  import ExUnit.{CaptureIO, CaptureLog}

  alias MishkaRunner.{CLI, Pairing}
  alias MishkaRunner.Test.StandInSite

  @moduletag :tmp_dir
  @code "ABCD-1234"

  setup %{tmp_dir: tmp_dir} do
    home = Path.join(tmp_dir, "home")
    before = System.get_env("MISHKA_RUNNER_HOME")
    System.put_env("MISHKA_RUNNER_HOME", home)
    on_exit(fn -> System.put_env(%{"MISHKA_RUNNER_HOME" => before}) end)
    %{site: StandInSite.new(), home: home}
  end

  defp run(site, args), do: with_io(fn -> CLI.main(args, http: StandInSite.http(site)) end)

  defp pair(site, address \\ "https://site.test"),
    do: run(site, ~w(pair --site #{address} --code #{@code}))

  defp accepts(%{pairing: pairing} = site) do
    StandInSite.answers(site, "pair", 200, %{
      machine: pairing.machine,
      name: pairing.name,
      key: pairing.key,
      public_key: Base.encode64(pairing.public_key),
      hub: "https://site.test/mcp/dev"
    })
  end

  test "a code is exchanged for the machine's key, which is shown nowhere", context do
    %{site: site, home: home} = context
    accepts(site)
    assert {0, said} = pair(site)
    assert said =~ ~s(This machine is "desk" on https://site.test now.)
    refute said =~ site.pairing.key
    assert Pairing.read(home) == {:ok, site.pairing}

    assert_receive {"pair", asked, conn}

    assert %{
             "code" => @code,
             "agents" => ["claude_code", "codex", "opencode"],
             "boxes" => ["open"]
           } = asked

    refute conn.query_string =~ @code

    assert {1, "This machine is paired already." <> _rest} = pair(site)
  end

  test "a machine without a box says so when it is paired", %{site: site} do
    boxes = Application.fetch_env!(:mishka_runner, :boxes)
    Application.put_env(:mishka_runner, :boxes, [])
    on_exit(fn -> Application.put_env(:mishka_runner, :boxes, boxes) end)

    accepts(site)
    assert {0, said} = pair(site)
    assert said =~ "It has no box to run work in yet"
  end

  test "a code that is not valid, a strange answer and a redirect pair nothing", context do
    %{site: site, home: home} = context

    for {status, body, says} <- [
          {404, %{error: "not_valid"}, "This code is not valid."},
          {200, %{hello: "world"}, "The site did not answer as"},
          {200, %{machine: "m", key: "k", public_key: "short"}, "The site did not answer as"},
          {302, %{}, "The site answered 302."}
        ] do
      StandInSite.answers(site, "pair", status, body)
      assert {1, said} = pair(site)
      assert said =~ says
    end

    assert Pairing.read(home) == :none
  end

  test "a code is not sent in the clear", %{site: site} do
    assert {1, "The address must begin with https://" <> _rest} = pair(site, "http://site.test")
    refute_received {"pair", _asked, _conn}
  end

  test "status and unpair", %{site: site, home: home} do
    assert {1, "This machine is not paired yet." <> _rest} = run(site, ["status"])
    Pairing.keep(site.pairing, home)
    assert {0, said} = run(site, ["status"])
    assert said =~ ~s("desk" on https://site.test)
    assert said =~ "The site last answered: never"
    refute said =~ site.pairing.key

    assert {0, "The key is gone" <> _rest} = run(site, ["unpair"])
    assert Pairing.read(home) == :none
  end

  test "run takes work until the site does not know the machine", %{site: site, home: home} do
    assert {1, "This machine is not paired yet." <> _rest} = run(site, ["run"])
    Pairing.keep(site.pairing, home)
    StandInSite.answers(site, "poll", 401, %{error: "not_valid"})

    capture_log(fn ->
      {code, said} = fn -> run(site, ["run"]) end |> Task.async() |> Task.await()
      assert code == 1
      assert said =~ "Pair it again."
    end)

    assert Pairing.read(home) == :none
  end

  test "a key others can read is not used", %{site: site, home: home} do
    Pairing.keep(site.pairing, home)
    File.chmod!(Path.join(home, "pairing"), 0o644)
    assert {1, "Others can read the key" <> _rest} = run(site, ["run"])
  end

  test "it says its version, paired or not", %{site: site} do
    assert run(site, ["version"]) == {0, MishkaRunner.version() <> "\n"}
  end

  test "what the computer itself lacks is said by the name of its package" do
    assert CLI.lacks() == nil
    assert CLI.lacks({false, false}) =~ "libssl3"
    assert CLI.lacks({true, false}) =~ "ca-certificates"
  end

  test "anything else shows how it is used", %{site: site} do
    for args <- [[], ["dance"], ["pair"], ["pair", "--site", "https://site.test"], ["run", "--x"]] do
      assert {2, said} = run(site, args)
      assert said =~ "mishka-runner pair --site"
    end
  end
end
