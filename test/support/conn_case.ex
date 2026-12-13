# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnCase do
  @moduledoc """
  Test case for the extension's pages, standing in for the CMS's `MishkaCmsWeb.ConnCase`:
  `MishkaAutomation.Test.Case` (the sandbox, the rows and the helpers) and a `conn` pointed at
  `MishkaAutomation.TestEndpoint`, so the suite runs without the CMS around it, and
  `attribute_words/3`.

  The request helpers are the core's, which ships them in its `lib` for an extension's suite
  (`MishkaCmsCore.ConnCase`).
  """

  use ExUnit.CaseTemplate

  using opts do
    quote do
      use MishkaAutomation.Test.Case, unquote(opts)

      @endpoint MishkaAutomation.TestEndpoint
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import MishkaCmsCore.ConnCase
      import MishkaAutomation.ConnCase, only: [attribute_words: 3]
    end
  end

  setup do
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc """
  The values of the attribute `name` of every element `selector` finds in `page` (a LiveView, or
  its rendered HTML), without the bidi isolates the core's MF2 messages put around each
  placeholder: for a `title`, `aria-label`, `value` or `placeholder` that holds a sentence, where
  an attribute selector would have to spell the marks.

      assert attribute_words(view, "[data-testid=trust-raise]", "title") == ["It can't ask yet."]
  """
  @spec attribute_words(Phoenix.LiveViewTest.View.t() | String.t(), String.t(), String.t()) ::
          [String.t()]
  def attribute_words(page, selector, name) when is_binary(selector) and is_binary(name) do
    page
    |> html()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(name)
    |> Enum.map(&MishkaCmsCore.Test.Text.unmarked/1)
  end

  defp html(html) when is_binary(html), do: html
  defp html(view), do: Phoenix.LiveViewTest.render(view)
end
