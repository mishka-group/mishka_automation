# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.LeaveTest do
  @moduledoc """
  Every page that can ask "Discard your changes?" holds the browser's Back too
  (`MishkaCmsCoreWeb.Live.Admin.Leave`). What a page does with it is in its own test.
  """

  use ExUnit.Case, async: true

  @question "<Ask.window question"
  @pages "lib/mishka_automation_web/live/**/*.ex"
         |> Path.wildcard()
         |> Enum.filter(&(File.read!(&1) =~ "Windows.attach("))

  for page <- @pages do
    test "#{Path.relative_to(page, "lib/mishka_automation_web/live/admin/dashboard")} guards its windows" do
      source = drawn(unquote(page))
      questions = count(source, @question)

      assert count(source, "<Leave.guard") == questions
      assert min(count(source, "Leave.attach("), 1) == min(questions, 1)
    end
  end

  defp drawn(page) do
    template = String.replace_suffix(page, ".ex", ".html.heex")

    case File.read(template) do
      {:ok, drawn} -> File.read!(page) <> drawn
      {:error, :enoent} -> File.read!(page)
    end
  end

  defp count(source, part), do: length(String.split(source, part)) - 1
end
