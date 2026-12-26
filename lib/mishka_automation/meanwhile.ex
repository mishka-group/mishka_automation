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

  A field that holds one value a row, such as the limits of a site by their names, is asked row by row:
  `rows/2` names each row after its field.

  A record whose parts mean something only together, such as a trigger's kind and its settings, is one
  value under one key.

  A form that makes a record writes over one that is there already only once the person was told of it:
  `unseen/2` names what `opened` does not hold as it is now, and `ask/2` is the refusal that says it.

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
    do: values |> Map.new(fn {key, value} -> {name(key), mark(value)} end) |> JSON.encode!()

  @doc """
  The rows `values` holds under the field `field`, each a value of its own for `opened/1` and `mine/3`.

      iex> MishkaAutomation.Meanwhile.rows(:limits, %{"runs.most" => 5})
      %{{:limits, "runs.most"} => 5}
  """
  @spec rows(atom(), map()) :: %{{atom(), String.t()} => term()}
  def rows(field, values), do: Map.new(values, fn {row, value} -> {{field, row}, value} end)

  @doc "Of what `mine/3` answered, the rows of `field` by their names, the other way round from `rows/2`."
  @spec of_rows(map(), atom()) :: map()
  def of_rows(values, field),
    do: for({{^field, row}, value} <- values, into: %{}, do: {row, value})

  @doc """
  Of `values`, what `mine/3` answered, only those that are another value than the record's `now`: the
  settings to write, so one that nobody changed goes on following All sites.
  """
  @spec changed(map(), map()) :: map()
  def changed(values, now),
    do: Map.filter(values, fn {key, value} -> text(value) != text(now[key]) end)

  defp name({field, row}), do: "#{field}.#{row}"
  defp name(field), do: to_string(field)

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
      both -> {:error, Enum.map(both, &refused(&1, meanwhile: now, who: who))}
    end
  end

  @doc "Who changed each key since the form opened, which an error of `mine/3` carries: `:mine`, `:theirs`, `:both` to two things, or `:nobody`."
  @spec who(Exception.t()) :: map()
  def who(%InvalidAttribute{private_vars: [meanwhile: _now, who: who]}), do: who

  defp who(opened, key, mine, now) do
    case Map.fetch(read(opened), name(key)) do
      {:ok, before} -> who(before, mark(mine), mark(now))
      :error -> :mine
    end
  end

  @doc "Who changed a value that was `before`, is `mine` in the form and `now` in the record, as `who/1` says it."
  @spec who(term(), term(), term()) :: :mine | :theirs | :both | :nobody
  def who(before, before, before), do: :nobody
  def who(before, before, _now), do: :theirs
  def who(before, _mine, before), do: :mine
  def who(_before, same, same), do: :nobody
  def who(_before, _mine, _now), do: :both

  @doc """
  The refusal of an edit of the record itself, on `field`, one of those it changed, when the record is
  not what the person saw any more (`MishkaAutomation.Resources.Changes.StillAsOpened`), with the keys
  of the record the edit gave anew, `{the form's field, the attribute that keeps it sealed}`.
  """
  @spec stale(atom(), keyword(atom())) :: Exception.t()
  def stale(field, keys \\ []), do: refused(field, meanwhile: :stale, keys: keys)

  @doc "The keys an error of `stale/2` carries; none for another error."
  @spec keys(term()) :: keyword(atom())
  def keys(%InvalidAttribute{private_vars: [meanwhile: :stale, keys: keys]}), do: keys
  def keys(_another), do: []

  @doc """
  The keys of `values`, what is there now, which `opened` does not hold as it is now: what the person
  was not told of.

      iex> opened = MishkaAutomation.Meanwhile.opened(%{"a" => 30, "b" => 20})
      iex> MishkaAutomation.Meanwhile.unseen(opened, %{"a" => 30, "b" => 50, "c" => 10})
      ["b", "c"]
  """
  @spec unseen(String.t() | nil, map()) :: [term()]
  def unseen(opened, values) do
    seen = read(opened)
    for {key, value} <- values, seen[name(key)] != mark(value), do: key
  end

  @doc "The refusal that tells `sentence` of `values` that are there already: the form keeps them in `opened`, so saving again writes over them."
  @spec ask(String.t(), map()) :: Exception.t()
  def ask(sentence, values) do
    InvalidAttribute.exception(
      field: :base,
      message: sentence,
      private_vars: [meanwhile: {:ask, sentence, values}]
    )
  end

  @doc "The record as it is, which an error of `mine/3` carries: `{:ok, values}`, `{:ok, :stale}` for one of `stale/2`, `{:ok, {:ask, sentence, values}}` for one of `ask/2`, or `:error` for another error."
  @spec now(term()) :: {:ok, map() | :stale | {:ask, String.t(), map()}} | :error
  def now(%InvalidAttribute{private_vars: [{:meanwhile, values} | _who]}), do: {:ok, values}
  def now(_another), do: :error

  defp picked(:theirs, _mine, now), do: now
  defp picked(_mine_or_nobody, mine, _now), do: mine

  defp refused(key, said) do
    {path, field} =
      case key do
        {field, row} -> {[field], row}
        field -> {[], field}
      end

    InvalidAttribute.exception(
      field: field,
      path: path,
      message: gettext("Somebody changed this meanwhile. Save again to keep yours."),
      private_vars: said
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
