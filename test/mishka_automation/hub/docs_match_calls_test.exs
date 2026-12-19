# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.DocsMatchCallsTest do
  @moduledoc """
  What the hub tells an agent about a read is what the read takes. For every tool of a master's
  whole catalogue that takes `fields` (a read, a create, an update), `describe_tool` and
  `lua_docs` advertise the same arguments, every
  name `fields` lists is accepted by the door's argument check (no `unknown_field`), and every
  name the filter or the sort lists is either takeable in `fields` or a field that is not
  selectable by design: a sensitive attribute, or a calculation that needs an argument, which
  `field_inputs` names with its arguments.
  """
  # The catalogue and the kept Lua surfaces are the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Hub.{Catalog, Tool}
  alias MishkaAutomation.Hub.Lua.Docs

  @moduletag :capture_log

  setup do
    people = people!([])
    %{caller: caller(people.master, people.site.id, group: "all", read_only: false)}
  end

  defp reads(caller),
    do: for(%Tool{} = tool <- Catalog.for(caller, "all"), Tool.field_names(tool) != [], do: tool)

  defp filter_names(%{"properties" => %{"filter" => %{"description" => text}}}) do
    case Regex.run(~r/Fields: ([^.]+)\./, text) do
      [_all, names] -> String.split(names, ", ")
      nil -> []
    end
  end

  defp filter_names(_schema), do: []

  defp sort_names(%{
         "properties" => %{"sort" => %{"items" => %{"properties" => %{"field" => field}}}}
       }),
       do: field["enum"] || []

  defp sort_names(_schema), do: []

  # What lua_docs says of `tool`, when a script may call it: a change that asks a person first
  # is no Lua tool.
  defp lua_docs(caller, tool) do
    case Docs.answer(caller, Docs.path(tool.name), nil) do
      %{"arguments" => arguments} -> [{"lua_docs", arguments}]
      _not_a_lua_tool -> []
    end
  end

  defp field_enum(schema), do: get_in(schema, ["properties", "fields", "items", "enum"]) || []

  defp not_selectable_by_design(%Tool{resource: resource} = tool) do
    sensitive =
      for %{sensitive?: true, name: name} <- Ash.Resource.Info.attributes(resource), do: name

    Enum.map(sensitive, &Atom.to_string/1) ++ needing_arguments(tool)
  end

  test "every name a read advertises in fields is taken, and no filter or sort name is silently left out",
       ctx do
    reads = reads(ctx.caller)
    assert length(reads) > 50

    offenders =
      for tool <- reads,
          {where, schema} <- [{"describe_tool", Tool.schema(tool)} | lua_docs(ctx.caller, tool)],
          {problem, field} <- problems(tool, schema),
          do: "#{tool.name} (#{where}): #{problem} #{field}"

    assert offenders == [],
           "#{length(offenders)} offending tool fields:\n" <> Enum.join(offenders, "\n")
  end

  # A calculation that needs an argument is taken in fields with its arguments in field_inputs,
  # so it is checked there; every other name is sent alone.
  defp problems(tool, schema) do
    advertised = field_enum(schema)
    by_design = not_selectable_by_design(tool)
    argued = needing_arguments(tool)
    sent = advertised -- argued

    refused =
      case Tool.arranged(tool, %{"fields" => sent}) do
        {:ok, _arranged} -> []
        {:invalid, _kind, _table} -> Enum.map(sent, &{"fields refused", &1})
        other -> [{"fields check answered #{inspect(other)}:", "-"}]
      end

    unargued =
      for name <- argued,
          name in advertised,
          is_nil(
            get_in(schema, [
              "properties",
              "field_inputs",
              "properties",
              Tool.type_of(tool.resource),
              "properties",
              name
            ])
          ),
          do: {"needs arguments, not named in field_inputs:", name}

    left_out =
      for name <- Enum.uniq(filter_names(schema) ++ sort_names(schema)),
          name not in advertised,
          name not in by_design,
          do: {"named in filter or sort, not in fields:", name}

    refused ++ unargued ++ left_out
  end

  defp needing_arguments(%Tool{resource: resource}),
    do:
      for(
        %{name: name, arguments: arguments} <- Ash.Resource.Info.calculations(resource),
        Enum.any?(arguments, &(not &1.allow_nil? and is_nil(&1.default))),
        do: Atom.to_string(name)
      )
end
