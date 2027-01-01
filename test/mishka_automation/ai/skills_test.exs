# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.SkillsTest do
  @moduledoc """
  The reads of a skill's files (#262, `MishkaAutomation.AI.Skills.ask/2`): one call sends at most
  three files in all its turns, each once, and a read past the limit is told so.
  """
  # The read events are global telemetry.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Skills, as: AISkills
  alias MishkaAutomation.Skills.Uses

  doctest AISkills

  describe "read_skill_file" do
    defp reader do
      files =
        for n <- 1..5,
            do: %{path: "notes/#{n}.md", kind: :reference, text: "File #{n}.", tokens: 1}

      named = Enum.map_join(files, " ", & &1.path)

      %{
        slug: "tone",
        description: "Any reply.",
        instructions: "Read #{named}.",
        skill_id: nil,
        version: 1,
        files: files
      }
    end

    defp reads(paths),
      do:
        for(
          path <- paths,
          do: %{name: AISkills.tool_name(), arguments: %{"skill" => "tone", "path" => path}}
        )

    defp request,
      do: %{
        site_id: Ecto.UUID.generate(),
        turn: 0,
        messages: [%{role: "user", content: "Write."}],
        tools: [%{name: AISkills.tool_name()}],
        skills: [reader()]
      }

    defp answer(calls),
      do: %MishkaAutomation.AI.Call.Answer{
        tool_calls: calls,
        text: "ok",
        usage: %{tokens_in: 10, tokens_out: 1, cost: 0.1}
      }

    defp ask!(turns) do
      call = fn sent ->
        send(self(), {:asked, sent})

        {:ok,
         %MishkaAutomation.AI.Call.Answer{tool_calls: Enum.at(turns, sent.turn, []), text: "ok"}}
      end

      AISkills.ask(request(), call)
    end

    defp asked do
      receive do
        {:asked, sent} -> sent
      after
        0 -> nil
      end
    end

    defp told(sent), do: sent.messages |> List.last() |> Map.fetch!(:content)

    test "one turn asking for twelve files sends three, then a turn with no tool" do
      ref = watch_telemetry([Uses.read_event()])
      paths = for n <- 1..12, do: "notes/#{rem(n - 1, 5) + 1}.md"

      assert {:ok, %{text: "ok"}} = ask!([reads(paths)])

      first = asked()
      assert [_tool] = first.tools
      second = asked()
      assert second.tools == []
      assert asked() == nil

      told = told(second)
      for n <- 1..3, do: assert(told =~ "File #{n}.")
      for n <- 4..5, do: refute(told =~ "File #{n}.")
      assert told =~ "limit of 3 skill files for this answer is reached"

      for _n <- 1..3, do: assert_receive({[:mishka_cms, :automation_skill, :read], ^ref, _m, _md})
      refute_receive {[:mishka_cms, :automation_skill, :read], ^ref, _m, _md}
    end

    test "a file is sent once, and the reads of every turn count toward three" do
      turns = [
        reads(["notes/1.md"]),
        reads(["notes/1.md", "notes/2.md"]),
        reads(["notes/3.md", "notes/4.md"])
      ]

      assert {:ok, _answer} = ask!(turns)

      _first = asked()
      second = asked()
      third = asked()
      fourth = asked()
      assert asked() == nil

      assert told(second) =~ "File 1."
      assert told(third) =~ "notes/1.md of the skill tone was sent above"
      refute told(third) =~ "File 1."
      assert told(third) =~ "File 2."
      assert told(fourth) =~ "File 3."
      assert told(fourth) =~ "limit of 3 skill files"
      refute told(fourth) =~ "File 4."
      assert fourth.tools == []
    end

    test "a slow-down after a read hands the reads so far on, and the next ask goes on from them" do
      ref = watch_telemetry([Uses.read_event()])
      event = Uses.read_event()

      slowed = fn
        %{turn: 0} -> {:ok, answer(reads(["notes/1.md"]))}
        %{turn: 1} -> {:snooze, 7}
      end

      assert {:snooze, 7, so_far} = AISkills.ask(request(), slowed, nil)
      assert_receive {^event, ^ref, _m, %{path: "notes/1.md"}}

      going_on = fn sent ->
        send(self(), {:asked, sent})
        {:ok, answer(if(sent.turn == 1, do: reads(["notes/1.md", "notes/2.md"]), else: []))}
      end

      assert {:ok, %{usage: %{tokens_in: 30, cost: cost}}} =
               AISkills.ask(request(), going_on, so_far |> JSON.encode!() |> JSON.decode!())

      assert_in_delta cost, 0.3, 0.0001
      second = asked()
      assert second.turn == 1
      assert told(second) =~ "File 1."
      third = asked()
      assert told(third) =~ "notes/1.md of the skill tone was sent above"
      assert told(third) =~ "File 2."
      assert asked() == nil
    end

    test "a slow-down before any read, or of a step that keeps none, is a plain one" do
      assert {:snooze, 7} = AISkills.ask(request(), fn _sent -> {:snooze, 7} end, nil)

      slowed = fn
        %{turn: 0} -> {:ok, answer(reads(["notes/1.md"]))}
        %{turn: 1} -> {:snooze, 7}
      end

      assert {:snooze, 7} = AISkills.ask(request(), slowed)
    end
  end
end
