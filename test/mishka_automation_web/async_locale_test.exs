# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AsyncLocaleTest do
  @moduledoc """
  Work an Automation page hands to another process runs in the page's Gettext locale: every
  `start_async` and `assign_async` goes through `MishkaGervaz.Messages`, which carries the page's
  locales into the task, never Phoenix's own. The host checks the same across every extension.
  """
  use ExUnit.Case, async: true

  @phoenix [:start_async, :assign_async]

  test "no page starts async work through Phoenix's own start_async or assign_async" do
    calls =
      for file <- Path.wildcard("lib/**/*.ex"),
          line <- phoenix_calls(Code.string_to_quoted!(File.read!(file))),
          do: "#{file}:#{line}"

    assert calls == [],
           "use MishkaGervaz.Messages.start_async/4 or assign_async/4 instead:\n" <>
             Enum.join(calls, "\n")
  end

  defp phoenix_calls(ast) do
    {_ast, lines} =
      Macro.prewalk(ast, [], fn
        {name, meta, args} = node, lines when name in @phoenix and is_list(args) ->
          {node, [meta[:line] | lines]}

        {{:., meta, [{:__aliases__, _, [:Phoenix, :LiveView]}, name]}, _, _} = node, lines
        when name in @phoenix ->
          {node, [meta[:line] | lines]}

        node, lines ->
          {node, lines}
      end)

    Enum.reverse(lines)
  end
end
