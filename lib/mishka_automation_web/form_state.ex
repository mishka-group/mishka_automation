# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FormState do
  @moduledoc """
  What a gervaz form's `visible fn state -> … end` reads to know what is picked right now: a field
  that shows only for one answer of another ("How often" for a trigger on a schedule).

  A change updates the form (`state.form`), not `state.field_values`, which holds only a few
  controls' picks; `value/3` reads the form, and the default the form started with while no form
  is built yet.
  """

  @doc "The value of `field` in the form of `state`, as the browser sent it, or `default`."
  @spec value(map(), atom(), term()) :: term()
  def value(%{form: %Phoenix.HTML.Form{} = form} = state, field, default) do
    case Phoenix.HTML.Form.input_value(form, field) do
      value when value in [nil, ""] -> from_defaults(state, field, default)
      value -> to_string(value)
    end
  end

  def value(state, field, default), do: from_defaults(state, field, default)

  defp from_defaults(%{field_values: %{} = values}, field, default),
    do: values |> Map.get(field, default) |> to_string()

  defp from_defaults(_state, _field, default), do: default
end
