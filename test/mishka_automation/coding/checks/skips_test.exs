# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.SkipsTest do
  @moduledoc "Which lines of a change switch a check off (#340), read from what git writes."

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Checks.Skips
  alias MishkaAutomation.Test.HandedIn

  @moduletag :tmp_dir

  @before """
  defmodule Shop do
    # sobelow_skip ["XSS.Raw"]
    def old(text), do: raw(text)

    def new(text), do: text
  end
  """

  setup %{tmp_dir: dir} do
    HandedIn.repository!(dir, %{"lib/shop.ex" => @before})
    :ok
  end

  defp change!(dir, files), do: HandedIn.commit!(dir, "fix: it", files)

  defp skips(dir, checks \\ ["sobelow"]) do
    for {key, found} <- dir |> HandedIn.patch!() |> Skips.of(checks),
        into: %{},
        do: {key, Enum.map(found, &{&1.file, &1.line})}
  end

  test "one that is added is found with its line, one that was there is not", %{tmp_dir: dir} do
    skip = "  # sobelow_skip [\"XSS.Raw\"]\n  def new(text), do: raw(text)"
    change!(dir, %{"lib/shop.ex" => String.replace(@before, "  def new(text), do: text", skip)})

    assert skips(dir) == %{"sobelow" => [{"lib/shop.ex", 5}]}
    assert skips(dir, ["credo", "format", "gone"]) == %{}
  end

  test "one that only moved, or that a later commit took out, is none", %{tmp_dir: dir} do
    moved = String.replace(@before, "  # sobelow_skip [\"XSS.Raw\"]\n", "")

    change!(dir, %{
      "lib/shop.ex" =>
        String.replace(moved, "  def new", "  # sobelow_skip [\"XSS.Raw\"]\n  def new"),
      "lib/more.ex" => "# sobelow_skip [\"XSS.Raw\"]\n"
    })

    assert skips(dir) == %{"sobelow" => [{"lib/more.ex", 1}]}
    change!(dir, %{"lib/more.ex" => "# Nothing\n"})
    assert skips(dir) == %{}
  end

  test "each tool has its own words, and text about them is none", %{tmp_dir: dir} do
    change!(dir, %{
      "lib/credo.ex" => "# credo:disable-for-this-file\n",
      "lib/types.ex" => "@dialyzer {:nowarn_function, run: 0}\n",
      ".dialyzer_ignore.exs" => "[\n  {\"lib/types.ex\", :no_return}\n]\n",
      ".sobelow-skips" => "XSS.Raw: XSS,lib/shop.ex:5,A1B2\n",
      "src/lint.ts" => "// eslint-disable-next-line no-eval\n// biome-ignore lint/a/b: fine\n",
      "src/format.js" => "// prettier-ignore\n// biome-ignore format: a table\n",
      "src/types.tsx" => "// @ts-expect-error\n// @ts-ignore\n",
      "README.md" => "Never write `# sobelow_skip`, `eslint-disable` or `@ts-ignore`.\n"
    })

    assert skips(dir, ~w(credo sobelow dialyzer js.lint js.format js.types test)) == %{
             "credo" => [{"lib/credo.ex", 1}],
             "sobelow" => [{".sobelow-skips", 1}],
             "dialyzer" => [{".dialyzer_ignore.exs", 2}, {"lib/types.ex", 1}],
             "js.lint" => [{"src/lint.ts", 1}, {"src/lint.ts", 2}],
             "js.format" => [{"src/format.js", 1}, {"src/format.js", 2}],
             "js.types" => [{"src/types.tsx", 1}, {"src/types.tsx", 2}]
           }
  end

  test "a test the change skips is found, whatever runs it", %{tmp_dir: dir} do
    change!(dir, %{
      "test/shop_test.exs" => """
      defmodule ShopTest do
        use ExUnit.Case
        @moduletag :skip
        @describetag skip: "later"

        @tag skip:
               "a long reason"
        test "adds", do: assert(true)

        @tag skip: true,
             slow: true
        test "@tag :skip", do: assert(true)

        # @tag :skip
        @tag skip: false
        @tag timeout: 5
        test "takes", do: assert(true)
      end
      """,
      "src/shop.test.ts" => """
      it.skip("adds", async () => {
        rows.skip(5);
      });
      test.concurrent.skip<Row>("takes", (row: Row): void => {
      });
      describe.skip.each([1, 2])("both", () => {
        // it.skip("a comment")
        expect("it.skip('a text')").toBe(1);
      });
      """,
      "src/shop.test.js" => """
      xit("adds", function (done) { // later
      });
      test.skip(
        "takes", () => {});
      it.skip.each`
        a | b
      `("both", () => {});
      """,
      "docs/tests.md" => "@tag :skip\nit.skip('adds')\n"
    })

    assert skips(dir, ~w(test js.test credo js.lint)) == %{
             "test" => for(line <- [3, 4, 6, 10], do: {"test/shop_test.exs", line}),
             "js.test" =>
               for(line <- [1, 3, 5], do: {"src/shop.test.js", line}) ++
                 for(line <- [1, 4, 6], do: {"src/shop.test.ts", line})
           }
  end

  test "a skip that was there before, or that the change takes out, is none", %{tmp_dir: dir} do
    skipped = "defmodule OldTest do\n  @tag :skip\n  test \"old\", do: assert(true)\nend\n"
    HandedIn.repository!(dir, %{"test/old_test.exs" => skipped, "a.test.js" => "xit('a');\n"})

    change!(dir, %{
      "test/old_test.exs" => String.replace(skipped, "assert(true)", "refute(false)"),
      "a.test.js" => "it('a');\n"
    })

    assert skips(dir, ~w(test js.test)) == %{}
  end

  test "without a patch there is nothing to say" do
    assert Skips.of(nil, ["sobelow"]) == %{}
  end
end
