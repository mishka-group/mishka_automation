# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.OtherAgentsTest do
  @moduledoc "What `MishkaRunner.LoopTest` shows with Claude Code, with the stand-ins of the others."

  use ExUnit.Case

  import MishkaRunner.Test.Repository

  alias MishkaRunner.{Loop, Pairing, Session}
  alias MishkaRunner.Test.StandInSite

  @moduletag :tmp_dir

  setup :repository

  setup do
    env(%{
      "CODEX_API_KEY" => "key-of-codex",
      "MAKER_KEY" => "key-of-the-maker",
      "MISHKA_RUNNER_OPENCODE_ADDRESS" => "https://api.maker.test/v1",
      "MISHKA_RUNNER_OPENCODE_KEY" => "MAKER_KEY"
    })

    site = StandInSite.new()
    # The path of a door's socket is short, and a test's own folder is not.
    home = "/tmp/mr-#{System.unique_integer([:positive])}"
    on_exit(fn -> File.rm_rf!(home) end)
    Pairing.keep(site.pairing, home)
    opts = [home: home, pairing: site.pairing, report_ms: 0] ++ StandInSite.reached(site)
    start_supervised!(%{id: :runner, start: {Loop, :start, [opts]}, type: :supervisor})
    assert_receive {"poll", _first, _conn}
    %{site: site, home: home}
  end

  # Hands out a task for `agent` and answers its id.
  defp hand(%{site: site, base: base}, agent, prompt, changes \\ []) do
    work =
      StandInSite.work(site, [base: base, agent: agent, prompt: prompt] ++ changes)

    StandInSite.hand(site, [work])
    StandInSite.task(work)
  end

  # What was said up to the end, and the last report.
  defp told(task, texts \\ []) do
    assert_receive {"report", %{"task" => ^task} = report, _conn}
    texts = texts ++ Enum.map(report["lines"], & &1["text"])
    if report["ended"], do: {texts, report}, else: told(task, texts)
  end

  defp seen(home, task) do
    home
    |> Session.folder(task)
    |> Path.join("seen")
    |> File.read!()
    |> String.split("\n", trim: true)
  end

  for {agent, id, again, key, path} <- [
        {"codex", "0199a213-81c0-7800-8aa1-bbab2a035a53", " resume ", "key-of-codex",
         "/v1/responses"},
        {"opencode", "ses_d5aef1e99ffeieEqck5ijimpU8", " --session ", "key-of-the-maker",
         "/v1/chat/completions"}
      ] do
    @agent agent
    @id id
    @again again <> id
    @key key
    @path path

    test "#{agent}: a task runs from its start to its end", context do
      {texts, last} = context |> hand(@agent, "work on it") |> told()
      assert Enum.any?(texts, &(&1 =~ ~r/\AShell: .*ls\z/))
      assert List.last(texts) == "All done."
      assert %{"ended" => "done", "session" => @id, "turn" => 2} = last

      # It asked its model at the door, which has the key and counts.
      assert %{"tokens" => [%{"in" => 1_000, "out" => 200}], "spent" => 0.002} = last
      assert_received {"model", _question, %{request_path: @path} = conn}
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer " <> @key]
    end

    test "#{agent}: one that falls over goes on with the same conversation", context do
      task = hand(context, @agent, "crash")
      assert {["I fall over.", "All done."], %{"ended" => "done", "turn" => 2}} = told(task)
      assert [first, second] = seen(context.home, task)
      refute first =~ @id
      assert second =~ @again
      assert second =~ "| You were interrupted."
    end

    test "#{agent}: a stop of the site ends it", context do
      task = hand(context, @agent, "wait")
      assert_receive {"report", %{"task" => ^task, "lines" => [%{"text" => "I wait."}]}, _conn}
      StandInSite.hand(context.site, [], [%{order: "stop", task: task, attempt: 1}])
      assert {_texts, %{"ended" => "stopped"}} = told(task)
      assert "ended" in seen(context.home, task)
    end

    test "#{agent}: an error of its own is the reason", context do
      {_texts, last} = context |> hand(@agent, "refused") |> told()
      assert %{"ended" => "failed", "why" => "The key is not valid."} = last
    end
  end

  test "opencode: what it says its answers cost is added up, beside what the door counts",
       context do
    {_texts, last} = context |> hand("opencode", "work", dollars: 2.5) |> told()
    assert %{"ended" => "done", "cost" => 0.5, "spent" => 0.002} = last
  end
end
