# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Shape do
  @moduledoc """
  The rule "It fits its fields" (`rule.shape`): the step `step` answered every field its author named,
  each of its kind (an Extract's fields, an agent's answer). A step that names none has nothing to
  check.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.shape",
    label: "It fits its fields",
    summary: "The step answered every field it was asked for.",
    runs_on: [:example, :step],
    profiles: [:light, :standard, :strict],
    pack: "content",
    settings: MishkaAutomation.Evals.Check.Shape.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: data}, %{step: id}, _context) do
    case get_in(data, ["steps", id]) do
      nil ->
        Read.missing(data, "steps." <> id)

      %{"shape" => [_field | _rest] = fields, "output" => output} = step ->
        fits(fields, output, step["name"])

      %{"name" => name} ->
        Verdict.skipped(gettext("{$step} names no field.", step: name))
    end
  end

  defp fits(fields, output, step) do
    case for %{"name" => name, "kind" => kind} <- fields, not fits?(output[name], kind), do: name do
      [] ->
        Verdict.pass(gettext("{$step} answered every field.", step: step))

      wrong ->
        Verdict.fail(
          gettext("{$step} did not answer {$fields}.",
            step: step,
            fields: Enum.join(wrong, ", ")
          ),
          evidence: %{fields: wrong}
        )
    end
  end

  defp fits?(value, "number"), do: is_number(value)
  defp fits?(value, "true | false"), do: is_boolean(value)
  defp fits?(value, "[…]"), do: is_list(value)
  defp fits?(value, _text), do: is_binary(value) and String.trim(value) != ""

  @impl true
  def expects(%{step: id}),
    do: gettext("The step {$step} answers every field it was asked for.", step: id)
end

defmodule MishkaAutomation.Evals.Check.Shape.Options do
  @moduledoc "The options of `MishkaAutomation.Evals.Check.Shape`: the `step`, by its key."
  use GuardedStruct

  guardedstruct do
    field :step, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=120)"
  end
end
