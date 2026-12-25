# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.Repository do
  @moduledoc """
  A repository on this machine that stands behind the addresses `https://code.test/shop` and
  `https://code.test/acme/shop`, so git asks no other machine: `use` it in a test module with `@moduletag :tmp_dir`, and `setup :repository`.
  """

  @doc "Makes the repository with the `:files` of the tag, and answers its first commit as `base`."
  def repository(%{tmp_dir: tmp_dir} = context) do
    folder = Path.join(tmp_dir, "shop")
    settings = Path.join(tmp_dir, "gitconfig")
    git(tmp_dir, ["init", "--quiet", "--initial-branch", "main", folder])
    commit(folder, Map.get(context, :files, %{}), "first")

    addresses = for path <- ["shop", "acme/shop"], do: "\tinsteadOf = https://code.test/#{path}\n"
    File.write!(settings, [~s([url "file://#{folder}"]\n) | addresses])
    env(%{"GIT_CONFIG_GLOBAL" => settings})
    %{base: git(folder, ["rev-parse", "HEAD"])}
  end

  @doc "What an agent hands in that made these commits, each `{files, message}`."
  def patch(tmp_dir, base, commits) do
    copy = Path.join(tmp_dir, "copy")
    git(tmp_dir, ["clone", "--quiet", Path.join(tmp_dir, "shop"), copy])
    for {files, message} <- commits, do: commit(copy, files, message)
    tree = git(copy, ["rev-parse", "HEAD^{tree}"])
    {patch, 0} = System.cmd("git", ["-C", copy, "format-patch", "--stdout", base])
    {patch, tree}
  end

  defp commit(folder, files, message) do
    for {path, text} <- files do
      full = Path.join(folder, path)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, text)
    end

    git(folder, ["add", "--all"])
    git(folder, ["commit", "--quiet", "--allow-empty", "-m", message])
  end

  defp git(folder, args) do
    who = ["-c", "user.name=a", "-c", "user.email=a@b.test"]
    {said, 0} = System.cmd("git", ["-C", folder] ++ who ++ args)
    String.trim(said)
  end

  @doc "Sets names of the environment for one test."
  def env(new) do
    before = Map.new(new, fn {name, _value} -> {name, System.get_env(name)} end)
    System.put_env(new)
    ExUnit.Callbacks.on_exit(fn -> System.put_env(before) end)
  end
end
