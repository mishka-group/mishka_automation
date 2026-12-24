# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.CommandsTest do
  @moduledoc """
  The five checks Automation starts with (#24), each run as its command on a small Mix project: every
  one passes on good code, and the one that is about a planted fault fails.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Checks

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
  defp passes?(line, dir) do
    env = [{"MIX_ENV", nil}, {"MIX_BUILD_PATH", nil}, {"MIX_TEST_PARTITION", nil}]
    {_said, status} = System.cmd("sh", ["-c", line], cd: dir, env: env, stderr_to_stdout: true)

    status == 0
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

    for {key, files} <- faults do
      write!(ctx.tmp_dir, files)
      refute passes?(ctx.checks[key].run, ctx.tmp_dir), "#{key} passes on its fault"
    end
  end

  test "without the tool Credo and Dialyzer say so, and a repository that is no Mix project too",
       ctx do
    for key <- ~w(credo dialyzer), do: refute(passes?(ctx.checks[key].needs, ctx.tmp_dir))

    ctx.tmp_dir |> Path.join("mix.exs") |> File.rm!()

    for key <- ~w(format compile test), do: refute(passes?(ctx.checks[key].needs, ctx.tmp_dir))
  end
end
