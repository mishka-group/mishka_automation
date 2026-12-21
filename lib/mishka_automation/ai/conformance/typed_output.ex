# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.TypedOutput do
  @moduledoc """
  The check `typed_output`, for a model with typed output: it answers in a shape
  (`MishkaAutomation.AI.Conformance.TypedOutput.Place`, a guarded_struct) sent as the provider's
  output format (`output_config.format` or `response_format`), never as a forced tool, and the
  answer builds the shape.
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "typed_output",
    label: "Typed output",
    summary: "It answers in the shape a step asks for.",
    order: 30

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Conformance

  defmodule Place do
    @moduledoc "The shape the check `typed_output` asks for: a city and its country."
    use GuardedStruct

    guardedstruct do
      field :city, String.t(), enforce: true, derives: "validate(string)"
      field :country, String.t(), enforce: true, derives: "validate(string)"
    end
  end

  @impl true
  def applies?(%{abilities: abilities}), do: Map.get(abilities, :typed_output) == true

  @impl true
  def run(ctx),
    do:
      ctx
      |> Conformance.ask(:object, "Which country is Paris in? Give the city and its country.", %{
        schema: Place
      })
      |> Conformance.judged(&judge/1)

  defp judge(%{object: %Place{country: country}}) when country != "",
    do:
      {:passed, plain("default", gettext_noop("It answered in the shape it was asked for."), [])}

  defp judge(_answer),
    do: {:failed, plain("default", gettext_noop("Its answer left the shape empty."), [])}

  @impl true
  def stand_in(_model), do: [{:object, %{"city" => "Paris", "country" => "France"}}]
end
