# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FormState do
  @moduledoc """
  What a gervaz form's `visible fn state -> … end` reads to know what is picked right now: a field
  that shows only for one answer of another ("How often" for a trigger on a schedule).

  A change updates the form (`state.form`), not `state.field_values`, which holds only a few
  controls' picks and what the form opened with; `value/3` reads the form, and what it opened with
  while no form is built yet.

  A field the browser sent empty was taken back: it is empty, never again what the form opened with.
  So a panel that stays open while it is typed in shows a choice put back at once. Only a field that
  was not sent, one not drawn yet or a picker's, still holds what the form opened with.

  What the page alone says and nobody types, such as a yes or no for a `visible`, is read from
  `state.defaults`: a hidden field that holds `true` is drawn, and so sent, empty.
  """

  alias MishkaAutomation.Shapes

  @doc """
  The value of `field` in the form of `state`: as the browser sent it, `default` for one it sent
  empty, else what the form opened with, or `default`.
  """
  @spec value(map(), atom(), term()) :: term()
  def value(%{form: %Phoenix.HTML.Form{} = form} = state, field, default) do
    case Phoenix.HTML.Form.input_value(form, field) do
      value when value in [nil, ""] -> unfilled(state, field, default)
      value -> to_string(value)
    end
  end

  def value(state, field, default), do: from_defaults(state, field, default)

  defp unfilled(%{form: %{params: params}} = state, field, default) do
    case Map.fetch(params, to_string(field)) do
      {:ok, taken_back} when taken_back in [nil, ""] -> to_string(default)
      _not_sent -> from_defaults(state, field, default)
    end
  end

  defp from_defaults(%{field_values: %{} = values}, field, default),
    do: values |> Map.get(field, default) |> to_string()

  defp from_defaults(_state, _field, default), do: default

  @doc """
  The site the form of `state` saves for: the one picked in it, else the one it opened with, else the
  person's own; `nil` for a master who picked none.
  """
  @spec site_id(map()) :: String.t() | nil
  def site_id(state) do
    opened = Map.get(state, :defaults) || %{}

    case {value(state, :site_id, opened[:site_id]), Map.get(state, :current_user)} do
      {site_id, %{site_id: own}} when site_id in [nil, ""] -> own
      {site_id, _nobody} when site_id in [nil, ""] -> nil
      {site_id, _user} -> site_id
    end
  end

  @doc """
  The settings a Setup form of `state` holds in its `settings`, with string keys: as typed once one
  of them was, where a key that is missing or empty was taken back, else as the form opened with.
  """
  @spec settings(map()) :: map()
  def settings(%{form: %Phoenix.HTML.Form{params: %{"settings" => %{} = typed}}}),
    do: Shapes.to_data(typed)

  def settings(%{defaults: defaults}), do: Shapes.to_data(defaults[:settings]) || %{}
end
