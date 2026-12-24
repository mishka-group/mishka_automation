# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.AnswerShape do
  @moduledoc """
  The shape of the answers of an outside service that a person called good (#345), and what is
  different in a new one. A shape says which fields there are and of which kind, never what they
  hold, so it is safe to keep in a workflow's draft:

      %{"answers" => 2, "since" => "2026-12-24", "paths" => [
        %{"path" => "items", "kinds" => ["list"], "always" => true, "empty" => false},
        %{"path" => "items[].price", "kinds" => ["number"], "always" => true, "empty" => false}
      ]}

  `always` is a field each of its owners had, in every good answer, and `empty` one that was once
  empty (no value, a text of no letters, a list with nothing in it). `remember/3` lays one more good
  answer over a shape and `differences/2` reads an answer against it: a field that was always there
  and is gone, one of another kind and one that was never empty and is; what is new is told apart and
  is no fault. A field below one that is gone is not told again.

  The items of a list are read as one, `items[]`. So are the fields of a map whose names are data (a
  day, an id), `rates.*`: none of them is ever missing. At most 200 items of a list, 8 levels and
  200 paths are read.
  """

  @items 200
  @levels 8
  @most 200

  @typedoc "A shape as a check's options keep it, with string keys."
  @type t :: %{String.t() => term()}

  @typedoc "One difference: the field, what it is (`missing`, `kind` or `empty`), and its numbers and kinds."
  @type difference :: %{
          path: String.t(),
          what: :missing | :kind | :empty,
          of: {non_neg_integer(), non_neg_integer()},
          was: [String.t()],
          now: [String.t()]
        }

  @doc """
  What of a step's `output` is the answer of the other side: the body of a call to a web address, the
  result of a tool, else all of it.

      iex> MishkaAutomation.Evals.AnswerShape.answer(%{"status" => 200, "body" => [1]})
      [1]
  """
  @spec answer(term()) :: term()
  def answer(%{"status" => _status, "body" => body}), do: body
  def answer(%{"result" => result}), do: result
  def answer(output), do: output

  @doc "Whether `shape` remembers an answer."
  @spec any?(term()) :: boolean()
  def any?(%{"paths" => [_one | _more]}), do: true
  def any?(_shape), do: false

  @doc "`shape` (or none yet) with one more good `answer`, remembered on `day`."
  @spec remember(t() | nil, term(), Date.t()) :: t()
  def remember(shape, answer, day) do
    seen = look(answer)

    case any?(shape) do
      true ->
        %{
          shape
          | "answers" => (shape["answers"] || 1) + 1,
            "paths" => laid(shape["paths"], seen)
        }

      false ->
        %{"answers" => 1, "since" => Date.to_iso8601(day), "paths" => listed(seen.paths)}
    end
  end

  @doc "What is different in `answer`: the `differences` that are a fault, and the `new` fields."
  @spec differences(t(), term()) :: %{differences: [difference()], new: [String.t()]}
  def differences(%{"paths" => paths}, answer) do
    seen = look(answer)
    known = Map.new(paths, &{&1["path"], &1})

    %{differences: Enum.flat_map(paths, &different(&1, seen)), new: new(seen, known)}
  end

  # A shape cut at its most paths knows not which others were there.
  defp new(_seen, known) when map_size(known) >= @most, do: []

  defp new(seen, known) do
    for path <- seen.paths |> Map.keys() |> Enum.sort(),
        not is_map_key(known, path),
        is_map_key(known, owner(path)),
        do: path
  end

  defp different(%{"path" => path} = was, seen) do
    owners = Map.get(seen.owners, owner(path), 0)

    case seen.paths[path] do
      nil when owners > 0 ->
        gone(was, {owners, owners})

      nil ->
        []

      %{seen: count} when count < owners ->
        gone(was, {owners - count, owners}) ++ changed(was, seen)

      _there ->
        changed(was, seen)
    end
  end

  defp gone(%{"always" => true} = was, of), do: [difference(was, :missing, of, [])]
  defp gone(_sometimes, _of), do: []

  defp changed(%{"path" => path, "kinds" => kinds, "empty" => empty?} = was, seen) do
    now = seen.paths[path]

    case {MapSet.to_list(now.kinds) -- kinds, now.empty} do
      {[_one | _more] = other, _empty} when kinds != [] ->
        [difference(was, :kind, {now.seen, now.seen}, other)]

      {_same, count} when count > 0 and not empty? ->
        [difference(was, :empty, {count, now.seen}, [])]

      _as_it_was ->
        []
    end
  end

  defp difference(was, what, of, now),
    do: %{path: was["path"], what: what, of: of, was: was["kinds"], now: now}

  ## Laying one answer over a shape

  defp laid(paths, seen) do
    known = Map.new(paths, &{&1["path"], &1})

    kept = for %{"path" => path} = was <- paths, do: over(was, seen.paths[path], seen)

    # A field no good answer before had, though its owner was there, is there sometimes.
    new =
      for %{"path" => path} = entry <- listed(seen.paths),
          not is_map_key(known, path),
          do: %{entry | "always" => entry["always"] and not is_map_key(known, owner(path))}

    (kept ++ new) |> Enum.sort_by(& &1["path"]) |> Enum.take(@most)
  end

  defp over(%{"path" => path} = was, nil, seen) do
    case Map.get(seen.owners, owner(path), 0) do
      0 -> was
      _owners -> %{was | "always" => false}
    end
  end

  defp over(was, now, _seen) do
    %{
      was
      | "kinds" => Enum.uniq(was["kinds"] ++ Enum.sort(now.kinds)),
        "always" => was["always"] and now.always,
        "empty" => was["empty"] or now.empty > 0
    }
  end

  defp listed(paths) do
    paths
    |> Enum.sort()
    |> Enum.take(@most)
    |> Enum.map(fn {path, seen} ->
      %{
        "path" => path,
        "kinds" => Enum.sort(seen.kinds),
        "always" => seen.always,
        "empty" => seen.empty > 0
      }
    end)
  end

  ## Reading an answer

  # Each path with how often it was seen, its kinds and how often it was empty, and how many maps
  # there were at each path (`owners`), which is how often a field of them could have been seen.
  defp look(answer) do
    seen = walk(%{paths: %{}, owners: %{}}, answer, "", 0)

    paths =
      Map.new(seen.paths, fn {path, found} ->
        {path, Map.put(found, :always, found.seen >= Map.get(seen.owners, owner(path), 0))}
      end)

    %{seen | paths: paths}
  end

  defp walk(seen, value, path, level) do
    seen = note(seen, value, path)
    if level < @levels, do: inside(seen, value, path, level + 1), else: seen
  end

  defp inside(seen, %{} = map, path, level) when map_size(map) > 0 do
    case data_names?(map) do
      true ->
        Enum.reduce(map, seen, fn {_name, value}, seen ->
          walk(seen, value, path <> ".*", level)
        end)

      false ->
        seen = update_in(seen.owners[path], &((&1 || 0) + 1))

        Enum.reduce(map, seen, fn {name, value}, seen ->
          walk(seen, value, joined(path, name), level)
        end)
    end
  end

  defp inside(seen, list, path, level) when is_list(list) do
    list
    |> Enum.take(@items)
    |> Enum.reduce(seen, &walk(&2, &1, path <> "[]", level))
  end

  defp inside(seen, _value, _path, _level), do: seen

  defp note(seen, value, path) do
    kind = kind(value)
    empty = if value in [nil, "", []], do: 1, else: 0

    update_in(seen.paths[path], fn
      nil ->
        %{seen: 1, kinds: MapSet.new(List.wrap(kind)), empty: empty}

      found ->
        %{
          seen: found.seen + 1,
          kinds: Enum.into(List.wrap(kind), found.kinds),
          empty: found.empty + empty
        }
    end)
  end

  defp kind(nil), do: nil
  defp kind(value) when is_binary(value), do: "text"
  defp kind(value) when is_number(value), do: "number"
  defp kind(value) when is_boolean(value), do: "yes or no"
  defp kind(value) when is_list(value), do: "list"
  defp kind(_map), do: "fields"

  # Names that are data: every one holds a digit, more than one of them.
  defp data_names?(map),
    do: map_size(map) > 1 and Enum.all?(map, fn {name, _value} -> to_string(name) =~ ~r/\d/ end)

  ## Paths

  defp joined("", name), do: written(name)
  defp joined(path, name), do: path <> "." <> written(name)

  # A name with a sign of the paths' own in it stands in quotes.
  defp written(name) do
    name = to_string(name)
    if name =~ ~r/[.\[\]*"]/, do: "\"" <> String.replace(name, "\"", "'") <> "\"", else: name
  end

  @doc """
  The path of what holds `path`, nil for the whole answer.

      iex> MishkaAutomation.Evals.AnswerShape.owner("items[].price")
      "items[]"
      iex> MishkaAutomation.Evals.AnswerShape.owner("items")
      ""
  """
  @spec owner(String.t()) :: String.t() | nil
  def owner(""), do: nil
  def owner(path), do: String.replace(path, ~r/(\[\]|\.?"[^"]*"|\.?[^."\[\]]+)\z/, "")
end
