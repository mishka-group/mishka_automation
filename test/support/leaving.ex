# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Leaving do
  @moduledoc """
  What the browser's guard of a page with a form in it sends (`MishkaAutomationWeb.Leave`), and
  whether the page asked. A test that uses it imports `Phoenix.LiveViewTest` as every page test does.
  """

  import Phoenix.LiveViewTest,
    only: [element: 2, has_element?: 2, has_element?: 3, render_hook: 3]

  @guard "#automation-leave-guard"

  @doc "A link to `to` was pressed; with `step: true` it is a held Back, with `patch: true` a patch."
  @spec leave(Phoenix.LiveViewTest.View.t(), String.t(), keyword()) :: String.t()
  def leave(view, to, how \\ []) do
    params = Map.new(how, fn {key, value} -> {Atom.to_string(key), value} end)
    view |> element(@guard) |> render_hook("leaving", Map.put(params, "to", to))
  end

  @doc "Whether the guard holds the page: a form of it holds changes and no question is open."
  @spec armed?(Phoenix.LiveViewTest.View.t()) :: boolean()
  def armed?(view), do: has_element?(view, @guard <> "[data-armed=true]")

  @doc "Whether the page asks \"Discard your changes?\"."
  @spec asks?(Phoenix.LiveViewTest.View.t()) :: boolean()
  def asks?(view), do: has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")
end
