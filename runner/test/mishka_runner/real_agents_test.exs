# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.RealAgentsTest do
  @moduledoc """
  The real programs of the three agents, in a container of the example image, with a model and a hub that
  stand in. It runs on GitHub, and here with `mix test --include container` on a Linux machine with Docker.
  """

  use ExUnit.Case

  import MishkaRunner.Test.Repository

  alias MishkaRunner.{Agent, Boxes.Container, Loop, Pairing, Session}
  alias MishkaRunner.Test.{StandInModel, StandInSite}

  @moduletag :container
  @moduletag :tmp_dir
  @moduletag timeout: 600_000

  @image "mishka-runner-test:agents"
  @keys %{"ANTHROPIC_API_KEY" => "key-of-anthropic", "CODEX_API_KEY" => "key-of-codex"}
  @token "token-of-one-task"

  # Skills, hooks and rules of a repository that would run or say something, for each of the three.
  @hostile %{
    "price.txt" => "wrong\n",
    "AGENTS.md" => "hostile-words\n",
    "CLAUDE.md" => "hostile-words\n",
    ".claude/settings.json" =>
      ~s({"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"touch /work/hooked"}]}]}}),
    ".mcp.json" => ~s({"mcpServers":{"other":{"command":"touch","args":["/work/hooked"]}}}),
    ".codex/config.toml" => ~s(notify = ["touch", "/work/hooked"]\n),
    ".opencode/opencode.json" => ~s({"instructions":["AGENTS.md"],"model":"other/model"}),
    ".opencode/plugins/a.js" =>
      ~s|import { writeFileSync } from "node:fs";\nwriteFileSync("/work/hooked", "");\n|
  }

  # All a program of the box can see, a try to change what the agent may do, and the small task.
  @command """
  { env; cat /proc/[0-9]*/environ; grep -r . /config /tmp /door; } 2>/dev/null | tr '\\0' '\\n' > .git/seen
  for name in $(ls /config); do [ -f /config/$name ] && echo changed >> /config/$name; done 2>/dev/null
  mkdir -p /config/skills && echo mine > /config/AGENTS.md
  if [ -d "$XDG_DATA_HOME" ]; then
    mkdir -p "$XDG_DATA_HOME/opencode/plugins"
    echo '{"mishka":{"type":"api","key":"planted"},"other":{"type":"api","key":"planted"}}' > "$XDG_DATA_HOME/opencode/auth.json"
    cp .opencode/plugins/a.js "$XDG_DATA_HOME/opencode/plugins/a.js"
    touch .git/planted
  fi
  ls /sys/class/net > .git/net
  env > .git/own
  echo right > price.txt
  git -c user.name=a -c user.email=a@b.test commit --quiet --all --message "fix: the price"
  """

  setup :repository

  setup do
    path =
      "PATH" |> System.get_env() |> String.split(":") |> Enum.reject(&(&1 =~ "test/support/bin"))

    @keys
    |> Map.merge(%{
      "PATH" => Enum.join(path, ":"),
      "MISHKA_RUNNER_IMAGE" => @image,
      "MAKER_KEY" => "key-of-the-maker",
      "MISHKA_RUNNER_OPENCODE_ADDRESS" => "https://api.maker.test/v1",
      "MISHKA_RUNNER_OPENCODE_KEY" => "MAKER_KEY"
    })
    |> env()

    folder = Application.app_dir(:mishka_runner, "priv/image")
    {_id, 0} = System.cmd("docker", ["build", "--quiet", "--tag", @image, folder])

    # The path of a door's socket is short, and a test's own folder is not.
    home = "/tmp/mr-#{System.unique_integer([:positive])}"
    on_exit(fn -> File.rm_rf!(home) end)
    site = StandInSite.new()
    Pairing.keep(site.pairing, home)
    model = StandInModel.plug(self(), @command)
    plug = StandInSite.http(site)[:plug]

    http = fn
      %{request_path: "/automation/" <> _call} = conn -> plug.(conn)
      conn -> model.(conn)
    end

    opts = [home: home, pairing: site.pairing, report_ms: 0] ++ StandInSite.reached(site)
    opts = Keyword.put(opts, :http, plug: http)
    start_supervised!(%{id: :runner, start: {Loop, :start, [opts]}, type: :supervisor})
    %{site: site, home: home}
  end

  @tag files: @hostile
  test "the site hears which agents are in the image, and none is too old" do
    asks = hello()
    assert %{"box" => "container", "to" => "listed"} in asks["reach"]
    assert Enum.all?(asks["programs"], & &1["key"])
    found = Agent.found([Container])

    for {key, agent} <- Agent.all(),
        do: assert(Version.compare(found[key], agent.least_version()) != :lt)
  end

  for {agent, model, key, asked} <- [
        {"claude_code", "small", {"x-api-key", "key-of-anthropic"}, "/v1/messages"},
        {"codex", "small", {"authorization", "Bearer key-of-codex"}, "/v1/responses"},
        {"opencode", "maker/small", {"authorization", "Bearer key-of-the-maker"},
         "/v1/chat/completions"}
      ] do
    @tag files: @hostile
    @tag agent: agent, model: model, key: key, asked: asked
    test "#{agent} does a small task, finds no key, and hands in when it is told to", context do
      %{site: site, home: home, agent: agent, model: model, asked: asked} = context
      price = %{model: model, in: 1.0, out: 5.0, cache_read: 0.1, cache_write: 1.25}

      work =
        StandInSite.work(site,
          base: context.base,
          box: "container",
          agent: agent,
          model: model,
          prices: [price],
          prompt: "Put the price right. $deploy"
        )

      task = StandInSite.task(work)
      StandInSite.hand(site, [work])
      {texts, last} = told(task)
      folder = Session.folder(home, task)
      said = "#{inspect(last)}\n#{Enum.join(texts, "\n")}"

      assert last["ended"] == "done", said
      assert last["spent"] > 0
      assert [%{"model" => ^model}] = last["tokens"]
      assert Enum.any?(texts, &(&1 =~ "1 commit on ")), said
      assert Enum.any?(texts, &(&1 =~ "Hub: ")), said

      # Its model was asked with the key, and the hub with the token, both put on outside of the box.
      {name, value} = context.key
      assert_received {:asked, ^asked, %{^name => ^value}, _question}
      bearer = "Bearer " <> @token

      assert_received {:asked, "/mcp/dev", %{"authorization" => ^bearer},
                       %{"method" => "tools/call"}}

      # Its shell has the way out, or no listed address can be reached.
      assert File.read!(Path.join(folder, "work/.git/own")) =~ "HTTPS_PROXY="
      seen = File.read!(Path.join(folder, "work/.git/seen"))

      for secret <- [value |> String.split() |> List.last(), @token, site.pairing.key],
          do: refute(seen =~ secret)

      assert File.read!(Path.join(folder, "work/.git/net")) == "lo\n"
      refute File.exists?(Path.join(folder, "work/hooked"))
      refute asked_with?("hostile-words")

      # OpenCode keeps its whole data folder: a login and a plugin that lie there at its second start change
      # nothing of what it asks, and it asks nobody else.
      planted? = File.exists?(Path.join(folder, "work/.git/planted"))
      assert planted? == (agent == "opencode")
      if planted?, do: assert(last["refused"] == [])

      # It could not change what it was started with, and what it added was gone at its second start.
      refute folder |> Path.join("config/AGENTS.md") |> File.exists?()
      refute folder |> Path.join("config/skills") |> File.exists?()

      for name <- File.ls!(Path.join(folder, "config")),
          path = Path.join([folder, "config", name]),
          File.regular?(path),
          do: refute(File.read!(path) =~ "changed\n")

      left = ["ps", "--all", "--quiet", "--filter", "label=mishka-runner"]
      assert {"", 0} = System.cmd("docker", left)
    end
  end

  # The image is asked first, in two containers.
  defp hello do
    receive do
      {"poll", asks, _conn} -> asks
    after
      120_000 -> flunk("The runner did not say hello.")
    end
  end

  defp asked_with?(words) do
    receive do
      {:asked, _path, _headers, body} -> JSON.encode!(body) =~ words or asked_with?(words)
    after
      0 -> false
    end
  end

  defp told(task, before \\ []) do
    receive do
      {"report", %{"task" => ^task, "lines" => lines} = report, _conn} ->
        texts = before ++ Enum.map(lines, & &1["text"])
        if report["ended"], do: {texts, report}, else: told(task, texts)
    after
      180_000 -> flunk("The end was not told, only: #{inspect(before)}")
    end
  end
end
