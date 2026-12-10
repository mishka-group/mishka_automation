# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.Value do
  @moduledoc """
  Small pure functions that shape a loose value (a form field, a stored map, a typed word) into
  the one a page or a change wants. Every module of the project, the engine and the web pages
  alike, calls these instead of keeping its own copy.
  """

  @roles ~w(viewer runner editor publisher)

  @doc """
  Reads an empty form field as no value: `""` and `nil` give `nil`, anything else stays as it is.

      iex> MishkaAutomation.Helpers.Value.blank("")
      nil
      iex> MishkaAutomation.Helpers.Value.blank("site")
      "site"
  """
  @spec blank(term()) :: term()
  def blank(value) when value in [nil, ""], do: nil
  def blank(value), do: value

  @doc """
  Gives a map's keys as text (`:name` becomes `"name"`), one level deep; the values stay as they are.

      iex> MishkaAutomation.Helpers.Value.string_keys(%{"kind" => 1, name: "digest"})
      %{"kind" => 1, "name" => "digest"}
  """
  @spec string_keys(map()) :: %{optional(String.t()) => term()}
  def string_keys(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  @doc """
  The first value in the list that is not `nil`, so `false` and `0` count. `nil` when every one is.

      iex> MishkaAutomation.Helpers.Value.first_non_nil([nil, false, 3])
      false
  """
  @spec first_non_nil([term()]) :: term()
  def first_non_nil(values), do: Enum.find(values, &(not is_nil(&1)))

  @doc """
  Trims and lowercases a name (or anything `to_string/1` takes), so two spellings of one name compare equal.

      iex> MishkaAutomation.Helpers.Value.downcased("  Daily Digest ")
      "daily digest"
  """
  @spec downcased(term()) :: String.t()
  def downcased(name), do: name |> to_string() |> String.trim() |> String.downcase()

  @doc """
  Puts a backslash before a backslash, `%` and `_` in a word so a SQL `LIKE` takes them as plain
  characters.
  """
  @spec escape_like(String.t()) :: String.t()
  def escape_like(word), do: String.replace(word, ~r/([\\%_])/, "\\\\\\1")

  @doc """
  A project role name as its atom; a name that is no role gives `:publisher`, the widest.

      iex> MishkaAutomation.Helpers.Value.known_role("editor")
      :editor
      iex> MishkaAutomation.Helpers.Value.known_role("owner")
      :publisher
  """
  @spec known_role(term()) :: :viewer | :runner | :editor | :publisher
  def known_role(role) when role in @roles, do: String.to_existing_atom(role)
  def known_role(_role), do: :publisher
end
