# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.AskedForm do
  @moduledoc """
  gervaz's own form, for a form whose save may first ask a question of the page: a `before_save`
  that answers `{:halt, asked()}` stops the save, and the form keeps what was typed with no error
  above its submit row, since the page's question says what is asked. Any other halt shows its
  reason as gervaz draws it.
  """
  use MishkaGervaz.Form.Behaviours.Template

  alias MishkaGervaz.Form.Templates.Standard
  alias MishkaGervaz.Form.Web.State

  @asked "asked by the page"

  @doc "The reason of a halt the page's own question stands for. No reader sees it."
  @spec asked() :: String.t()
  def asked, do: @asked

  @impl true
  def name, do: :asked

  @impl true
  def label, do: "Asked by its page"

  @impl true
  def icon, do: "hero-question-mark-circle"

  @impl true
  def render(%{state: %{form_errors: [@asked]} = state} = assigns),
    do: assigns |> assign(:state, State.update(state, form_errors: [])) |> Standard.render()

  def render(assigns), do: Standard.render(assigns)
end
