# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Leaving do
  @moduledoc """
  What the browser's guard of a page with a form in it sends
  (`MishkaCmsCoreWeb.Live.Admin.Leave`), and whether the page asked. A test that uses it imports
  `Phoenix.LiveViewTest` as every page test does.
  """

  import ExUnit.Assertions

  import Phoenix.LiveViewTest,
    only: [
      assert_push_event: 3,
      element: 2,
      has_element?: 2,
      has_element?: 3,
      refute_push_event: 3,
      render_click: 3,
      render_hook: 3,
      render_submit: 3
    ]

  @guard "#admin-leave-guard"

  @doc "A link to `to` was pressed; with `step: true` it is a held Back, with `patch: true` a patch."
  @spec leave(struct(), String.t(), keyword()) :: String.t()
  def leave(view, to, how \\ []) do
    params = Map.new(how, fn {key, value} -> {Atom.to_string(key), value} end)
    view |> element(@guard) |> render_hook("leaving", Map.put(params, "to", to))
  end

  @doc "Whether the guard holds the page: a form of it holds changes and no question is open."
  @spec armed?(struct()) :: boolean()
  def armed?(view), do: has_element?(view, @guard <> "[data-armed=true]")

  @doc "Whether the page asks \"Discard your changes?\"."
  @spec asks?(struct()) :: boolean()
  def asks?(view), do: has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")

  @doc "Escape and the close button of the window `id` ask, and Keep editing takes the question away."
  @spec assert_close_asks(struct(), String.t()) :: :ok
  def assert_close_asks(view, id) do
    render_click(view, "close_window", %{"id" => id})
    assert asks?(view)
    render_click(view, "question_cancel", %{})
    refute asks?(view)
    :ok
  end

  @doc """
  Back to `to` over a window whose form holds changes asks the window's own question: Keep editing
  keeps the form `typed` finds, and Discard takes the held step.
  """
  @spec assert_window_held(struct(), String.t(), String.t(), keyword()) :: :ok
  def assert_window_held(view, to, typed, how \\ []) do
    step = Keyword.put(how, :step, true)

    assert armed?(view)
    leave(view, to, step)
    assert asks?(view)

    assert has_element?(
             view,
             "[data-role=gervaz-question]",
             "What you typed in this window is lost."
           )

    refute armed?(view)

    render_click(view, "question_cancel", %{})
    refute asks?(view)
    refute_push_event(view, "pb:leave-step", %{})
    assert has_element?(view, typed)
    assert armed?(view)

    leave(view, to, step)
    render_submit(view, "question_confirm", %{})
    assert_push_event(view, "pb:leave-step", %{})
    refute asks?(view)
    refute armed?(view)
    :ok
  end
end
