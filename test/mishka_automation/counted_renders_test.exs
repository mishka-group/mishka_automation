# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CountedRendersTest do
  @moduledoc """
  No test waits for a page by counting renders (`MishkaAutomation.Test.CountedRenders`).
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Test.CountedRenders

  test "a test waits for a page until it is done, not for a count of renders" do
    found =
      for file <- Path.wildcard("test/**/*.{ex,exs}"),
          line <- file |> File.read!() |> CountedRenders.lines(),
          do: "#{file}:#{line}"

    assert found == [], """
    These render the same page a counted number of times to wait for it:

    #{Enum.join(found, "\n")}

    Wait for the event itself, with assert_receive and a pattern on the message or the telemetry
    event, or call settled/1 (MishkaAutomation.ConnCase) for a page that has to be done.
    """
  end

  describe "a count of renders is found" do
    for {name, code} <- [
          {"the same page twice", "render(view)\nrender(view)"},
          {"with an async one", "render(view)\nrender_async(view)"},
          {"with a limit of its own", "render_async(view)\nrender_async(view, 500)"},
          {"with a name for the answer",
           "_first = render_async(view)\nhtml = render_async(view)"},
          {"with a comment and a blank line", "render(view)\n\n# again\nrender(view)"},
          {"in a pipe", "render_async(view)\nview |> render_async() |> unmarked()"},
          {"a field of a map", "render(ctx.view)\nrender(ctx.view)"},
          {"a loop", "for _read <- 1..4, do: render_async(view)"},
          {"a loop with a body", "for _ <- 1..count do\n  render(a)\n  render(b)\nend"}
        ] do
      test name do
        assert CountedRenders.lines(unquote(code) <> "\n:ok") == [1]
      end
    end

    test "at the line where each starts" do
      code = """
      defp seen(view) do
        :ok = drain()
        render(view)
        render(view)
        assert_patch(view)
        render(view)
        render_async(view)
        render_async(view)
      end
      """

      assert CountedRenders.lines(code) == [3, 6]
    end
  end

  describe "it leaves alone" do
    for {name, code} <- [
          {"one render", "render(view)\nassert has_element?(view, row)"},
          {"two pages", "render(first)\nrender(second)"},
          {"a render before and after a step", "render(view)\ndrain()\nrender(view)"},
          {"what a test reads", "render_async(view)\nassert render(view) =~ row"},
          {"two elements",
           "a = view |> element(x) |> render()\nb = view |> element(y) |> render()"},
          {"a loop over pages", "for page <- pages, do: render(page)"},
          {"a loop that presses", "for _ <- 1..6, do: render_click(view, zoom)"},
          {"words in a string", ~S|"render(view)\nrender(view)"|}
        ] do
      test name do
        assert CountedRenders.lines(unquote(code) <> "\n:ok") == []
      end
    end
  end
end
