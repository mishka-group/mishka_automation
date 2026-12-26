# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Meanwhile do
  @moduledoc """
  Two people have one record open in a form and both save: the second save writes nothing over what
  the first one changed.

  It is for a form that is a resource of its own and saves a record with the values it holds (the
  Settings tab of a workflow, the settings of a suite). Such a form keeps what the record was when it
  opened, in a hidden field `opened` (`opened/1`), and its save asks `mine/3`:

  | The field | What is saved |
  |---|---|
  | this person did not touch it | what the record has now, so another person's change stays |
  | only this person changed it | what they typed |
  | both changed it, to two things | nothing: the save is refused on that field |

  A record whose parts mean something only together, such as a trigger's kind and its settings, is one
  value under one key.

  `MishkaAutomationWeb.Meanwhile` says a refusal in the form, and the next press keeps what is typed.
  A form of the record itself needs none of this: `MishkaAutomation.Resources.Changes.StillAsOpened`
  holds its save.

      field :opened, :hidden

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidAttribute

  @doc """
  What `values` of a record are, as the text the form keeps in `opened`: a short value as it is, a
  long one or a map only as its digest, so the page carries no copy of it.

      iex> %{keep_days: 30} |> MishkaAutomation.Meanwhile.opened()
      ~s({"keep_days":"30"})
  """
  @spec opened(map()) :: String.t()
  def opened(values),
    do: values |> Map.new(fn {key, value} -> {key, mark(value)} end) |> JSON.encode!()

  @doc """
  The values to save for the keys of `now`, the record as it is, from `typed`, the form's, and
  `opened`, what it opened with: each as the table above says, or an error on each field both people
  changed. A save that does not say what it opened with, such as a script's, saves what it was given.

      iex> opened = MishkaAutomation.Meanwhile.opened(%{name: "Digest", keep_days: 30})
      iex> MishkaAutomation.Meanwhile.mine(opened, %{name: "News", keep_days: 30}, %{name: "Digest", keep_days: 90})
      {:ok, %{name: "News", keep_days: 90}}
  """
  @spec mine(String.t() | nil, map(), map()) :: {:ok, map()} | {:error, [Exception.t()]}
  def mine(opened, typed, now) do
    who = Map.new(now, fn {key, value} -> {key, who(opened, key, typed[key], value)} end)

    case for {key, :both} <- who, do: key do
      [] -> {:ok, Map.new(who, fn {key, who} -> {key, picked(who, typed[key], now[key])} end)}
      both -> {:error, Enum.map(both, &refused(&1, now))}
    end
  end

  @doc """
  Who changed the field `key` since the form `opened`: `:mine`, `:theirs`, `:both` to two things, or
  `:nobody`.
  """
  @spec who(String.t() | nil, atom(), term(), term()) :: :mine | :theirs | :both | :nobody
  def who(opened, key, mine, now) do
    case Map.fetch(read(opened), to_string(key)) do
      {:ok, before} -> who(before, mark(mine), mark(now))
      :error -> :mine
    end
  end

  @doc "Who changed a value that was `before`, is `mine` in the form and `now` in the record, as `who/4` says it."
  @spec who(term(), term(), term()) :: :mine | :theirs | :both | :nobody
  def who(before, before, before), do: :nobody
  def who(before, before, _now), do: :theirs
  def who(before, _mine, before), do: :mine
  def who(_before, same, same), do: :nobody
  def who(_before, _mine, _now), do: :both

  @doc """
  The refusal of an edit of the record itself, on `field`, one of those it changed, when the record is
  not what the person saw any more (`MishkaAutomation.Resources.Changes.StillAsOpened`).
  """
  @spec stale(atom()) :: Exception.t()
  def stale(field), do: refused(field, :stale)

  @doc "The record as it is, which an error of `mine/3` carries: `{:ok, values}`, `{:ok, :stale}` for one of `stale/1`, or `:error` for another error."
  @spec now(term()) :: {:ok, map() | :stale} | :error
  def now(%InvalidAttribute{private_vars: [meanwhile: values]}), do: {:ok, values}
  def now(_another), do: :error

  defp picked(:theirs, _mine, now), do: now
  defp picked(_mine_or_nobody, mine, _now), do: mine

  defp refused(key, now) do
    InvalidAttribute.exception(
      field: key,
      message: gettext("Somebody changed this meanwhile. Save again to keep yours."),
      private_vars: [meanwhile: now]
    )
  end

  defp mark(value) do
    case text(value) do
      short when is_binary(short) and byte_size(short) <= 64 ->
        short

      long ->
        :sha256 |> :crypto.hash(:erlang.term_to_binary(long, [:deterministic])) |> Base.encode64()
    end
  end

  defp read(opened) when is_binary(opened) do
    case JSON.decode(opened) do
      {:ok, %{} = values} -> values
      _none -> %{}
    end
  end

  defp read(_none), do: %{}

  @doc "A value as a form's input holds it: the one way of writing it, so what the browser sends back is compared with what the record holds."
  @spec text(term()) :: String.t() | [term()] | map()
  def text(nil), do: ""
  def text(%Decimal{} = number), do: number |> Decimal.normalize() |> Decimal.to_string(:normal)
  def text(%_struct{} = value), do: to_string(value)
  def text(%{} = map), do: Map.new(map, fn {key, value} -> {to_string(key), text(value)} end)
  def text(values) when is_list(values), do: Enum.map(values, &text/1)
  def text(value), do: to_string(value)
end
