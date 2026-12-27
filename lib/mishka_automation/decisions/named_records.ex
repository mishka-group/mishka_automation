# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.NamedRecords do
  @moduledoc """
  The records a decision card names by id, by what a person calls them: a card says "Post id:
  Autumn news (2f6c…)" where the agent sent the bare id.

  A card is written as its caller reads (`MishkaAutomation.Hub.DryRun.writes/4`), who may not read
  the record an input names. The one who decides often may, so the page asks again as them, when it
  shows the card (`of/2`), and says the names in the card's words and in its drawer (`put/2`). An id
  they may not read stays an id. Nothing is written, so the card stays what was asked.

  The writes an approval's card lists (`lets`) are said the same way, each by its own tool.

  Only the inputs of the card's tool that name another record are looked at: a text that reads like
  an id is left as it is. Queries: one for each kind of record the card names, none for a card that
  names none.
  """

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.DryRun
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Handed

  @uuid "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
  @ids Regex.compile!("\\A(?:- )?#{@uuid}(?:(?:, |\\n- )#{@uuid})*\\z", "i")
  @id Regex.compile!(@uuid, "i")

  @typedoc """
  The ids a card names under the label of an input, each with its record's name; those of a write it
  lists under `{:let, step}`.
  """
  @type t :: %{optional(String.t() | {:let, String.t()}) => map()}

  @doc "The names of the records `card` names by id, as `actor` may read them."
  @spec of(map() | nil, map()) :: t()
  def of(%{decision: %{} = decision, site_id: site_id}, actor) do
    for %{"step" => step, "lines" => _whole} = write <- decision["lets"] || [],
        names = names_in(as_card(write), site_id, actor),
        names != %{},
        into: names_in(decision, site_id, actor),
        do: {{:let, step}, names}
  end

  def of(_card, _actor), do: %{}

  # A listed write in the shape of its tool's own card.
  defp as_card(%{"tool" => tool, "lines" => lines} = write),
    do: %{"tool" => tool, "body" => lines, "look" => write["look"]}

  defp names_in(decision, site_id, actor) do
    with name when is_binary(name) <- tool(decision),
         %{resource: resource, action: action} when not is_nil(resource) <-
           Tools.of(name, site_id),
         [_ | _] = named <- named(decision, inputs(resource, Info.action(resource, action))) do
      names = names(named, actor: actor, tenant: site_id)
      Map.new(named, fn {label, kind, _ids} -> {label, names[kind]} end)
    else
      _names_none -> %{}
    end
  end

  @doc "`decision` with the names of `of/2` in its words and its drawer."
  @spec put(map() | nil, t()) :: map() | nil
  def put(decision, names) when names == %{} or is_nil(decision), do: decision

  def put(decision, names) do
    decision
    |> put_in_words(names)
    |> put_lets(names)
  end

  defp put_in_words(decision, names), do: decision |> put_body(names) |> put_rows(names)

  defp put_lets(%{"lets" => [_ | _] = writes} = decision, names) do
    writes =
      Enum.map(writes, fn
        %{"step" => step, "lines" => _whole} = write ->
          said = write |> as_card() |> put_in_words(Map.get(names, {:let, step}, %{}))
          %{write | "lines" => said["body"], "look" => said["look"]}

        named_only ->
          named_only
      end)

    %{decision | "lets" => writes}
  end

  defp put_lets(decision, _names), do: decision

  defp put_body(%{"body" => body} = decision, names) when is_binary(body) do
    lines =
      body
      |> String.split("\n")
      |> Enum.map_join("\n", fn line ->
        case labelled(line, labels(names)) do
          {label, value} -> label <> ": " <> called(value, names[label])
          nil -> line
        end
      end)

    %{decision | "body" => lines}
  end

  defp put_body(decision, _names), do: decision

  defp labels(names), do: for({label, _ids} when is_binary(label) <- names, do: label)

  defp put_rows(%{"look" => %{"rows" => rows} = look} = decision, names) when is_list(rows) do
    rows =
      Enum.map(rows, fn
        %{"name" => name, "value" => value} = row when is_map_key(names, name) ->
          if ids?(value), do: %{row | "value" => called(value, names[name])}, else: row

        row ->
          row
      end)

    %{decision | "look" => %{look | "rows" => rows}}
  end

  defp put_rows(decision, _names), do: decision

  defp tool(%{"tool" => "" <> name}), do: name
  defp tool(%{"calls" => [%{"name" => "" <> name}]}), do: name
  defp tool(_decision), do: nil

  # The labels a card says the action's record-naming inputs by, each with the resource it names.
  defp inputs(resource, action) do
    own = Map.get(action, :accept) || []

    for input <- own ++ Enum.map(action.arguments, & &1.name),
        kind = input |> to_string() |> DryRun.named_by(resource, action),
        label <- [to_string(input), DryRun.as_it_is_now(to_string(input))],
        into: %{},
        do: {Handed.said_name(label), kind}
  end

  # What the card says under each label that is an id, or a list of them.
  defp named(decision, inputs) do
    labels = Map.keys(inputs)

    from_body =
      for line <- String.split(decision["body"] || "", "\n"),
          {label, value} <- [labelled(line, labels)],
          do: {label, value}

    from_rows =
      for %{"name" => label, "value" => value} <- (decision["look"] || %{})["rows"] || [],
          is_map_key(inputs, label) and ids?(value),
          do: {label, value}

    for {label, value} <- Enum.uniq(from_body ++ from_rows),
        do: {label, inputs[label], ids(value)}
  end

  defp names(named, opts) do
    named
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 2))
    |> Map.new(fn {kind, ids} ->
      names = DryRun.names(kind, ids |> List.flatten() |> Enum.uniq(), opts)
      {kind, Map.new(names, fn {id, name} -> {id, Handed.clean(name)} end)}
    end)
  end

  defp labelled(line, labels) do
    Enum.find_value(labels, fn label ->
      with true <- String.starts_with?(line, label <> ": "),
           value = String.replace_prefix(line, label <> ": ", ""),
           true <- ids?(value) do
        {label, value}
      else
        _another_line -> nil
      end
    end)
  end

  defp called(value, names), do: Regex.replace(@id, value, &DryRun.called(&1, names))

  defp ids?(value), do: is_binary(value) and Regex.match?(@ids, value)
  defp ids(value), do: @id |> Regex.scan(value) |> List.flatten()
end
