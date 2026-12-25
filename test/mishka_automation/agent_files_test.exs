# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AgentFilesTest do
  @moduledoc """
  Holds the files agents work by: `AGENTS.md` stays short with its numbered rules, every pointer leads
  to a file, no private extension is named, the settings keep their deny rules, and the git hook
  refuses what `docs/guardrails.md` says.
  """
  use ExUnit.Case, async: true

  @hook Path.expand(".claude/hooks/block-dangerous-git.sh")
  @agent_files ["AGENTS.md", "REVIEW.md", "docs/contracts.md", "docs/guardrails.md"]
  # Only what can be no other repo's: `jido.md` names files of Jido's own `lib/` and `scripts/`.
  @folders ~w(docs/ .claude/ .github/ .githooks/ develop/ lib/mishka_automation test/)

  # Put together here, so this file does not name them.
  @private for {a, b} <- [{"file", "seller"}, {"mishka", "cloud"}],
               do: Regex.compile!("#{a}[ _-]?#{b}", "i")

  @allowed [
    "git status",
    "git commit -m 'docs: a line'",
    "git reset --soft HEAD~1",
    "git restore --staged lib/a.ex",
    "git fetch origin && git merge origin/master"
  ]

  @refused [
    "git push",
    "git push -u origin feat/x",
    "git push --force",
    "git push origin master",
    "git status && git push -f",
    "git reset --hard",
    "git clean -fd",
    "git branch -D feat/x",
    "git checkout .",
    "git restore ."
  ]

  test "every session loads AGENTS.md, and it stays short enough to be read" do
    assert File.read!("CLAUDE.md") == "@AGENTS.md\n"
    assert words("AGENTS.md") < 3_600
  end

  test "the hard rules keep their numbers" do
    assert rule_numbers() == Enum.to_list(1..33)
  end

  test "a path the agent files name is there" do
    pages = @agent_files ++ Path.wildcard("docs/agents/*.md") ++ [verify()]

    assert for(page <- pages, path <- paths(page), not File.exists?(path), do: {page, path}) == []
  end

  test "each page for agents has a pointer in AGENTS.md and a line in the index" do
    assert unnamed_in("AGENTS.md") == []
    assert unnamed_in("docs/INDEX.md") == []
  end

  test "each page of the principles is short enough to be read and has its line" do
    assert long_principles() == []
    assert unnamed_principles() == []
  end

  test "no private extension is named" do
    assert naming_a_private_one() == []
  end

  test "every decision record has a number of its own, the one its title says" do
    records = Path.wildcard("docs/adr/[0-9]*.md")
    numbers = Enum.map(records, &(&1 |> Path.basename() |> Integer.parse() |> elem(0)))
    assert numbers -- Enum.uniq(numbers) == []

    assert for(
             {record, number} <- Enum.zip(records, numbers),
             titled(record) != number,
             do: record
           ) ==
             []
  end

  test "the settings refuse what cannot be taken back, and run the hook" do
    settings = settings()
    deny = settings["permissions"]["deny"]

    for rule <- [
          "Bash(git push --force *)",
          "Bash(git * --hard*)",
          "Bash(git clean *)",
          "Bash(mix hex.publish *)",
          "Edit(/priv/repo/migrations/**)",
          "Edit(/priv/resource_snapshots/**)"
        ] do
      assert rule in deny
    end

    assert settings["permissions"]["ask"] == ["Bash(gh pr merge *)"]

    assert [%{"matcher" => "Bash", "hooks" => [%{"command" => command}]}] =
             settings["hooks"]["PreToolUse"]

    assert command =~ ".claude/hooks/block-dangerous-git.sh"
  end

  describe "the git hook" do
    @describetag :tmp_dir

    test "lets work through", %{tmp_dir: dir} do
      assert for({command, {code, _said}} <- hooks(dir, @allowed), code != 0, do: command) == []
    end

    test "refuses a push and what loses work, and says why", %{tmp_dir: dir} do
      for {command, answer} <- hooks(dir, @refused) do
        assert {2, "BLOCKED: " <> _why} = answer, command
      end
    end
  end

  defp titled(record) do
    [_title, number] = Regex.run(~r/^# (?:ADR )?(\d+)[.:]/m, File.read!(record))
    String.to_integer(number)
  end

  defp principles, do: Path.wildcard("docs/principles/*.md") -- ["docs/principles/README.md"]

  defp long_principles do
    for page <- principles(), page |> File.read!() |> String.split() |> length() > 600, do: page
  end

  defp unnamed_principles do
    index = File.read!("docs/principles/README.md")
    for page <- principles(), not String.contains?(index, "](#{Path.basename(page)})"), do: page
  end

  defp words(file), do: file |> File.read!() |> String.split() |> length()

  defp rule_numbers do
    for [_all, number] <- Regex.scan(~r/^(\d+)\. \*\*/m, File.read!("AGENTS.md")),
        do: String.to_integer(number)
  end

  defp unnamed_in(file) do
    text = File.read!(file)
    for page <- Path.wildcard("docs/agents/*.md"), not (text =~ Path.basename(page)), do: page
  end

  defp naming_a_private_one do
    files =
      @agent_files ++
        Path.wildcard("docs/agents/*.md") ++
        Path.wildcard(".claude/skills/{mishka-*,verify}/**/*.md", match_dot: true)

    for file <- files, name <- @private, File.read!(file) =~ name, do: file
  end

  defp settings, do: ".claude/settings.json" |> File.read!() |> JSON.decode!()

  defp verify, do: ".claude/skills/verify/SKILL.md"

  # A process of its own a command, side by side: the script starts once for each Bash call.
  defp hooks(dir, commands) do
    commands
    |> Task.async_stream(&{&1, hook(dir, &1)}, timeout: :infinity)
    |> Enum.map(fn {:ok, answer} -> answer end)
  end

  defp hook(dir, command) do
    input = Path.join(dir, "#{:erlang.phash2(command)}.json")
    File.write!(input, JSON.encode!(%{tool_input: %{command: command}}))

    {said, code} =
      System.cmd("bash", ["-c", ~S("$1" <"$2"), "hook", @hook, input], stderr_to_stdout: true)

    {code, said}
  end

  # A backticked path of this repo; one with a placeholder is a shape, not a file.
  defp paths(page) do
    for [_all, path] <- Regex.scan(~r/`([^`\s<>*{}…]+)`/u, File.read!(page)),
        String.starts_with?(path, @folders),
        do: path
  end
end
