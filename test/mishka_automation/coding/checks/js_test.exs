# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.JsTest do
  @moduledoc """
  The checks of the pack "JS and TypeScript" (#340), each run as its command on a small project. Node's own
  test runner and the build are real; the compiler, the linter and the formatter are stand-ins that print
  what the real ones printed on the same faults, since a test fetches no package.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Check
  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Coding.Checks.{Found, JsBundle}

  @moduletag :tmp_dir

  @project %{
    "package.json" => """
    {"name": "shop", "type": "module",
     "scripts": {"test": "node --test", "build": "mkdir -p dist && cp price.js dist/price.js"}}
    """,
    "tsconfig.json" => "{}",
    "price.js" => "export const price = () => 1;\n",
    "price.test.js" => """
    import test from "node:test";
    import assert from "node:assert";
    import { price } from "./price.js";
    test("the price", () => assert.equal(price(), 1));
    """
  }

  setup %{tmp_dir: dir} do
    write!(dir, @project)
    %{checks: Map.new(Checks.all(), &{&1.key, &1})}
  end

  defp write!(dir, files) do
    for {path, text} <- files do
      path = Path.join(dir, path)
      path |> Path.dirname() |> File.mkdir_p!()
      File.write!(path, text)
    end
  end

  # A program of a package, which prints `said` and ends with `status`.
  defp program!(dir, name, said, status) do
    path = Path.join([dir, "node_modules/.bin", name])

    write!(dir, %{
      "node_modules/.bin/#{name}" => "#!/bin/sh\ncat <<'END'\n#{said}\nEND\nexit #{status}\n"
    })

    File.chmod!(path, 0o755)
  end

  defp run(check, dir, options \\ %{}) do
    {:ok, check} = Check.with_options(check, options)
    {_said, needs} = sh(check.needs, dir)
    {said, status} = sh(check.run, dir)
    lines = said |> String.replace(~r/\e\[[0-9;]*m/, "") |> String.split("\n")

    %{
      can?: needs == 0,
      passed?: status == 0,
      lines: lines,
      found: Found.of(check.key, lines, options["folder"])
    }
  end

  defp sh(line, dir), do: System.cmd("sh", ["-c", line], cd: dir, stderr_to_stdout: true)

  test "the tests of a good project pass, and a failing one is named by its place", ctx do
    assert %{can?: true, passed?: true, found: []} = run(ctx.checks["js.test"], ctx.tmp_dir)

    write!(ctx.tmp_dir, %{"price.js" => "export const price = () => 2;\n"})
    assert %{passed?: false, found: found} = run(ctx.checks["js.test"], ctx.tmp_dir)
    assert found == [%{file: "price.test.js", line: 4, said: "A test fails."}]
  end

  test "Vitest and Jest name the file of a failing test" do
    assert Found.of("js.test", [
             " FAIL  src/a.test.ts > the price",
             " FAIL  src/a.test.ts > the tax"
           ]) ==
             [%{file: "src/a.test.ts", line: nil, said: "A test fails."}]
  end

  test "the build must stay under its limit", ctx do
    check = ctx.checks["js.bundle"]
    assert %{can?: true, passed?: true} = run(check, ctx.tmp_dir)

    # Text that does not compress: 40 KB of it is more than 20.
    big = 30_000 |> :crypto.strong_rand_bytes() |> Base.encode64()
    write!(ctx.tmp_dir, %{"price.js" => "export const price = \"#{big}\";\n"})

    assert %{passed?: false, lines: lines} = run(check, ctx.tmp_dir, %{"most_kb" => 20})
    assert Enum.any?(lines, &(&1 =~ ~r/^\d+ KB of JavaScript, compressed. The limit is 20 KB.$/))
    assert %{passed?: true} = run(check, ctx.tmp_dir, %{"most_kb" => 200})

    assert %{passed?: false, lines: lines} = run(check, ctx.tmp_dir, %{"out" => "public"})
    assert "The build left no JavaScript in public." in lines
  end

  test "types, lint and format fail on a fault and name it", ctx do
    for key <- ~w(js.types js.lint js.format), do: refute(run(ctx.checks[key], ctx.tmp_dir).can?)

    program!(
      ctx.tmp_dir,
      "tsc",
      "src/a.ts(1,14): error TS2322: Type 'string' is not assignable.",
      2
    )

    program!(
      ctx.tmp_dir,
      "eslint",
      """

      /work/src/b.js
        1:7  warning  'x' is assigned a value but never used  no-unused-vars
        2:1  error    'foo' is not defined                    no-undef

      ✖ 2 problems (1 error, 1 warning)
      """,
      1
    )

    program!(
      ctx.tmp_dir,
      "prettier",
      """
      Checking formatting...
      [warn] src/a.ts
      [warn] Code style issues found in the above file. Run Prettier with --write to fix.
      """,
      1
    )

    said = %{
      "js.types" => %{file: "src/a.ts", line: 1, said: "TS2322: Type 'string' is not assignable."},
      "js.lint" => %{file: "src/b.js", line: 2, said: "'foo' is not defined"},
      "js.format" => %{file: "src/a.ts", line: nil, said: "It is not formatted."}
    }

    for {key, place} <- said do
      assert %{can?: true, passed?: false, found: [^place]} = run(ctx.checks[key], ctx.tmp_dir)
    end
  end

  test "a project in a folder is checked there, and its places are named from the top", ctx do
    apps = Map.new(@project, fn {path, text} -> {"apps/web/" <> path, text} end)
    write!(ctx.tmp_dir, Map.put(apps, "apps/web/price.js", "export const price = () => 2;\n"))

    assert %{passed?: false, found: [%{file: "apps/web/price.test.js", line: 4}]} =
             run(ctx.checks["js.test"], ctx.tmp_dir, %{"folder" => "apps/web"})

    assert %{can?: false, passed?: false} =
             run(ctx.checks["js.test"], ctx.tmp_dir, %{"folder" => "apps/none"})
  end

  test "an option is never read as a command", ctx do
    for value <- [
          "a; touch mine",
          "$(touch mine)",
          "`touch mine`",
          "a' ; touch mine ; '",
          "a\ntouch mine",
          "../x"
        ] do
      for {key, name} <- [{"js.test", "folder"}, {"test", "folder"}, {"js.bundle", "out"}],
          do: assert({:error, _sentence} = Check.with_options(ctx.checks[key], %{name => value}))

      # Nor would one an extension's settings let through.
      probe = %{ctx.checks["js.test"] | run: "printf %s \"$name\"", needs: nil, setup: []}
      %{run: line} = Check.lines(probe, %{name: value})
      assert sh(line, ctx.tmp_dir) == {value, 0}
    end

    assert {:error, _sentence} =
             Check.with_options(ctx.checks["js.bundle"], %{"most_kb" => "1; ls"})

    refute ctx.tmp_dir |> Path.join("mine") |> File.exists?()
    assert {:ok, %{most_kb: 300, out: "dist", folder: "."}} = JsBundle.Options.builder(%{})
  end

  test "a task that names no check gets none that waits to be picked" do
    # Credo and Dialyzer too: a repository without them would never pass.
    assert Enum.map(Checks.wanted(%{checks: []}), & &1.key) == ~w(format compile test)

    assert Enum.map(Checks.wanted(%{checks: ["js.test", "sobelow"]}), & &1.key) ==
             ["sobelow", "js.test"]
  end

  # `runner/` runs these same lines in a real container.
  test "the lines a server runner gets are those of its own test", ctx do
    options = %{"folder" => "apps/web"}
    {:ok, tests} = Check.with_options(ctx.checks["js.test"], options)
    {:ok, bundle} = Check.with_options(ctx.checks["js.bundle"], Map.put(options, "most_kb", 20))
    checks = Enum.map([tests, bundle], &Map.take(&1, [:key, :run, :needs, :seconds]))

    assert "test/fixtures/coding/js_checks.json" |> File.read!() |> JSON.decode!() ==
             %{setup: tests.setup, checks: checks} |> JSON.encode!() |> JSON.decode!()
  end
end
