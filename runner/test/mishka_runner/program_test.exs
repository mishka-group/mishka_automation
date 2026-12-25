# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.ProgramTest do
  use ExUnit.Case

  alias MishkaRunner.{Program, Step}
  alias MishkaRunner.Test.OpenBox

  @moduletag :tmp_dir

  defp run(line, folder, wrap \\ &{"sh", ["-c", &1]}) do
    port =
      Program.open(wrap.(line), %{folder: folder, grace: 1, input: "", keeps: [], env: []})

    ended(port, [])
  end

  defp ended(port, lines) do
    receive do
      {^port, {:data, {_eol, line}}} -> ended(port, [line | lines])
      {^port, {:exit_status, code}} -> {code, Enum.reverse(lines)}
    after
      20_000 -> flunk("It did not end.")
    end
  end

  test "it starts beside the copy of the repository, not in it", %{tmp_dir: folder} do
    File.mkdir_p!(Path.join(folder, "work"))
    assert {0, [at]} = run("pwd -P", folder)
    assert Path.basename(at) == Path.basename(folder)
  end

  test "of its complaints the end is kept, and nothing is left open", %{tmp_dir: folder} do
    # Small pieces and then large ones: a tail that drops one for each it reads keeps far too much of them.
    small =
      "i=0; while [ $i -lt 4000 ]; do echo #{String.duplicate("x", 99)} >&2; i=$((i+1)); done"

    large = "head -c 3000000 /dev/zero | tr '\\0' x >&2"

    assert {3, []} = run("#{small}; #{large}; echo >&2; echo the end >&2; exit 3", folder)
    # Not every tail counts to the byte: 25 pieces of 8,192 bytes are the most.
    assert File.stat!(Path.join(folder, "errors")).size in 100_000..204_800
    assert Program.last_error(folder) == "the end"
    refute Program.full?(folder)
    assert folder |> File.ls!() |> Enum.sort() == ["errors", "input"]
  end

  test "one that left its group and still holds the complaints keeps nobody waiting", context do
    away = ~s(perl -MPOSIX -e 'if \(fork\) { sleep 1; exit } setsid\(\); sleep 40' >/dev/null)
    assert {5, []} = run(away <> "; echo the end >&2; exit 5", context.tmp_dir)
    assert Program.last_error(context.tmp_dir) == "the end"
  end

  test "it is ended once its folder holds too much", %{tmp_dir: folder} do
    Application.put_env(:mishka_runner, :folder, bytes: 1_000_000, look: 0.05)
    on_exit(fn -> Application.delete_env(:mishka_runner, :folder) end)

    assert {code, []} = run("head -c 3000000 /dev/zero > big; sleep 1000", folder)
    assert code != 0
    assert Program.full?(folder)

    # The next start begins without the mark.
    File.rm!(Path.join(folder, "big"))
    assert {0, []} = run("true", folder)
    refute Program.full?(folder)

    # A step of a round of checks says it in place of its exit code.
    place = %{owner: "o", work: "w", folders: %{work: folder}, closed: [], env: [], door: nil}

    step = %{
      box: OpenBox,
      wrap: &OpenBox.wrap/2,
      place: place,
      folder: folder,
      grace: 1,
      seconds: 60,
      input: ""
    }

    assert %{code: :full} = Step.run("head -c 3000000 /dev/zero > big; sleep 1000", step)
  end
end
