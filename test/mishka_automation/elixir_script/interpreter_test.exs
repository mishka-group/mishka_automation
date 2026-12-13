# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ElixirScript.InterpreterTest do
  @moduledoc """
  The Elixir interpreter (#128): it walks the syntax tree and never compiles or evaluates a
  workflow's text, runs the issue's three examples, refuses each call outside its list with one
  sentence, makes no atom, and stops at its step, time and memory limits.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.ElixirScript.Interpreter

  defp run(code, globals \\ [], limits \\ %{}), do: Interpreter.run(code, globals, limits)

  defp code_paths,
    do: Enum.flat_map(:code.get_path(), &[~c"-pa", &1])

  defp atom?(name) do
    _atom = String.to_existing_atom(name)
    true
  rescue
    ArgumentError -> false
  end

  test "nothing under lib/ compiles or evaluates text, and code that asks to is refused" do
    called =
      for path <- Path.wildcard("lib/**/*.ex"),
          text = File.read!(path),
          banned <- ["Code.eval_string", "Code.compile_string", "Code.eval_quoted"],
          String.contains?(text, banned),
          do: {path, banned}

    assert called == []

    {:ok, ast} = Interpreter.parse(~S|Code.eval_string("1") && Code.eval_quoted(x)|)

    assert Enum.map(Interpreter.refused_calls(ast), & &1.call) ==
             ["Code.eval_string/1", "Code.eval_quoted/1"]
  end

  describe "the issue's examples" do
    test "a condition on a pipe" do
      globals = [
        steps: %{"fetch" => %{"output" => %{"status" => 200}}},
        input: %{"items" => [1, 2]}
      ]

      code = "steps.fetch.output.status == 200 and length(input.items) > 0"
      assert run(code, globals) == {:ok, true}
      assert run(code, Keyword.put(globals, :input, %{"items" => []})) == {:ok, false}
    end

    test "a Done when over the counts" do
      counts = [total: 3, needed: 2, ok: 3, refused: 1, failed: 0, open: 0]
      assert run("ok - refused >= 2 and failed == 0", counts) == {:ok, true}

      assert run("ok - refused >= 2 and failed == 0", Keyword.put(counts, :failed, 1)) ==
               {:ok, false}
    end

    test "a script that sums the items" do
      code = """
      items = input.input.items

      total =
        items
        |> Enum.map(fn item -> item.price * item.qty end)
        |> Enum.sum()

      %{total: total, big?: total > 1000}
      """

      items = [%{"price" => 400, "qty" => 2}, %{"price" => 300, "qty" => 1}]
      input = %{"input" => %{"items" => items}}

      assert run(code, input: input) == {:ok, %{"total" => 1100, "big?" => true}}
    end
  end

  test "each call outside the list is refused with one sentence naming it" do
    for {code, call} <- [
          {~S|System.cmd("ls", [])|, "System.cmd/2"},
          {~S|File.read!("x")|, "File.read!/1"},
          {"Process.sleep(1)", "Process.sleep/1"},
          {":erlang.halt()", ":erlang.halt/0"},
          {"defmodule A do end", "defmodule/2"},
          {~S|String.to_atom("x")|, "String.to_atom/1"},
          {~S|apply(System, :cmd, ["ls", []])|, "apply/3"}
        ] do
      assert {:error, %{reason: :refused, limit: nil, message: message}} = run(code)
      assert message == "It calls #{call}, which an Elixir expression may not call.", code
    end
  end

  test "a call it may not make is found before it runs, with its line" do
    {:ok, ast} = Interpreter.parse("x = 1\nSystem.halt()\nEnum.sum([x])")
    assert [%{call: "System.halt/0", line: 2, kind: :sandbox}] = Interpreter.refused_calls(ast)
  end

  test "reading code makes no atom, whatever names it holds" do
    names =
      for index <- 1..10_000, do: "never_seen_#{index}_#{System.unique_integer([:positive])}"

    code = Enum.join(names, " + ") <> " + :" <> Enum.join(names, " + :")

    # The atom table is the node's, and this node's app makes atoms of its own meanwhile, so the
    # count is read on a bare node of its own that holds only the code paths.
    {:ok, peer, _node} = :peer.start_link(%{connection: :standard_io, args: code_paths()})

    # The first parse loads the modules it needs; their atoms are not the code's.
    {:ok, _ast} = :peer.call(peer, Interpreter, :parse, ["warm + :up"])
    before = :peer.call(peer, :erlang, :system_info, [:atom_count])
    {:ok, ast} = :peer.call(peer, Interpreter, :parse, [code], 30_000)

    assert :peer.call(peer, :erlang, :system_info, [:atom_count]) == before
    :peer.stop(peer)
    refute Enum.any?(names, &atom?/1)

    # A name it does not have stays text when it runs too.
    assert {:error, %{message: message}} = run(hd(names))
    assert message =~ hd(names)
    assert Interpreter.unknown_names(ast, []) |> length() == 10_000
  end

  describe "its limits" do
    test "the step budget stops a long walk" do
      assert {:error, %{reason: :steps, limit: :steps}} =
               run("Enum.map(1..2000, fn x -> x end)")

      assert {:ok, 55} = run("Enum.sum(Enum.map(1..10, fn x -> x end))")
    end

    test "the time limit stops a call that runs too long" do
      assert {:error, %{reason: :time, limit: :time, message: message}} =
               run("Integer.pow(7, 1_000_000) > 1", [], %{time_ms: 5})

      assert message == "It ran past its limit of 5 ms and was stopped."
    end

    test "the memory limit stops one that holds too much" do
      assert {:error, %{reason: :memory, limit: :memory}} =
               run("Enum.to_list(1..10_000_000)", [], %{memory_mb: 2})
    end

    test "a stop is told in the language of the one who runs the code, not the walk's" do
      code = "s = \"#{String.duplicate("a", 10_000)}\"\ns <> s"

      # The test catalog of "de" marks each sentence it gives with "[de] ".
      assert {:error, %{message: "[de] It made a text longer than " <> _bytes}} =
               MishkaCmsCore.Runtime.Languages.speaking("de", fn -> run(code) end)
    end

    # The sentence is worded by the caller once the walk has ended, never inside the walk's time:
    # the first message of a fresh VM loads the language data, which is no part of the code's time.
    test "text it joins stays short" do
      code = "s = \"#{String.duplicate("a", 10_000)}\"\ns <> s"

      assert {:error, %{reason: :memory, message: "It made a text longer than 16,384 bytes."}} =
               run(code)
    end
  end

  describe "what it runs" do
    test "if, case, cond, pipes, patterns, captures and text" do
      assert run("if 1 > 2, do: :no, else: \"yes\"") == {:ok, "yes"}
      assert run("case {1, 2} do\n {1, x} -> x * 10\n _ -> 0\nend") == {:ok, 20}
      assert run("cond do\n false -> 1\n true -> 2\nend") == {:ok, 2}
      assert run("[3, 1, 2] |> Enum.sort(:desc) |> Enum.map(&(&1 * 2))") == {:ok, [6, 4, 2]}
      assert run("Enum.map([\"a\"], &String.upcase/1)") == {:ok, ["A"]}
      assert run("[h | t] = [1, 2, 3]\nh + length(t)") == {:ok, 3}
      assert run(~S|name = "Ada"
"Hi #{name}"|) == {:ok, "Hi Ada"}
      assert run(~S|data["a"]|, data: %{"a" => 1}) == {:ok, 1}
      assert run("x.missing", x: %{}) == {:ok, nil}
      assert run("2 in 1..3 and not (5 in [1])") == {:ok, true}
    end

    test "an answer that is not plain data is refused, and an expression reads only true as true" do
      assert {:error, %{reason: :script}} = run("{1, 2}")
      assert {:error, %{reason: :script}} = run("fn -> 1 end")
      assert Interpreter.answer("{1, 2}", []) == {:ok, {1, 2}}
    end

    test "a name it does not have, or code that raises, fails with one sentence" do
      assert run("nope + 1") ==
               {:error,
                %{reason: :script, limit: nil, message: "It reads nope, which it does not have."}}

      assert {:error, %{reason: :script, message: "It could not run: " <> _why}} = run("1 / 0")
      assert run("1 +") == {:error, :unreadable}
    end

    test "the names it reads that its place does not hand, each once" do
      {:ok, ast} = Interpreter.parse("x = 1\nx + y + y + round")
      assert [%{name: "y", line: 2}] = Interpreter.unknown_names(ast, ["round"])
    end
  end
end
