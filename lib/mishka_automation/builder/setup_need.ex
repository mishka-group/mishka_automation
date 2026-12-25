# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.SetupNeed do
  @moduledoc """
  What the site lacks for a field of a step's Setup (`c:MishkaAutomation.StepType.setup_need/1`): read
  once with the form's defaults, and said under its fields until the field holds another value.
  """

  alias MishkaAutomation.Shapes

  @doc "`defaults` of a Setup form with what its step type says the site lacks."
  @spec put(map()) :: map()
  def put(%{step_type: type, settings: settings} = defaults) when is_atom(type) do
    held = Shapes.to_data(settings || %{})

    with true <- function_exported?(type, :setup_need, 1),
         {field, said} <-
           type.setup_need(%{
             site_id: defaults[:site_id],
             actor: defaults[:actor],
             held: held
           }) do
      Map.put(defaults, :setup_need, %{field: field, held: held[field], said: said})
    else
      _nothing -> defaults
    end
  end

  def put(defaults), do: defaults

  @doc "The sentence a Setup form's `state` shows, or nil."
  @spec said(map()) :: String.t() | nil
  def said(%{defaults: %{setup_need: %{field: field, held: held, said: said}}} = state) do
    typed = Shapes.to_data(Map.get(state, :field_values) || %{})
    now = get_in(typed, ["settings", field]) || typed[field]

    if now in [nil, "", held], do: said
  end

  def said(_state), do: nil
end
