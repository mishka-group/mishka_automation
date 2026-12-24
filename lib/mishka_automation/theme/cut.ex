# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Cut do
  @moduledoc """
  A theme bigger than one bundle, piece by piece (`MishkaAutomation.Theme.export/3`'s `:after`, #215).

  The items stand in one order: part by part, by name, each after what it needs (the layout and the
  page it links to, the components it calls). So a piece brought to a site never waits for one that
  comes later. A piece takes as many as fit, and names its last item; the next begins after that one.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Theme.{Carry, Part}

  @doc """
  The piece of `bundle` after the item `last` (`""` from the start), at most `most` bytes of JSON, and
  the name the next piece begins after, nil when this one is the last.
  """
  @spec piece(map(), String.t(), pos_integer()) ::
          {:ok, map(), String.t() | nil} | {:error, String.t()}
  def piece(bundle, last, most) do
    with {:ok, rest} <- rest(ordered(bundle), last) do
      head = head(bundle, last)

      case taken(rest, most - size(head)) do
        {[], [item | _more]} -> {:error, too_big(item, most)}
        {items, []} -> {:ok, holding(head, items), nil}
        {items, _more} -> {:ok, holding(head, items), items |> List.last() |> at()}
      end
    end
  end

  # What stayed at the first site is said once, with the first piece.
  defp head(bundle, ""), do: %{bundle | "parts" => %{}, "media" => []}
  defp head(bundle, _last), do: %{bundle | "parts" => %{}, "media" => [], "left_out" => []}

  defp holding(head, items) do
    parts = Enum.group_by(items, &elem(&1, 0), &elem(&1, 1))
    %{head | "parts" => parts, "media" => Carry.files(parts)}
  end

  defp rest(items, ""), do: {:ok, items}

  defp rest(items, last) do
    case Enum.drop_while(items, &(at(&1) != last)) do
      [_last | rest] ->
        {:ok, rest}

      [] ->
        {:error,
         gettext("The theme changed meanwhile: it has no {$item}. Begin again with after \"\".",
           item: String.slice(last, 0, 200)
         )}
    end
  end

  defp taken(items, room) do
    items
    |> Enum.reduce_while({[], room}, fn item, {taken, room} ->
      case room - size(elem(item, 1)) - byte_size(elem(item, 0)) - 8 do
        left when left >= 0 -> {:cont, {[item | taken], left}}
        _full -> {:halt, {taken, room}}
      end
    end)
    |> then(fn {taken, _room} -> {Enum.reverse(taken), Enum.drop(items, length(taken))} end)
  end

  defp at({key, item}), do: key <> "/" <> item["name"]
  defp size(value), do: value |> JSON.encode_to_iodata!() |> IO.iodata_length()

  defp too_big({_key, held} = item, most),
    do:
      gettext(
        "{$item} alone is {$size} KiB, and a piece holds {$most} KiB. Send whole: true when a program and not a model hands it on.",
        item: at(item),
        size: div(size(held), 1024),
        most: div(most, 1024)
      )

  @doc "The items of `bundle` as `{part, item}`, each after what it needs."
  @spec ordered(map()) :: [{String.t(), map()}]
  def ordered(bundle) do
    items = for part <- Part.all(), item <- bundle["parts"][part.key] || [], do: {part, item}
    known = Map.new(items, fn {part, item} -> {{part.key, item["name"]}, {part, item}} end)

    {_seen, ordered} = Enum.reduce(items, {MapSet.new(), []}, &placed(&1, &2, known))
    Enum.reverse(ordered)
  end

  defp placed({part, item}, {seen, ordered}, known) do
    key = {part.key, item["name"]}

    case MapSet.member?(seen, key) do
      true ->
        {seen, ordered}

      false ->
        {seen, before} =
          part
          |> needs(item)
          |> Enum.flat_map(&List.wrap(known[&1]))
          |> Enum.reduce({MapSet.put(seen, key), ordered}, &placed(&1, &2, known))

        {seen, [{part.key, item} | before]}
    end
  end

  defp needs(part, item) do
    links = for link <- part.links, name = item["links"][link.as], do: {link.part, name}
    links ++ Enum.map(Carry.called(item["fields"]), &{"components", &1})
  end
end
