# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AgentFilesTest do
  @moduledoc """
  Holds the files agents work by: `AGENTS.md` stays short with its numbered rules, every pointer leads
  to a file, no private extension is named, and the git hook lets through and refuses what
  `docs/guardrails.md` says.
  """
  use ExUnit.Case, async: true

  @hook Path.expand(".claude/hooks/block-dangerous-git.sh")
  @agent_files ["AGENTS.md", "REVIEW.md", "docs/contracts.md", "docs/guardrails.md"]
  # Only what can be no other repo's: `jido.md` names files of Jido's own `lib/` and `scripts/`.
  @folders ~w(docs/ .claude/ .github/ .githooks/ develop/ lib/mishka_automation test/)

  # Put together here, so this file does not name them.
  @private for {a, b} <- [{"file", "seller"}, {"mishka", "commerce"}, {"mishka", "cloud"}],
               do: Regex.compile!("#{a}[ _-]?#{b}", "i")

  @allowed [
    "git push",
    "git push -u origin feat/x",
    "git push origin HEAD",
    "nice -n 10 git push origin docs/master-notes",
    ~s(git commit -m "fix: git push --force; git push origin master is refused"),
    "git commit -m \"$(cat <<'EOF'\ndon't\ngit push --force\nEOF\n)\" && git push",
    "git reset --soft HEAD~1",
    "git restore --staged lib/a.ex",
    "git fetch origin && git merge origin/master"
  ]

  @refused [
    "git push --force",
    "git push -f",
    "git push -uf origin feat/x",
    "git push origin feat/x --force-with-lease",
    "git push origin +feat/x",
    "git push \\\n  --force",
    "git -C /tmp push --force",
    "/usr/bin/git push -f",
    ~s(bash -c "git status; git push --force"),
    "git commit -m \"$(cat <<'EOF'\ndon't\nEOF\n)\" && git push -f",
    "git push origin master",
    "git push origin HEAD:master",
    "git push origin feat/x:refs/heads/master",
    ~s(GIT_TRACE=1 git push "origin" "master"),
    "cd /tmp && git push origin main",
    "git push --all",
    "git push --mirror",
    "git push --tags",
    "git push origin v0.0.2",
    "git push origin :feat/y",
    "git reset --hard",
    "git -c a=b reset --hard HEAD~1",
    "git clean -fd",
    "git branch -D feat/x",
    "git checkout .",
    "git checkout -- lib/a.ex",
    "git restore .",
    "git stash drop",
    "git stash clear"
  ]

  test "every session loads AGENTS.md, and it stays short enough to be read" do
    assert File.read!("CLAUDE.md") == "@AGENTS.md\n"
    assert words("AGENTS.md") < 3_300
  end

  test "the hard rules keep their numbers" do
    assert rule_numbers() == Enum.to_list(1..29)
  end

  test "a path the agent files name is there" do
    pages = @agent_files ++ Path.wildcard("docs/agents/*.md") ++ [verify()]

    assert for(page <- pages, path <- paths(page), not File.exists?(path), do: {page, path}) == []
  end

  test "each page for agents has a pointer in AGENTS.md and a line in the index" do
    assert unnamed_in("AGENTS.md") == []
    assert unnamed_in("docs/INDEX.md") == []
  end

  test "no private extension is named" do
    assert naming_a_private_one() == []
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

    test "lets work and a branch's push through", %{tmp_dir: dir} do
      branch!(dir, "feat/x")

      assert for({command, {code, _said}} <- hooks(dir, @allowed), code != 0, do: command) == []
    end

    test "refuses what loses work, a force push and master, and says why", %{tmp_dir: dir} do
      branch!(dir, "feat/x")

      for {command, answer} <- hooks(dir, @refused) do
        assert {2, "BLOCKED: " <> _why} = answer, command
      end
    end

    test "refuses a push that names nothing while master is checked out", %{tmp_dir: dir} do
      branch!(dir, "master")

      for {command, answer} <- hooks(dir, ["git push", "git push origin", "git push origin HEAD"]) do
        assert {2, "BLOCKED: this is master" <> _why} = answer, command
      end

      assert [{_command, {0, ""}}] = hooks(dir, ["git push origin feat/x"])
    end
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

  defp branch!(dir, name), do: {_said, 0} = System.cmd("git", ["init", "-q", "-b", name, dir])

  # A process of its own a command, side by side: the script starts once for each Bash call.
  defp hooks(dir, commands) do
    commands
    |> Task.async_stream(&{&1, hook(dir, &1)}, timeout: :infinity)
    |> Enum.map(fn {:ok, answer} -> answer end)
  end

  defp hook(dir, command) do
    input = Path.join(dir, "#{:erlang.phash2(command)}.json")
    File.write!(input, JSON.encode!(%{cwd: dir, tool_input: %{command: command}}))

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
