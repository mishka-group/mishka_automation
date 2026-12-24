# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SdkBoundaryTest do
  @moduledoc """
  Knowledge's SDK is enough on its own (#244). The outside extension `OutsideNotes`
  (`test/support/outside_notes/`, its tests in `test/outside_notes/`) names no module of
  Automation that is not published: every one is in an ExDoc group of `mix.exs` other than
  "Internal", with a moduledoc. And every snippet of `docs/knowledge-plugins.md` that shows it is
  its code, line by line. The same holds for the evals' (#328): `OutsideShop`
  (`test/support/outside_shop/`, `test/outside_shop/`) and `docs/evals-plugins.md`, and for a
  whole extension on one page, `docs/plugin-in-one-page.md` (#356). That every event has a test that plugs into it is
  `MishkaAutomation.PluginPointsTest`'s.
  """

  use ExUnit.Case, async: true

  @shop Path.wildcard("test/support/outside_shop/**/*.ex") ++
          Path.wildcard("test/outside_shop/**/*.exs")

  # Each outside extension: its name, its files, its guide and the fewest snippets of it there.
  @outside [
    {"OutsideNotes",
     Path.wildcard("test/support/outside_notes/**/*.ex") ++
       Path.wildcard("test/outside_notes/**/*.exs"), "docs/knowledge-plugins.md", 8},
    {"OutsideShop", @shop, "docs/evals-plugins.md", 5},
    {"OutsideShop", @shop, "docs/plugin-in-one-page.md", 7}
  ]

  test "the outside extensions and their tests name only Automation's published modules" do
    for {name, files, _guide, _least} <- @outside,
        do: assert([_plugins, _setup, _tests | _more] = files, name)

    used =
      for {_name, files, _guide, _least} <- @outside,
          file <- files,
          module <- file |> File.read!() |> Code.string_to_quoted!() |> modules(),
          automation?(module),
          uniq: true,
          do: {module, file}

    assert Enum.any?(used, fn {module, _file} -> module == MishkaAutomation.Test.Knowledge end)
    refute published?(MishkaAutomation.Knowledge.Search)

    for {module, file} <- used do
      assert published?(module),
             "#{inspect(module)}, named in #{file}, is not in a published ExDoc group of mix.exs"

      assert {:docs_v1, _anno, _language, _format, moduledoc, _meta, _docs} =
               Code.fetch_docs(module)

      assert is_map(moduledoc), "#{inspect(module)}, named in #{file}, has no moduledoc"
    end
  end

  test "every snippet of a plugin guide that shows an outside extension is its code, line by line" do
    for {name, files, guide, least} <- @outside do
      code = Enum.flat_map(files, &lines(File.read!(&1)))

      snippets =
        ~r/```elixir\n(.*?)```/s
        |> Regex.scan(File.read!(guide), capture: :all_but_first)
        |> Enum.map(&hd/1)
        |> Enum.filter(&String.contains?(&1, name))

      assert length(snippets) >= least

      for snippet <- snippets do
        assert [] == unmatched(lines(snippet), code),
               "#{guide} shows lines #{name} does not have:\n" <> snippet
      end
    end
  end

  defp lines(text) do
    text
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp unmatched([], _code), do: []
  defp unmatched(shown, []), do: shown
  defp unmatched([line | shown], [line | code]), do: unmatched(shown, code)
  defp unmatched(shown, [_other | code]), do: unmatched(shown, code)

  defp modules(ast) do
    ast
    |> Macro.prewalk([], fn
      {{:., _meta, [{:__aliases__, _, prefix}, :{}]}, _call, children} = node, found ->
        {node,
         for({:__aliases__, _, parts} <- children, do: Module.concat(prefix ++ parts)) ++ found}

      {:__aliases__, _meta, parts} = node, found when is_list(parts) ->
        {node, [Module.concat(parts) | found]}

      node, found ->
        {node, found}
    end)
    |> elem(1)
  end

  defp automation?(module),
    do: String.starts_with?(inspect(module), ["MishkaAutomation.", "MishkaAutomationWeb."])

  defp published?(module) do
    Mix.Project.config()
    |> get_in([:docs, :groups_for_modules])
    |> Enum.reject(fn {group, _patterns} -> group == :Internal end)
    |> Enum.flat_map(fn {_group, patterns} -> List.wrap(patterns) end)
    |> Enum.any?(fn
      %Regex{} = pattern -> Regex.match?(pattern, inspect(module))
      name -> name == module
    end)
  end
end
