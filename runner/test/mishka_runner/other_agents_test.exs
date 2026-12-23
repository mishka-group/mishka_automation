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

  setup %{tmp_dir: tmp_dir} do
    site = StandInSite.new()
    home = Path.join(tmp_dir, "home")
    Pairing.keep(site.pairing, home)

    opts = [home: home, pairing: site.pairing, http: StandInSite.http(site), report_ms: 0]
    start_supervised!(%{id: :runner, start: {Loop, :start, [opts]}, type: :supervisor})
    assert_receive {"poll", _first, _conn}
    %{site: site, home: home}
  end

  # Hands out a task for `agent` and answers its id.
  defp hand(%{site: site, base: base}, agent, prompt, changes \\ []) do
    work =
      StandInSite.work(site, [base: base, agent: agent, prompt: prompt, dollars: nil] ++ changes)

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

  for {agent, id, again} <- [
        {"codex", "0199a213-81c0-7800-8aa1-bbab2a035a53", " resume "},
        {"opencode", "ses_d5aef1e99ffeieEqck5ijimpU8", " --session "}
      ] do
    @agent agent
    @id id
    @again again <> id

    test "#{agent}: a task runs from its start to its end", context do
      {texts, last} = context |> hand(@agent, "work on it") |> told()
      assert Enum.any?(texts, &(&1 =~ ~r/\AShell: .*ls\z/))
      assert List.last(texts) == "All done."
      assert %{"ended" => "done", "session" => @id, "turn" => 2} = last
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

  test "opencode: its answers are added up, and the dollars end it", context do
    {_texts, last} = context |> hand("opencode", "work", dollars: 2.5) |> told()
    assert %{"ended" => "done", "cost" => 0.5} = last

    {_texts, last} = context |> hand("opencode", "dear", dollars: 2.5) |> told()

    assert %{"ended" => "limit", "cost" => 2.5, "why" => "It reached the most it may cost."} =
             last
  end

  test "codex: a limit in dollars is one it can't keep, so it does not start", context do
    task = hand(context, "codex", "work", dollars: 2.5)
    assert {[], %{"ended" => "failed", "turn" => 0, "why" => why}} = told(task)
    assert why == "This agent does not say what it costs, so it can't keep a limit in dollars."
    refute context.home |> Session.folder(task) |> Path.join("seen") |> File.exists?()
  end
end
