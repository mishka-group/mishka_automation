# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageChanged do
  @moduledoc """
  What the edits of a model did to a page, a layout, an error page or a component, a sentence for each
  (#327): "Changed the words "Contact Us" to "Talk to us".", "Added a heading "Our prices".". It is read
  from the edits and the document before and after them, as `builder:document:read` answers it, so
  nothing a model says of its own work is in it. `MishkaAutomation.Builder.Changed` does this for a
  workflow.

  Each sentence comes with the element it is about, `%{"element" => id}`, which the editor can choose;
  one that is gone has none. An element that was added or moved is said with the one it stands after,
  or before when it is the first, and `placed/3` answers the same to the model that made the edits, so
  it can see an element that landed in the wrong place. Several edits of one element's look are one
  sentence, as are those of an element and what is in it, which is told by the outermost; past #{20} the rest is counted.

  The sentences are kept in rows and read by a model, so they are plain text.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Authoring.Tree.Node

  @most 20
  @words_most 60
  @id "data-node-id"

  @doc "The sentence and the part of each of `ops`, applied to the document `before` and leaving `after_it`."
  @spec lines([map()] | term(), map(), map()) :: [{String.t(), map()}]
  def lines(ops, before, after_it) when is_list(ops) do
    before = names(before)
    now = names(after_it)

    looked = for op <- ops, look?(op), into: MapSet.new(), do: op["node_id"]

    {lines, _placed} =
      ops
      |> Enum.reject(&(look?(&1) and within?(before[&1["node_id"]], looked)))
      |> Enum.map_reduce(Map.keys(now) -- Map.keys(before), &line(&1, &2, before, now))

    lines |> Enum.uniq() |> counted()
  end

  def lines(_no_list, _before, _after_it), do: []

  defp look?(%{"kind" => kind}) when kind in ["set_style", "reset_styles"], do: true

  defp look?(%{"kind" => kind, "name" => "class"}) when kind in ["set_attr", "delete_attr"],
    do: true

  defp look?(_op), do: false

  # Whether an element around this one is among `ids`.
  defp within?(%{at: {tree, %{parent_id: "" <> parent_id}}}, ids) do
    parent = Tree.get(tree, parent_id)
    Node.literal(parent, @id) in ids or within?(%{at: {tree, parent}}, ids)
  end

  defp within?(_top_or_unknown, _ids), do: false

  @doc """
  Where each element that `ops` added, copied or moved stands in the document `after_it`: its `node_id`,
  the `element`, and what it is `in`, `after` and `before`, each nil when there is none.
  """
  @spec placed([map()] | term(), map(), map()) :: [map()]
  def placed(ops, before, after_it) when is_list(ops) do
    {was, now} = {names(before), names(after_it)}
    moved = for %{"kind" => "move", "node_id" => id} <- ops, is_map_key(now, id), do: id
    added = Enum.filter(Map.keys(now) -- Map.keys(was), &top?(now[&1], was))

    for id <- Enum.uniq(moved ++ added) do
      Map.merge(%{node_id: id, element: now[id].name}, beside(now[id]))
    end
  end

  def placed(_no_list, _before, _after_it), do: []

  # An added element that is in no other added one.
  defp top?(%{at: {tree, node}}, was) do
    case node.parent_id && Tree.get(tree, node.parent_id) do
      nil -> true
      parent -> is_map_key(was, Node.literal(parent, @id))
    end
  end

  defp top?(_words, _was), do: false

  defp beside(%{at: {tree, %{id: id, parent_id: parent_id}}}) do
    {older, [_itself | newer]} =
      tree
      |> Tree.children(parent_id || :root)
      |> Enum.reject(&match?(%{kind: :text, meta: %{whitespace?: true}}, &1))
      |> Enum.split_while(&(&1.id != id))

    %{
      in: parent_id && called(tree, Tree.get(tree, parent_id)),
      after: older |> List.last() |> neighbour(tree),
      before: newer |> List.first() |> neighbour(tree)
    }
  end

  defp neighbour(nil, _tree), do: nil

  defp neighbour(%{kind: :text, text: text}, _tree),
    do: said(gettext_noop(~s(the words "{$words}")), words: cut(text))

  defp neighbour(node, tree), do: called(tree, node)

  # "Added …" and "Moved …", with the element beside it.
  defp stands(sentences, name, now, id) do
    case is_map_key(now, id) && beside(now[id]) do
      %{after: "" <> other} -> said(sentences.after, element: name, other: other)
      %{before: "" <> other} -> said(sentences.before, element: name, other: other)
      _alone_or_gone -> said(sentences.alone, element: name)
    end
  end

  @doc "What a person calls the element or the words `id` of `tree`, or nil when it is not there."
  @spec name(Tree.t(), String.t()) :: String.t() | nil
  def name(tree, id) do
    case Tree.get(tree, id) do
      nil -> nil
      %{kind: :text, parent_id: "" <> parent} -> name(tree, parent)
      %{kind: :text, text: text} -> cut(text)
      node -> called(tree, node)
    end
  end

  defp counted(lines) do
    case Enum.split(lines, @most) do
      {lines, []} ->
        lines

      {first, rest} ->
        first ++
          [{said(gettext_noop("And {$count} more."), count: to_string(length(rest))), %{}}]
    end
  end

  defp line(%{"kind" => "insert"} = op, added, before, now) do
    name = op["template"] |> made()
    # A box in it with all its words has the same name.
    id = Enum.find(added, &(now[&1].name == name and top?(now[&1], before)))

    sentences = %{
      after: gettext_noop("Added {$element} after {$other}."),
      before: gettext_noop("Added {$element} before {$other}."),
      alone: gettext_noop("Added {$element}.")
    }

    {{stands(sentences, name, now, id), part(id, now)}, added -- [id]}
  end

  defp line(op, added, before, now), do: {told(op, before, now), added}

  defp told(%{"kind" => "set_text", "node_id" => id, "text" => text}, before, now) do
    {old, on} = before |> Map.get(id) |> held()

    sentence =
      case old do
        "" ->
          said(gettext_noop(~s(Wrote "{$text}".)), text: cut(text))

        old ->
          {old, text} = both(old, text)
          said(gettext_noop(~s(Changed the words "{$old}" to "{$text}".)), old: old, text: text)
      end

    {sentence, part(on, now)}
  end

  defp told(%{"kind" => kind, "node_id" => id}, before, now)
       when kind in ["set_style", "reset_styles"],
       do: looks(id, before, now)

  defp told(%{"kind" => kind, "name" => "class", "node_id" => id}, before, now)
       when kind in ["set_attr", "delete_attr"],
       do: looks(id, before, now)

  # A picture of the library in place of the one that was there (`MishkaAutomation.Builder.Pictures`).
  defp told(%{"kind" => "set_attr", "picture" => name, "node_id" => id}, before, now) do
    {said(gettext_noop(~s(Put the picture "{$name}" in {$element}.)),
       name: cut(name),
       element: known(before, id)
     ), part(id, now)}
  end

  defp told(%{"kind" => "set_attr", "name" => "href", "node_id" => id} = op, before, now) do
    {said(gettext_noop("Changed where {$element} leads: {$address}."),
       element: known(before, id),
       address: cut(op["value"])
     ), part(id, now)}
  end

  defp told(%{"kind" => "set_attr", "node_id" => id} = op, before, now) do
    {said(gettext_noop(~s(Set "{$name}" of {$element}.)),
       name: to_string(op["name"]),
       element: known(before, id)
     ), part(id, now)}
  end

  defp told(%{"kind" => "delete_attr", "node_id" => id} = op, before, now) do
    {said(gettext_noop(~s(Took "{$name}" off {$element}.)),
       name: to_string(op["name"]),
       element: known(before, id)
     ), part(id, now)}
  end

  defp told(%{"kind" => "delete", "node_id" => id}, before, _now),
    do: {said(gettext_noop("Removed {$element}."), element: known(before, id)), %{"gone" => id}}

  defp told(%{"kind" => "move", "node_id" => id}, before, now) do
    sentences = %{
      after: gettext_noop("Moved {$element}: it is after {$other} now."),
      before: gettext_noop("Moved {$element}: it is before {$other} now."),
      alone: gettext_noop("Moved {$element}.")
    }

    {stands(sentences, known(before, id), now, id), part(id, now)}
  end

  defp told(%{"kind" => "duplicate", "node_id" => id}, before, now),
    do: {said(gettext_noop("Copied {$element}."), element: known(before, id)), part(id, now)}

  defp told(%{"kind" => "wrap", "node_id" => id}, before, now),
    do:
      {said(gettext_noop("Put a box around {$element}."), element: known(before, id)),
       part(id, now)}

  defp told(%{"kind" => "wrap_many", "node_ids" => [id | _more]}, before, now),
    do:
      {said(gettext_noop("Put a box around {$element} and what is beside it."),
         element: known(before, id)
       ), part(id, now)}

  defp told(%{"kind" => "unwrap", "node_id" => id}, before, _now),
    do:
      {said(gettext_noop("Took {$element} away and kept what it holds."),
         element: known(before, id)
       ), %{}}

  defp told(_op, _before, _now), do: {said(gettext_noop("Changed the document."), []), %{}}

  defp looks(id, before, now),
    do:
      {said(gettext_noop("Changed the look of {$element}."), element: known(before, id)),
       part(id, now)}

  defp part(id, now) when is_map_key(now, id), do: %{"element" => id}
  defp part(_gone, _now), do: %{}

  defp held(%{text: text, in: element}), do: {text, element}
  defp held(_not_words), do: {"", nil}

  defp known(names, id) do
    case names do
      %{^id => %{name: name}} -> name
      _made_by_an_earlier_edit -> said(gettext_noop("an element"), [])
    end
  end

  ## Names

  # Every element by the id an op names it by, and each piece of text by its own.
  defp names(%{heex: heex, texts: texts}) do
    elements =
      case Tree.parse(heex) do
        {:ok, tree} ->
          for node <- Tree.walk(tree), "" <> id <- [Node.literal(node, @id)], into: %{} do
            {id, %{name: called(tree, node), at: {tree, node}}}
          end

        _unread ->
          %{}
      end

    Enum.into(texts, elements, &{&1.node_id, %{text: &1.text, in: &1.parent_id, name: nil}})
  end

  defp made(template) when is_binary(template) do
    with {:ok, tree} <- Tree.parse(template),
         %Node{} = node <- Enum.find(Tree.children(tree, :root), &(&1.kind != :text)) do
      called(tree, node)
    else
      _words_only -> said(gettext_noop("some text"), [])
    end
  end

  defp made(_none), do: said(gettext_noop("an element"), [])

  defp called(tree, node) do
    case words(tree, node) do
      "" -> kind(node)
      words -> said(gettext_noop(~s({$element} "{$words}")), element: kind(node), words: words)
    end
  end

  defp words(tree, %{id: id} = node) do
    own = Node.literal(node, "alt") || Node.literal(node, "title")

    tree
    |> Tree.descendant_ids(id)
    |> Enum.map(&Tree.get(tree, &1))
    |> Enum.filter(&(&1.kind == :text))
    |> Enum.map_join(" ", & &1.text)
    |> cut()
    |> case do
      "" -> cut(own)
      words -> words
    end
  end

  # The words before and after. Long ones that begin alike are told from just before they differ.
  defp both(old, text) do
    case {cut(old), cut(text)} do
      {same, same} ->
        {old, text} = {String.split(old), String.split(text)}

        pairs = Enum.zip(old, text)
        alike = Enum.find_index(pairs, fn {was, is} -> was != is end) || length(pairs)

        from = &("…" <> (&1 |> Enum.drop(max(alike - 3, 0)) |> Enum.join(" ") |> cut()))
        {from.(old), from.(text)}

      told ->
        told
    end
  end

  defp cut(text) when is_binary(text) do
    text = text |> String.split() |> Enum.join(" ")

    case String.length(text) > @words_most do
      true -> String.slice(text, 0, @words_most) <> "…"
      false -> text
    end
  end

  defp cut(_none), do: ""

  defp kind(%{kind: :component} = node),
    do: said(gettext_noop(~s(the component {$name})), name: Node.label(node))

  defp kind(%{tag: tag}) when tag in ~w(h1 h2 h3 h4 h5 h6),
    do: said(gettext_noop("the heading"), [])

  defp kind(%{tag: "p"}), do: said(gettext_noop("the paragraph"), [])
  defp kind(%{tag: "a"}), do: said(gettext_noop("the link"), [])
  defp kind(%{tag: "button"}), do: said(gettext_noop("the button"), [])

  defp kind(%{tag: tag}) when tag in ~w(img picture svg),
    do: said(gettext_noop("the picture"), [])

  defp kind(%{tag: tag}) when tag in ~w(ul ol), do: said(gettext_noop("the list"), [])
  defp kind(%{tag: "li"}), do: said(gettext_noop("the list item"), [])
  defp kind(%{tag: "table"}), do: said(gettext_noop("the table"), [])
  defp kind(%{tag: "form"}), do: said(gettext_noop("the form"), [])

  defp kind(%{tag: tag}) when tag in ~w(div section article header footer main nav aside),
    do: said(gettext_noop("the section"), [])

  defp kind(node),
    do: said(gettext_noop("the element {$name}"), name: to_string(Node.label(node)))

  defp said(sentence, bindings), do: plain("default", sentence, bindings)
end
