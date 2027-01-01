# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.CountedRenders do
  @moduledoc """
  Finds the places where a test waits for a page by counting renders: the same page rendered
  (`render/1`, `render_async/2`) twice or more with nothing between, or a `for _ <- 1..3` that only
  renders. The count fits a quiet machine and not a busy one.

  A call written in full (`Phoenix.LiveViewTest.render(view)`) counts as the imported one, and a
  render inside the tuple a helper answers (`{:ok, view, render_async(view)}`) as one of its own.

  It reads the parsed code, so a comment, a string or a line break changes nothing, and two
  different pages rendered one after the other are one render each.
  """

  @renders [:render, :render_async]

  @doc "The lines of `code` where a counted wait starts."
  @spec lines(String.t()) :: [pos_integer()]
  def lines(code) when is_binary(code) do
    {_code, lines} = code |> Code.string_to_quoted!() |> Macro.prewalk([], &{&1, found(&1) ++ &2})
    lines |> Enum.uniq() |> Enum.sort()
  end

  defp found({:__block__, _meta, steps}) do
    steps
    |> Enum.map(&rendered/1)
    |> Enum.chunk_by(&page/1)
    |> Enum.flat_map(fn
      [{_page, line}, _again | _more] -> [line]
      _once -> []
    end)
  end

  defp found({:for, meta, [{:<-, _arrow, [_round, {:.., _range, [_first, _last]}]}, [do: body]]}) do
    if body |> steps() |> Enum.all?(&rendered/1), do: [meta[:line]], else: []
  end

  defp found(_code), do: []

  defp steps({:__block__, _meta, steps}), do: steps
  defp steps(step), do: [step]

  defp page({page, _line}), do: page
  defp page(nil), do: make_ref()

  defp rendered({:=, _meta, [_name, value]}), do: rendered(value)

  defp rendered({:{}, _meta, parts}), do: Enum.find_value(parts, &rendered/1)
  defp rendered({left, right}), do: rendered(left) || rendered(right)

  defp rendered({:|>, _meta, _steps} = pipe) do
    case Macro.unpipe(pipe) do
      [{page, _first}, {{render, meta, _opts}, _place} | _more] when render in @renders ->
        {bare(page), meta[:line]}

      _other ->
        nil
    end
  end

  defp rendered({{:., _dot, [{:__aliases__, _module, names}, render]}, meta, args}) do
    if List.last(names) == :LiveViewTest, do: rendered({render, meta, args})
  end

  defp rendered({render, meta, [page | _opts]}) when render in @renders,
    do: {bare(page), meta[:line]}

  defp rendered(_step), do: nil

  defp bare(code), do: Macro.prewalk(code, &Macro.update_meta(&1, fn _meta -> [] end))
end
