# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.RowsFit do
  @moduledoc """
  The rows of the Prompt chip (`MishkaAutomation.AI.Builder.PromptSetup`), checked as they are
  typed with the step types' own settings and checks: the fields of an answer
  (`MishkaAutomation.AI.StepType.Extract`), the labels (`MishkaAutomation.AI.StepType.Classify`) and
  the candidates (`MishkaAutomation.AI.StepType.Compare`), and the picture it looks at
  (`MishkaAutomation.AI.Picture.check/1`). The first thing that does not fit is
  said under its field. An empty list is not said here: the step is not set up yet, which the Audit
  says.
  """
  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.AI.{Judge, Picture}
  alias MishkaAutomation.AI.StepType.{Classify, Compare, Extract}
  alias MishkaAutomation.Builder.Rows

  @impl true
  def validate(changeset, _opts, _context) do
    fields = Rows.kept(Changeset.get_attribute(changeset, :fields), &Rows.field/1)

    errors =
      [
        fields(fields),
        shape(Changeset.get_attribute(changeset, :shape), fields),
        labels(Rows.kept(Changeset.get_attribute(changeset, :labels), &label/1)),
        candidates(List.wrap(Changeset.get_attribute(changeset, :candidates))),
        picture(Changeset.get_attribute(changeset, :picture))
      ]
      |> Enum.reject(&(&1 == :ok))

    case errors do
      [] -> :ok
      [first | _more] -> {:error, first}
    end
  end

  defp fields([]), do: :ok

  defp fields(fields),
    do: fit(Extract, Extract.Settings, %{"prompt" => "-", "fields" => fields}, :fields)

  defp shape(name, [_ | _]) when is_binary(name),
    do: [field: :shape, message: gettext("Give the fields it reads or a shape, not both.")]

  defp shape(_name, _fields), do: :ok

  defp labels([]), do: :ok

  defp labels(labels),
    do: fit(Classify, Classify.Settings, %{"prompt" => "-", "labels" => labels}, :labels)

  defp candidates(picked) do
    case picked |> Enum.map(&Offers.of/1) |> Enum.reject(&is_nil/1) do
      [] ->
        :ok

      candidates ->
        apart(candidates) ||
          fit(
            Compare,
            Compare.Settings,
            %{"prompt" => "-", "candidates" => candidates},
            :candidates
          )
    end
  end

  # The judge's own job among the candidates is said by the judge's field, as long as it stands
  # (`MishkaAutomationWeb.AI.Inspector.JudgeField`), so it is not said twice as it is picked.
  defp apart(candidates) do
    if length(candidates) in 2..3 and Enum.any?(candidates, &(&1["job"] == Judge.job())),
      do: :ok
  end

  defp picture(picture) do
    with {:error, sentence} <- Picture.check(%{picture: picture}),
         do: [field: :picture, message: sentence]
  end

  defp fit(type, shape, settings, field) do
    with {:ok, built} <- shape.builder(settings),
         :ok <- type.check_settings(built) do
      :ok
    else
      {:error, sentence} when is_binary(sentence) -> [field: field, message: sentence]
      {:error, _errors} -> [field: field, message: words(type, field)]
    end
  end

  defp words(Compare, _field), do: gettext("This does not fit.")
  defp words(type, field), do: type.row_words()[field]

  @doc "A label's row as its settings keep it; nil for a row with nothing typed."
  @spec label(map() | term()) :: map() | nil
  def label(%{} = row) do
    case {trimmed(row["key"]), trimmed(row["means"])} do
      {"", ""} -> nil
      {key, means} -> %{"key" => String.downcase(key), "means" => means}
    end
  end

  def label(_row), do: nil

  defp trimmed(value) when is_binary(value), do: String.trim(value)
  defp trimmed(_value), do: ""
end
