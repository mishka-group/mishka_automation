# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.WorkspaceTest do
  use ExUnit.Case

  import MishkaRunner.Test.Repository

  alias MishkaRunner.Workspace

  @moduletag :tmp_dir

  setup :repository

  @tag files: %{".gitattributes" => "*.bin filter=stand-in\n", "a.bin" => "pointer\n"}
  test "the fetch has the settings of the user of the machine, and the files are written without them",
       context do
    ran = Path.join(context.tmp_dir, "ran")
    settings = System.get_env("GIT_CONFIG_GLOBAL")
    template = Path.join(context.tmp_dir, "template")
    File.mkdir_p!(template)
    filter = ~s([filter "stand-in"]\n\tsmudge = "touch #{ran}; cat"\n)
    File.write!(Path.join(template, "config"), filter)
    File.write!(settings, filter <> "[init]\n\ttemplateDir = #{template}\n", [:append])

    env(%{
      "GIT_CONFIG_COUNT" => "1",
      "GIT_CONFIG_KEY_0" => "filter.stand-in.smudge",
      "GIT_CONFIG_VALUE_0" => "touch #{ran}; cat"
    })

    work = Path.join(context.tmp_dir, "work")
    from = %{repository: "https://code.test/shop", base: context.base, branch: "agent/one"}
    assert Workspace.make(from, work) == :ok
    assert File.read!(Path.join(work, "a.bin")) == "pointer\n"
    refute File.exists?(ran)
    assert Workspace.commits(work, context.base) == 0

    # The filter is a real one: git runs it where the user's settings count.
    File.rm!(Path.join(work, "a.bin"))
    {_said, 0} = System.cmd("git", ["-C", work, "checkout-index", "a.bin"])
    assert File.exists?(ran)
  end

  test "an agent can commit at once, under a name that is not the one of the machine's user",
       context do
    work = Path.join(context.tmp_dir, "work")
    from = %{repository: "https://code.test/shop", base: context.base, branch: "agent/one"}
    assert Workspace.make(from, work) == :ok

    # As in a box, which has none of the user's settings.
    git = &System.cmd("git", ["-C", work | &1], env: MishkaRunner.Git.bare())
    assert {_said, 0} = git.(["commit", "--quiet", "--allow-empty", "--message", "One"])

    assert git.(["log", "-1", "--format=%an <%ae> %cn"]) ==
             {"Mishka <mishka@localhost> Mishka\n", 0}
  end
end
