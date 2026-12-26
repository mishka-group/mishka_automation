# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.OpenApi.Helpers do
  @moduledoc """
  What the two readers of an OpenAPI description share (`Description`, `Schema`): following a
  reference inside the document, and a text of it as it may be kept.
  """

  @hops 8
  @bytes_a_letter 8

  @doc """
  What `node` stands for once its references are followed in `document`, at most 8 in a row; nil
  when one of them leads out of the document, to nothing or round in a circle.

      iex> resolved(%{"$ref" => "#/a~1b"}, %{"a/b" => %{"type" => "string"}})
      %{"type" => "string"}
      iex> resolved(%{"$ref" => "other.json#/a"}, %{"a" => %{}})
      nil
  """
  @spec resolved(term(), map(), non_neg_integer()) :: map() | nil
  def resolved(node, document, hops \\ @hops)

  def resolved(%{"$ref" => ref}, document, hops) when is_binary(ref) and hops > 0,
    do: ref |> at(document) |> resolved(document, hops - 1)

  def resolved(%{"$ref" => ref}, _document, _hops) when is_binary(ref), do: nil
  def resolved(%{} = node, _document, _hops), do: node
  def resolved(_node, _document, _hops), do: nil

  @doc "What the reference `ref` names in `document`, a map or a boolean, or nil."
  @spec at(String.t(), map()) :: map() | boolean() | nil
  def at("#/" <> pointer, document) do
    pointer
    |> String.split("/")
    |> Enum.reduce_while(document, fn step, held ->
      case held do
        %{} -> {:cont, Map.get(held, unescaped(step))}
        _end -> {:halt, nil}
      end
    end)
    |> node_or_nil()
  end

  def at(_elsewhere, _document), do: nil

  defp node_or_nil(held) when is_map(held) or is_boolean(held), do: held
  defp node_or_nil(_other), do: nil

  defp unescaped(step),
    do: step |> percent_decoded() |> String.replace("~1", "/") |> String.replace("~0", "~")

  @doc """
  `text` with every `%` and two hex digits as the byte they stand for. A `%` that is none stays as
  it is, so no text raises.

      iex> percent_decoded("a%2Fb%zz")
      "a/b%zz"
  """
  @spec percent_decoded(String.t()) :: binary()
  def percent_decoded(text) do
    if String.contains?(text, "%"), do: decoded(text), else: text
  end

  defp decoded(text) do
    Regex.replace(~r/%([0-9A-Fa-f]{2})/, text, fn _whole, hex ->
      Base.decode16!(hex, case: :mixed)
    end)
  end

  @doc """
  The names the query of the address `url` gives a value to, as `query_name/1` has them.

      iex> query_names("https://api.shop.example/v2?api-version=2&filter%5Bshop%5D=1")
      ["api-version", "filter"]
      iex> query_names(nil)
      []
  """
  @spec query_names(String.t() | nil) :: [String.t()]
  def query_names(url) do
    for pair <- String.split(URI.parse(url || "").query || "", "&", trim: true) do
      [name | _value] = String.split(pair, "=", parts: 2)
      name |> String.replace("+", " ") |> percent_decoded() |> query_name()
    end
  end

  @doc "The name of a query's value without the field it is of: `filter[shop]` is `filter`."
  @spec query_name(String.t()) :: String.t()
  def query_name(name), do: name |> String.split("[", parts: 2) |> hd()

  @doc """
  A text of the description, trimmed and cut to `most` letters, or nil for none. A number is
  written as text: a version may be one in YAML. It is cut to #{@bytes_a_letter} bytes for each
  letter before anything else: many operations may share one long text, and one letter may carry any
  number of marks. What is kept holds no part of the longer text in memory.

      iex> text(" Shop\0 ", 3)
      "Sho"
      iex> text(["no text"], 3)
      nil
  """
  @spec text(term(), pos_integer()) :: String.t() | nil
  def text(held, most) when is_number(held), do: held |> to_string() |> text(most)

  def text(held, most) when is_binary(held) do
    case held
         |> first(most * @bytes_a_letter)
         |> clean()
         |> String.trim()
         |> String.slice(0, most) do
      "" -> nil
      text -> :binary.copy(text)
    end
  end

  def text(_none, _most), do: nil

  # The first `bytes` of a text at most, with no half letter at the end.
  defp first(text, bytes) when byte_size(text) <= bytes, do: text

  defp first(text, bytes) do
    case text |> binary_part(0, bytes) |> :unicode.characters_to_binary() do
      {_cut_or_wrong, whole, _rest} -> whole
      whole -> whole
    end
  end

  @doc "`text` without the letter NUL, which the database keeps in no text."
  @spec clean(String.t()) :: String.t()
  def clean(text), do: String.replace(text, "\0", "")
end
