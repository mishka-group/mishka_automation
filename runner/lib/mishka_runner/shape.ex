# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Shape do
  @moduledoc """
  Whether what the site sent has the fields it should have. A shape is a keyword list of a field and
  its kind; `read/2` answers the fields by name, or `:error` when one is not what it should be.

  | Kind | What it takes |
  |---|---|
  | `:id` | a UUID |
  | `:word` | letters, digits, `_ . : -`, not beginning with a sign, so it is never read as an option |
  | `:text` | a text that says something |
  | `:model` | the name of a model, as its maker or a gateway writes it |
  | `:host` | the full name of a host in small letters, no address and no port |
  | `:count`, `:money` | a whole number from 1, a number from 0 |
  | a list, a regex | one of these texts, a text of this pattern |
  | `{:maybe, kind}` | nothing, or that kind |
  | `{:list, kind, most}` | at most so many of that kind |
  | `{:map, shape}` | an object of that shape |
  """

  @type kind ::
          :id
          | :word
          | :text
          | :model
          | :host
          | :count
          | :money
          | [String.t()]
          | Regex.t()
          | {:maybe, kind()}
          | {:list, kind(), pos_integer()}
          | {:map, [{atom(), kind()}]}

  @doc "The fields of `given` that `shape` names. What it does not name is left out."
  @spec read(term(), [{atom(), kind()}]) :: {:ok, map()} | :error
  def read(%{} = given, shape) do
    Enum.reduce_while(shape, {:ok, %{}}, fn {name, kind}, {:ok, fields} ->
      case value(kind, given[to_string(name)]) do
        {:ok, value} -> {:cont, {:ok, Map.put(fields, name, value)}}
        :error -> {:halt, :error}
      end
    end)
  end

  def read(_given, _shape), do: :error

  @host ~r/\A(?=.{4,253}\z)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]\z/

  @doc "Whether `value` is the full name of a host, as `:host` takes it."
  @spec host?(term()) :: boolean()
  def host?(value), do: is_binary(value) and value =~ @host

  defp value({:maybe, _kind}, nil), do: {:ok, nil}
  defp value({:maybe, kind}, value), do: value(kind, value)
  defp value({:map, shape}, value), do: read(value, shape)

  defp value({:list, kind, most}, values) when is_list(values) and length(values) <= most do
    read = Enum.map(values, &value(kind, &1))
    if :error in read, do: :error, else: {:ok, Enum.map(read, &elem(&1, 1))}
  end

  defp value({:list, _kind, _most}, _values), do: :error
  defp value(kind, value), do: if(right?(kind, value), do: {:ok, value}, else: :error)

  defp right?(:id, value), do: is_binary(value) and value =~ ~r/\A[0-9a-f-]{36}\z/
  defp right?(:word, value), do: is_binary(value) and value =~ ~r/\A\w[\w.:-]{0,199}\z/
  defp right?(:text, value), do: is_binary(value) and String.trim(value) != ""

  defp right?(:model, value),
    do: is_binary(value) and value =~ ~r/\A[A-Za-z0-9][\w.:\/@-]{0,199}\z/

  defp right?(:host, value), do: host?(value)
  defp right?(:count, value), do: is_integer(value) and value > 0
  defp right?(:money, value), do: is_number(value) and value >= 0
  defp right?(choices, value) when is_list(choices), do: value in choices
  defp right?(%Regex{} = pattern, value), do: is_binary(value) and value =~ pattern
end
