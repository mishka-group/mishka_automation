# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.NestedAnswersTest do
  @moduledoc """
  What a read answers with everything it can include, for every resource of the catalogue (#225):
  each path the hub offers and each it can go on to, with every field of every type, as a site
  admin and as a master, over rows of two sites whose references cross
  (`MishkaAutomation.Test.HubRows`). No list by hand: a new resource, relationship or sensitive
  field is covered the day it is added.
  """
  # The catalogue, the installer's plugins and the include options are the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Catalog, Limits, Tool}
  alias MishkaAutomation.Test.HubRows

  @moduletag :capture_log

  # As many paths in one call as the hub reads, over the options' caps.
  setup do
    put_env(:hub_include, paths: 100, related: 3)
    put_env(:hub_answer, bytes: 50_000_000, related: 1_000_000)
    people = people!(["*"])

    named = for %{server_id: nil, resource: resource} <- Catalog.tools(), uniq: true, do: resource

    # What a read answers beside its own resource's rows: every related one's, and the rows that
    # join them.
    related =
      for one <- named,
          %{destination: destination} = relationship <- Info.public_relationships(one),
          Ash.Policy.Authorizer in Info.authorizers(destination),
          resource <- [destination, Map.get(relationship, :through)],
          resource,
          do: resource

    resources = Enum.uniq(named ++ related)

    Map.merge(people, %{rows: HubRows.rows!(resources, people.site.id, people.other.id)})
  end

  test "no nested read answers a sensitive field, or another site's record", ctx do
    assert ctx.rows.failed == [],
           "no row could be made of these: #{inspect(ctx.rows.failed, pretty: true, printable_limit: 300)}"

    theirs = ctx.rows.ids[ctx.other.id]

    checked =
      for user <- [ctx.admin, ctx.master],
          caller = caller(user, ctx.site.id, read_only: true, calls_a_minute: 100_000),
          tool <- reads(caller),
          tool = Tool.for_caller(tool, caller),
          paths <- tool |> paths() |> Enum.chunk_every(100) do
        args = %{"include" => paths, "fields" => fields(tool, paths), "limit" => 5}
        {tool, paths, call_tool(caller, tool.name, args)}
      end

    wrong =
      for {tool, paths, answer} <- checked,
          problem <- problems(answer, tool, theirs),
          do: {tool.name, paths, problem}

    assert wrong == [], inspect(Enum.take(wrong, 8), pretty: true, printable_limit: 400)

    # The rows reach the answers: most resources answer a related record, else this proves nothing.
    answered =
      for {tool, paths, {:ok, %{"records" => records}}} <- checked,
          Enum.any?(records, &related?(&1, paths)),
          uniq: true,
          do: tool.resource

    asked = for {tool, _paths, _answer} <- checked, uniq: true, do: tool.resource
    assert length(answered) * 10 > length(asked) * 7, inspect(asked -- answered)
  end

  defp problems({:ok, %{"records" => records} = answer}, tool, theirs) do
    marked = if JSON.encode!(answer) =~ HubRows.marker(), do: [:marked], else: []
    marked ++ sensitive(records, tool.resource) ++ foreign(records, theirs)
  end

  defp problems(failed, _tool, _theirs), do: [failed]

  # One read a resource, as its paths and fields are the resource's: its primary one when it takes
  # no input, else the first that takes none.
  defp reads(caller) do
    caller
    |> Catalog.for("all")
    |> Enum.filter(
      &(&1.risk == :read and &1.get_by == [] and is_nil(&1.server_id) and
          &1 |> Tool.for_caller(caller) |> plain_read?())
    )
    |> Enum.sort_by(&(not primary?(&1)))
    |> Enum.uniq_by(& &1.resource)
  end

  defp plain_read?(%{resource: resource, action: action} = tool),
    do:
      match?(%{type: :read, get?: false, arguments: []}, Info.action(resource, action)) and
        Tool.include_names(tool) != []

  defp primary?(%{resource: resource, action: action}),
    do: match?(%{name: ^action}, Info.primary_action(resource, :read))

  # Every path the tool offers, and every one a call may go on to from there.
  defp paths(tool) do
    names = Tool.include_names(tool)

    further =
      for name <- names,
          relationship =
            Info.relationship(tool.resource, String.to_existing_atom(hd(String.split(name, ".")))),
          %{name: next} <- Info.public_relationships(relationship.destination),
          path = "#{name}.#{next}",
          Tool.included(tool, [path]) != [],
          do: path

    Enum.uniq(names ++ further)
  end

  defp fields(tool, paths) do
    mode = if Tool.twin?(tool), do: :twin, else: :tenant

    for {type, resource} <- Tool.field_types(tool, paths), into: %{} do
      needing =
        for %{arguments: arguments, name: name} <- Info.calculations(resource),
            Enum.any?(arguments, &(not &1.allow_nil? and is_nil(&1.default))),
            do: name

      {type,
       for(name <- Tool.resource_fields(resource, mode), name not in needing, do: to_string(name))}
    end
  end

  defp sensitive(values, resource) when is_list(values),
    do: Enum.flat_map(values, &sensitive(&1, resource))

  defp sensitive(%{} = record, resource) do
    {secret, nested} = Limits.secrets(resource)

    for(name <- secret, is_map_key(record, name), do: {resource, name}) ++
      for(
        {name, inner} <- nested,
        value = record[name],
        found <- sensitive(value, inner),
        do: found
      )
  end

  defp sensitive(_value, _resource), do: []

  defp foreign(values, theirs) when is_list(values),
    do: Enum.flat_map(values, &foreign(&1, theirs))

  defp foreign(%{} = record, theirs) do
    own =
      if is_binary(record["id"]) and record["id"] in theirs, do: [{:foreign, record}], else: []

    own ++ Enum.flat_map(Map.values(record), &foreign(&1, theirs))
  end

  defp foreign(_value, _theirs), do: []

  defp related?(record, paths), do: Enum.any?(paths, &(record[&1] not in [nil, []]))

  defp put_env(key, given) do
    before = Application.get_env(:mishka_automation, key)
    Application.put_env(:mishka_automation, key, given)

    on_exit(fn ->
      case before do
        nil -> Application.delete_env(:mishka_automation, key)
        kept -> Application.put_env(:mishka_automation, key, kept)
      end
    end)
  end
end
