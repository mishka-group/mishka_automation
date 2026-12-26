# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LogLinesTest do
  @moduledoc """
  Every `Logger` line in `lib/` names what failed by its kind (`MishkaAutomation.Hub.Error.Raised`):
  none takes the text of an exception, or prints a whole error or what was sent with it.
  """
  use ExUnit.Case, async: true

  @levels ~w(debug info notice warning error critical alert emergency)a
  @whole ~w(error errors exception reason changeset failure params payload body answer reply attrs item entry)a

  test "no log line holds a whole error" do
    wrong =
      for file <- Path.wildcard("lib/**/*.ex"),
          {line, said} <- file |> File.read!() |> whole(),
          do: "#{file}:#{line} #{said}"

    assert wrong == [],
           "name its kind with MishkaAutomation.Hub.Error.Raised.kinds/1:\n" <>
             Enum.join(wrong, "\n")
  end

  test "the text of an exception and a whole error are found, a kind and an id are not" do
    for said <- [
          "Exception.message(error)",
          "Exception.format(:error, error)",
          "inspect(reason, limit: 8)",
          "(error |> inspect())"
        ] do
      assert [{1, _said}] = whole("Logger.warning(\"It failed: \#{#{said}}\")")
      assert [{1, _said}] = whole("Logger.error(fn -> \"It failed: \" <> #{said} end)")
    end

    assert whole("Logger.warning(\"\#{inspect(module)} \#{run.id}: \#{Raised.kinds(error)}\")") ==
             []

    assert whole("inspect(error)") == []
  end

  defp whole(source) do
    for {{:., _, [{:__aliases__, _, [:Logger]}, level]}, meta, arguments} <- nodes(source),
        level in @levels,
        node <- arguments |> Macro.prewalk(&piped/1) |> Macro.prewalker(),
        whole?(node),
        uniq: true,
        do: {meta[:line], Macro.to_string(node)}
  end

  defp nodes(source), do: source |> Code.string_to_quoted!() |> Macro.prewalker()

  defp piped({:|>, _, [value, {call, meta, arguments}]}) when is_list(arguments),
    do: {call, meta, [value | arguments]}

  defp piped(node), do: node

  defp whole?({{:., _, [{:__aliases__, _, [:Exception]}, call]}, _, _}),
    do: call in [:message, :format, :format_banner]

  defp whole?({:inspect, _, [{name, _, context} | _opts]}) when is_atom(context),
    do: name in @whole

  defp whole?(_node), do: false
end
