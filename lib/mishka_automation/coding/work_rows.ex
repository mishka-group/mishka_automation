# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.WorkRows do
  @moduledoc """
  The rows a person types for a task that has no repository: the values its agent works with and the
  fields of its answer. The form "New task" (`MishkaAutomation.Coding.Tasks.TaskForm`) and the Setup
  of a Coding agent step (`MishkaAutomation.Coding.Step.SessionSetup`) draw the same columns.

      field :input, :nested do
        value_rows "rows"
      end

      field :fields, :nested do
        answer_rows()
      end
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Rows

  @name ~r/\A[a-z][a-z0-9_]{0,59}\z/
  @most 50

  @doc "The two columns of a value: its name and what it is, with `example` in the empty box."
  defmacro value_rows(example) do
    quote do
      nested_field :name, :text do
        ui do
          label fn -> dgettext("mishka_gervaz", "Name") end
          placeholder "rows"
        end
      end

      nested_field :value, :text do
        ui do
          label fn -> dgettext("mishka_gervaz", "Value") end
          placeholder unquote(example)
        end
      end
    end
  end

  @doc "The four columns of a field of the answer: its name, its kind, what it is for and whether it is needed."
  defmacro answer_rows do
    quote do
      nested_field :name, :text do
        ui do
          label fn -> dgettext("mishka_gervaz", "Name") end
          placeholder "summary"
        end
      end

      nested_field :kind, :select do
        options [
          {dgettext_noop("mishka_gervaz", "Text"), "text"},
          {dgettext_noop("mishka_gervaz", "Number"), "number"},
          {dgettext_noop("mishka_gervaz", "Whole number"), "whole_number"},
          {dgettext_noop("mishka_gervaz", "Yes or no"), "yes_no"},
          {dgettext_noop("mishka_gervaz", "Date"), "date"}
        ]

        ui do
          label fn -> dgettext("mishka_gervaz", "Kind") end
        end
      end

      nested_field :help, :text do
        ui do
          label fn -> dgettext("mishka_gervaz", "What the agent reads about it") end
        end
      end

      nested_field :needed, :checkbox do
        default true

        ui do
          label fn -> dgettext("mishka_gervaz", "Needed") end
        end
      end
    end
  end

  @doc "A form's `on_validate`: a row of `fields` that was just added starts as a needed text."
  @spec started(map()) :: map()
  def started(%{"form" => %{"fields" => %{} = rows} = form} = params) do
    rows = Map.new(rows, fn {at, row} -> {at, kinded(row)} end)
    %{params | "form" => %{form | "fields" => rows}}
  end

  def started(params), do: params

  @doc "A row of `fields` with its kind, and whether it is needed."
  @spec kinded(term()) :: term()
  def kinded(%{"kind" => kind} = row) when kind not in [nil, ""], do: needed(row)
  def kinded(%{} = row), do: row |> Map.put("kind", "text") |> needed()
  def kinded(row), do: row

  defp needed(row), do: Map.put(row, "needed", Rows.needed?(row))

  @doc "A row of `input` as it is kept; nil for a row with nothing typed."
  @spec value(map()) :: map() | nil
  def value(row) do
    case {row["name"] |> to_string() |> String.trim(), to_string(row["value"])} do
      {"", ""} -> nil
      {name, value} -> %{"name" => name, "value" => value}
    end
  end

  @doc """
  Why the names of `rows` cannot be used, or nil: each is one an agent can write, and none is there
  twice.

      iex> refused([%{"name" => "rows"}, %{"name" => "currency"}])
      nil
      iex> is_binary(refused([%{"name" => "Price list"}]))
      true
      iex> is_binary(refused([%{"name" => "rows"}, %{"name" => "rows"}]))
      true
  """
  @spec refused([map()]) :: String.t() | nil
  def refused(rows) do
    names = Enum.map(rows, &to_string(&1["name"]))

    cond do
      length(rows) > @most ->
        gettext("At most {$count} rows.", count: @most)

      not Enum.all?(names, &Regex.match?(@name, &1)) ->
        gettext(
          "Each needs a name of small letters, digits and _ that starts with a letter, at most 60 long."
        )

      names != Enum.uniq(names) ->
        gettext("Two rows have the same name.")

      true ->
        nil
    end
  end
end
