# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Readable do
  @moduledoc """
  A stored draft as its readers may take it. A draft is data, and one written by hand, by another
  program or by an older version may hold a value of the wrong kind: `"sandbox": "run"` where the
  shape has `{"mode": "run"}`. `split/1` sets every such value aside, so the builder, the check
  and the sandbox read a draft whose blocks are what they look like, and says what it set aside;
  `whole/2` puts it back, so a save never drops what a person wrote and the check goes on saying
  it until someone mends it.

  What is wrong is what `MishkaAutomation.Workflow.Draft.builder/1` says is wrong: this module
  holds no shape of its own. A value of the right kind that is not allowed (`"max_cost": -1`)
  stays where it is, since its form shows it and the check says it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Workflow.Draft

  @lists ~w(triggers groups steps pipes)
  @parts [step: "steps", pipe: "pipes", trigger: "triggers", group: "groups"]
  @names %{"steps" => "id", "groups" => "key"}

  # The kinds guarded_struct checks; the rules below them read a text, so a value that is no text
  # is of the wrong kind for them.
  @kinds ~w(type string integer float number boolean list map bad_parameters each)a
  @text_rules ~w(enum uuid regex not_empty)a

  # What the builder writes in these blocks by itself: a block holding nothing else is empty.
  @own %{"limits" => ~w(level max_run_seconds run_mode), "metadata" => ~w(placed pipe_ids)}

  @typedoc """
  A value set aside: the `list` of the draft its part is in with the part's place from 0 (`at`),
  both `nil` for the workflow's own blocks; the `path` of its keys in that part, empty for an item
  that is no part at all; the `value`; and the sentence that says what is wrong (`message`).
  """
  @type unread :: %{
          list: String.t() | nil,
          at: non_neg_integer() | nil,
          path: [String.t()],
          value: term(),
          message: String.t()
        }

  @doc """
  The draft without its values of the wrong kind, as plain data, and those values in the order
  they were found.

      iex> {draft, [unread]} =
      ...>   MishkaAutomation.Workflow.Readable.split(%{"limits" => "run", "steps" => []})
      iex> {draft, unread.path, unread.value}
      {%{"steps" => []}, ["limits"], "run"}
  """
  @spec split(map()) :: {map(), [unread()]}
  def split(draft) when is_map(draft) do
    {draft, odd} = draft |> Shapes.to_data() |> parted()
    read(draft, draft, odd)
  end

  @doc """
  The draft of `workflow` as a page reads it, `split/1`'s; an empty one when it keeps none.
  """
  @spec of(map()) :: map()
  def of(%{draft: draft}), do: (draft || %{}) |> split() |> elem(0)

  @doc """
  The draft with the values of `unread` in their places again. One stays out where its place holds
  a value now: the person set it anew.
  """
  @spec whole(map(), [unread()]) :: map()
  def whole(draft, unread), do: Enum.reduce(unread, draft, &back/2)

  @doc """
  The draft with each part's values of `unread` in the part itself, under `"unread"`, and the
  workflow's own at its top, so they go where the part goes on the canvas. `unmark/1` reads them
  back.
  """
  @spec mark(map(), [unread()]) :: map()
  def mark(draft, unread) do
    Enum.reduce(unread, draft, fn found, draft ->
      kept = found |> Map.take([:path, :value, :message]) |> Shapes.to_data()

      case found do
        %{at: nil, list: list} -> kept |> Map.put("list", list) |> marked(draft)
        found -> at_part(draft, found, &marked(kept, &1))
      end
    end)
  end

  defp marked(kept, part), do: Map.update(part, "unread", [kept], &(&1 ++ [kept]))

  @doc "The draft `mark/2` marked, without its marks, and what they say."
  @spec unmark(map()) :: {map(), [unread()]}
  def unmark(draft) do
    {own, draft} = Map.pop(draft, "unread")

    Enum.reduce(@lists, {draft, unmarked(own, nil, nil)}, fn list, {draft, unread} ->
      {parts, found} =
        (draft[list] || [])
        |> Enum.with_index()
        |> Enum.map(&part_unmarked(&1, list))
        |> Enum.unzip()

      {put_parts(draft, list, parts), unread ++ Enum.concat(found)}
    end)
  end

  defp part_unmarked({%{} = part, at}, list) do
    {kept, part} = Map.pop(part, "unread")
    {part, unmarked(kept, list, at)}
  end

  defp part_unmarked({item, _at}, _list), do: {item, []}

  defp put_parts(draft, list, []) when not is_map_key(draft, list), do: draft
  defp put_parts(draft, list, parts), do: Map.put(draft, list, parts)

  defp unmarked(kept, list, at) do
    for %{"path" => path, "value" => value, "message" => message} = found <- List.wrap(kept),
        list <- [list || found["list"]],
        is_nil(list) or list in @lists,
        path?(path, list, at) and is_binary(message),
        do: %{list: list, at: at, path: path, value: value, message: message}
  end

  defp path?([], list, nil), do: is_binary(list)
  defp path?([_key | _keys] = path, _list, _at), do: Enum.all?(path, &is_binary/1)
  defp path?(_path, _list, _at), do: false

  @doc "One part of a draft `mark/2` marked, its own values in their places again."
  @spec whole_part(map()) :: map()
  def whole_part(part) do
    {kept, part} = Map.pop(part, "unread")

    for %{path: path, value: value} <- unmarked(kept, nil, 0),
        reduce: part,
        do: (part -> put(part, path, value, path))
  end

  @doc """
  What is of the wrong kind in `draft`, each said with the part it is in: `Step "Read": Sandbox
  must be a JSON object, such as {"mode": "run"}.` None when every value is of its kind, or was so
  in `held`, the draft kept so far: a save changes what a person touched and never stands on what
  was there before.
  """
  @spec refusals(map(), map() | nil) :: [String.t()]
  def refusals(draft, held \\ nil) do
    {read, unread} = split(draft)

    case {unread, held} do
      {[], _held} -> []
      {unread, %{} = held} -> said(read, unread) -- said(split(held))
      {unread, _none} -> said(read, unread)
    end
  end

  defp said({read, unread}), do: said(read, unread)

  defp said(read, unread) do
    for found <- unread do
      part = found.at && Enum.at(read[found.list] || [], found.at)
      DraftChange.said(found.message, found.list, part, found.at && found.at + 1)
    end
  end

  # The four lists hold maps, a pipe with both its ends; anything else in their place, or among
  # their items, is no part.
  defp parted(draft) do
    Enum.reduce(@lists, {draft, []}, fn list, {draft, odd} ->
      case Map.fetch(draft, list) do
        {:ok, items} when is_list(items) ->
          {parts, others} = Enum.split_with(items, &part?(list, &1))
          {Map.put(draft, list, parts), odd ++ Enum.map(others, &no_part(list, &1))}

        {:ok, value} when not is_nil(value) ->
          [{_error, _path, message}] = DraftChange.leaves([%{field: list, action: :list}])
          {Map.delete(draft, list), odd ++ [aside(nil, nil, [list], value, message)]}

        _none ->
          {draft, odd}
      end
    end)
  end

  defp part?("pipes", %{} = pipe), do: is_binary(pipe["from"]) and is_binary(pipe["to"])
  defp part?(_list, item), do: is_map(item)

  defp no_part(list, %{} = pipe),
    do:
      aside(
        list,
        nil,
        [],
        pipe,
        gettext("A pipe names the group it leaves and the one it enters.")
      )

  defp no_part(list, item), do: aside(list, nil, [], item, gettext("Each item must be a map."))

  # A shape says its first problems only, so the draft is read again until it says no wrong kind;
  # each round takes a value out, and one that takes none is the last. A key it does not know hides
  # what is beside it, so `known`, the draft it reads, goes on without that key.
  defp read(draft, known, unread) do
    with {:error, errors} <- Draft.builder(known),
         [_one | _more] = found <-
           known |> wrong(errors) |> Enum.uniq_by(&{&1.list, &1.at, &1.path}) do
      known = Enum.reduce(found, known, &out/2)
      found = Enum.reject(found, &(&1.action == :authorized_fields))
      read(Enum.reduce(found, draft, &out/2), known, unread ++ Enum.map(found, &unread/1))
    else
      _read -> {draft, unread}
    end
  end

  defp unread(found), do: Map.delete(found, :action)

  defp wrong(draft, errors) do
    for {error, path, message} <- errors |> List.wrap() |> DraftChange.leaves(),
        {list, at} = place(error, draft),
        %{} = part <- [part(draft, list, at)],
        [_key | _keys] = path <- [held(part, String.split(path, "."))],
        value <- [get_in(part, path)],
        out?(error[:action], value),
        do: list |> aside(at, path, value, message) |> Map.put(:action, error[:action])
  end

  defp out?(:authorized_fields, _value), do: true
  defp out?(action, _value) when action in @kinds, do: true
  defp out?(action, value) when action in @text_rules, do: not is_binary(value)
  defp out?(_action, _value), do: false

  # An error names its part by its place from 1, or by its own name.
  defp place(error, draft) do
    Enum.find_value(@parts, {nil, nil}, fn {key, list} ->
      case error do
        %{^key => n} when is_integer(n) -> {list, n - 1}
        %{^key => name} when is_binary(name) -> {list, named(draft, list, name)}
        _other -> nil
      end
    end)
  end

  defp named(draft, list, name),
    do: Enum.find_index(draft[list] || [], &(&1[@names[list]] == name))

  defp part(draft, nil, _at), do: draft
  defp part(_draft, _list, nil), do: nil
  defp part(draft, list, at), do: Enum.at(draft[list] || [], at)

  # As far down as the part holds the path: an item of a list is set aside with its list.
  defp held(%{} = part, [key | keys]) when is_map_key(part, key),
    do: [key | held(part[key], keys)]

  defp held(_value, _keys), do: []

  defp aside(list, at, path, value, message),
    do: %{list: list, at: at, path: path, value: value, message: message}

  defp out(%{path: path} = unread, draft),
    do: at_part(draft, unread, fn part -> part |> pop_in(path) |> elem(1) end)

  defp back(%{path: [], list: list, value: value}, draft),
    do: Map.update(draft, list, [value], &(&1 ++ [value]))

  defp back(%{path: path, value: value} = unread, draft),
    do: at_part(draft, unread, &put(&1, path, value, path))

  defp at_part(draft, %{list: nil}, change), do: change.(draft)

  defp at_part(draft, %{list: list, at: at}, change),
    do: Map.update(draft, list, [], &List.update_at(&1, at, change))

  defp put(part, [key], value, path) do
    case empty?(part[key], path) do
      true -> Map.put(part, key, value)
      false -> part
    end
  end

  defp put(part, [key | keys], value, path) do
    case part[key] do
      inner when is_map(inner) or is_nil(inner) ->
        Map.put(part, key, put(inner || %{}, keys, value, path))

      _set_anew ->
        part
    end
  end

  defp empty?(value, _path) when value in [nil, "", [], %{}], do: true
  defp empty?([%{"type" => "manual"} = trigger], ["triggers"]), do: map_size(trigger) == 1

  defp empty?("manual", ["type"]), do: true

  # The builder opens a draft with no groups in ones it makes for its steps and pipes.
  defp empty?([_one | _more] = groups, ["groups"]), do: Enum.all?(groups, &made?/1)

  defp empty?(%{} = block, [name]) when is_map_key(@own, name),
    do: block |> Map.drop(@own[name]) |> Enum.all?(fn {_key, value} -> is_nil(value) end)

  defp empty?(_value, _path), do: false

  defp made?(%{"key" => key, "name" => name} = group) do
    name in [key, gettext("Start")] and group["mode"] in [nil, "in_order"] and
      group |> Map.drop(~w(key name x y mode)) |> Map.values() |> Enum.all?(&(&1 in [nil, %{}]))
  end

  defp made?(_group), do: false
end
