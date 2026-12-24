# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.CommandsTest do
  @moduledoc """
  The checks of the pack Elixir (#24, #340), each run as its command on a small Mix project: every one
  passes on good code, and the one that is about a planted fault fails and names the place.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Coding.Checks.Found

  @moduletag :tmp_dir

  @good %{
    ".formatter.exs" => "[inputs: [\"{mix,.formatter}.exs\", \"{lib,test}/**/*.{ex,exs}\"]]\n",
    "mix.exs" => """
    defmodule Shop.MixProject do
      use Mix.Project

      def project, do: [app: :shop, version: "0.1.0", elixir: "~> 1.18", deps: []]
    end
    """,
    "lib/shop.ex" => """
    defmodule Shop do
      def drafts(guest?), do: if(guest?, do: [], else: [:draft])
    end
    """,
    "test/test_helper.exs" => "ExUnit.start()\n",
    "test/shop_test.exs" => """
    defmodule ShopTest do
      use ExUnit.Case

      test "guests see no draft" do
        assert Shop.drafts(true) == []
      end
    end
    """
  }

  setup %{tmp_dir: dir} do
    write!(dir, @good)
    %{checks: Map.new(Checks.all(), &{&1.key, &1})}
  end

  defp write!(dir, files) do
    for {path, text} <- files do
      path = Path.join(dir, path)
      path |> Path.dirname() |> File.mkdir_p!()
      File.write!(path, text)
    end
  end

  # A runner starts with a clean environment, and so does this.
  defp passes?(line, dir), do: line |> ran(dir) |> elem(1) == 0

  defp ran(line, dir) do
    env = [{"MIX_ENV", nil}, {"MIX_BUILD_PATH", nil}, {"MIX_TEST_PARTITION", nil}]
    {said, status} = System.cmd("sh", ["-c", line], cd: dir, env: env, stderr_to_stdout: true)
    # The box has the repository at /work.
    said = said |> String.replace(~r/\e\[[0-9;]*m/, "") |> String.replace(dir, "/work")
    {String.split(said, "\n"), status}
  end

  test "good code passes format, compile and tests, and each has what it needs", ctx do
    for key <- ~w(format compile test) do
      check = Map.fetch!(ctx.checks, key)
      assert passes?(check.needs, ctx.tmp_dir), "#{key} says that it cannot run"
      assert passes?(check.run, ctx.tmp_dir), "#{key} fails on good code"
    end
  end

  test "a planted fault fails its own check", ctx do
    faults = %{
      "format" => %{"lib/shop.ex" => "defmodule Shop do\n  def drafts( _guest? ),  do: []\nend\n"},
      "compile" => %{
        "lib/shop.ex" => "defmodule Shop do\n  def drafts(guest?), do: []\nend\n"
      },
      "test" => %{
        "lib/shop.ex" => "defmodule Shop do\n  def drafts(_guest?), do: [:draft]\nend\n"
      }
    }

    found =
      for {key, files} <- faults, into: %{} do
        write!(ctx.tmp_dir, files)
        {lines, status} = ran(ctx.checks[key].run, ctx.tmp_dir)
        assert status != 0, "#{key} passes on its fault"
        {key, Found.of(key, lines)}
      end

    assert [%{file: "lib/shop.ex", line: nil, said: "It is not formatted."}] = found["format"]
    assert [%{file: "lib/shop.ex", line: 2, said: "variable" <> _unused}] = found["compile"]

    assert [%{file: "test/shop_test.exs", line: 4, said: "guests see no draft" <> _module}] =
             found["test"]
  end

  test "Credo, Sobelow and Dialyzer name the file and the line", _ctx do
    for {key, line, said} <- [
          {"credo", "lib/shop.ex:12:5: R: Modules should have a @moduledoc tag.",
           "Modules should have a @moduledoc tag."},
          {"sobelow", "lib/shop.ex:12: SQL.Query: SQL injection", "SQL.Query: SQL injection"},
          {"dialyzer", "lib/shop.ex:12:7:no_return Function run/0 has no local return.",
           "Function run/0 has no local return."}
        ] do
      assert Found.of(key, ["Checking 3 files", line, "done"]) ==
               [%{file: "lib/shop.ex", line: 12, said: said}]
    end

    assert Found.of("gone", ["lib/shop.ex:12: a"]) == []
  end

  test "without the tool Credo, Sobelow and Dialyzer say so, and a repository that is no Mix project too",
       ctx do
    for key <- ~w(credo sobelow dialyzer), do: refute(passes?(ctx.checks[key].needs, ctx.tmp_dir))

    ctx.tmp_dir |> Path.join("mix.exs") |> File.rm!()

    for key <- ~w(format compile test), do: refute(passes?(ctx.checks[key].needs, ctx.tmp_dir))
  end
end
