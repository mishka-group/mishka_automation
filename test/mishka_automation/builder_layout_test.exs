# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.LayoutTest do
  @moduledoc """
  The Builder's forms are drawn in the Inspector rail, about 250px wide, whatever the window's
  width: a field may span only the columns its grid has (a wider span adds a column the browser
  squeezes every other field into), and a code editor, with the fields that go with it, takes the
  rail's whole width.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Builder.GroupSetup
  alias MishkaAutomation.Builder.ScriptSetup
  alias MishkaGervaz.Resource.Info.Form, as: Info

  defp forms do
    {:ok, modules} = :application.get_key(:mishka_automation, :modules)

    for module <- modules,
        match?("Elixir.MishkaAutomation.Builder." <> _rest, Atom.to_string(module)),
        Code.ensure_loaded?(module),
        Spark.Dsl.is?(module, Ash.Resource),
        MishkaGervaz.Resource in Spark.extensions(module),
        Info.fields(module) != [],
        do: module
  end

  defp columns(form, name) do
    case Enum.find(Info.groups(form), &(name in (&1[:fields] || []))) do
      nil -> get_in(Info.layout(form) || %{}, [:columns]) || 1
      group -> get_in(group, [:ui, :columns]) || 1
    end
  end

  defp span(field), do: get_in(field, [:ui, :span]) || 1
  defp code?(field), do: is_map(get_in(field, [:ui, :extra])) and field.ui.extra[:code] != nil

  test "every Builder form is checked" do
    assert ScriptSetup in forms()
    assert GroupSetup in forms()
  end

  test "no field spans more columns than its grid has" do
    for form <- forms(), field <- Info.fields(form) do
      assert span(field) <= columns(form, field.name),
             "#{inspect(form)}.#{field.name} spans #{span(field)} of #{columns(form, field.name)} columns"
    end
  end

  test "a code editor takes the rail's whole width" do
    for form <- forms(), field <- Info.fields(form), code?(field) do
      assert columns(form, field.name) == 1,
             "#{inspect(form)}.#{field.name} is a code editor in a #{columns(form, field.name)}-column grid"
    end
  end

  test "a group's Done when, its count and its Lua expression take the whole width" do
    for name <- [:join, :count, :join_expression] do
      assert columns(GroupSetup, name) == 1
    end
  end

  test "a Lua step's time and memory limits share one line of two equal columns" do
    assert columns(ScriptSetup, :time_limit_ms) == 2
    assert columns(ScriptSetup, :memory_mb) == 2
  end
end
