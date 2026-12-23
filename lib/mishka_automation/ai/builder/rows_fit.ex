# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.RowsFit do
  @moduledoc """
  The rows of the Prompt chip (`MishkaAutomation.AI.Builder.PromptSetup`), checked as they are
  typed with the step types' own settings and checks: the fields of an answer
  (`MishkaAutomation.AI.StepType.Extract`), the labels (`MishkaAutomation.AI.StepType.Classify`) and
  the candidates (`MishkaAutomation.AI.StepType.Compare`). The first thing that does not fit is
  said under its field. An empty list is not said here: the step is not set up yet, which the Audit
  says.
  """
  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.AI.Judge
  alias MishkaAutomation.AI.StepType.{Classify, Compare, Extract}

  @impl true
  def validate(changeset, _opts, _context) do
    errors =
      [
        fields(rows(Changeset.get_attribute(changeset, :fields))),
        shape(changeset),
        labels(rows(Changeset.get_attribute(changeset, :labels))),
        candidates(List.wrap(Changeset.get_attribute(changeset, :candidates)))
      ]
      |> Enum.reject(&(&1 == :ok))

    case errors do
      [] -> :ok
      [first | _more] -> {:error, first}
    end
  end

  defp fields(rows) do
    case rows |> Enum.map(&field/1) |> Enum.reject(&is_nil/1) do
      [] ->
        :ok

      fields ->
        fit(Extract, Extract.Settings, %{"prompt" => "-", "fields" => fields}, :fields)
    end
  end

  defp shape(changeset) do
    fields = changeset |> Changeset.get_attribute(:fields) |> rows() |> Enum.map(&field/1)

    case {Changeset.get_attribute(changeset, :shape), Enum.reject(fields, &is_nil/1)} do
      {name, [_ | _]} when is_binary(name) ->
        [field: :shape, message: gettext("Give the fields it reads or a shape, not both.")]

      _one_of_them ->
        :ok
    end
  end

  defp labels(rows) do
    case rows |> Enum.map(&label/1) |> Enum.reject(&is_nil/1) do
      [] ->
        :ok

      labels ->
        fit(Classify, Classify.Settings, %{"prompt" => "-", "labels" => labels}, :labels)
    end
  end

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

  @doc "A field's row as its settings keep it; nil for a row with nothing typed."
  @spec field(map() | term()) :: map() | nil
  def field(%{} = row) do
    case {trimmed(row["name"]), trimmed(row["help"])} do
      {"", ""} ->
        nil

      {name, help} ->
        %{
          "name" => name,
          "kind" => kind(row["kind"]),
          "needed" => needed?(row),
          "help" => help
        }
        |> most(row["most"])
        |> choices(trimmed(row["choices"]))
    end
  end

  def field(_row), do: nil

  @doc """
  Whether a field's `row` is needed: a row that does not say is, as its step's settings take it
  (`MishkaAutomation.AI.StepType.Extract`), and one whose box a browser sends unchecked is not.
  """
  @spec needed?(map()) :: boolean()
  def needed?(row), do: Map.get(row, "needed") in [nil, true, "true", "on"]

  # The most letters of a text, only when the row names one; what is no number is left for the
  # settings to refuse.
  defp most(field, value) when value in [nil, ""], do: field

  defp most(field, value) do
    case value |> to_string() |> Integer.parse() do
      {number, ""} -> Map.put(field, "most", number)
      _no_number -> Map.put(field, "most", value)
    end
  end

  defp choices(field, ""), do: field
  defp choices(field, choices), do: Map.put(field, "choices", choices)

  defp kind(kind) when is_binary(kind) and kind != "", do: kind
  defp kind(_none), do: "text"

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

  @doc "A form's nested rows in order, from the map of indexes a browser sends or a list."
  @spec rows(term()) :: [map()]
  def rows(%{} = rows) do
    rows
    |> Enum.sort_by(&(&1 |> elem(0) |> place()))
    |> Enum.map(&texts(elem(&1, 1)))
  end

  def rows(rows) when is_list(rows), do: Enum.map(rows, &texts/1)
  def rows(_none), do: []

  # A browser's index; anything else stands last.
  defp place(index) do
    case index |> to_string() |> Integer.parse() do
      {number, ""} -> number
      _made_up -> :last
    end
  end

  defp texts(%{} = row), do: Map.new(row, fn {key, value} -> {to_string(key), value} end)
  defp texts(other), do: other
end
