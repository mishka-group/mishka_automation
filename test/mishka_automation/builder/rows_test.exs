# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.RowsTest do
  @moduledoc "The rows a form posts, read the same for every nested list of a step's forms."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Builder.{Rows, WorkflowInputs}

  doctest MishkaAutomation.Builder.Rows

  test "a list, a map of places and nothing at all are read; what is no place holds no row" do
    assert Rows.rows([%{name: "a"}, %{"name" => "b"}]) == [%{"name" => "a"}, %{"name" => "b"}]
    assert Rows.rows(%{0 => %{name: "a"}}) == [%{"name" => "a"}]

    assert Rows.rows(%{"x" => %{"name" => "x"}, "1a" => %{}, "0" => %{"name" => "a"}}) == [
             %{"name" => "a"}
           ]

    assert Rows.rows(nil) == []
    assert Rows.rows("") == []
  end

  test "the inputs of a workflow are read from the same rows, those inside a list too" do
    inner = %{"_empty" => "1", "0" => %{"name" => "street", "type" => "string"}}

    rows = %{
      "_empty" => "1",
      "1" => %{"name" => "addresses", "type" => "list", "fields" => inner},
      "0" => %{"name" => "title", "type" => "string"}
    }

    assert %{"fields" => [%{"name" => "title"}, %{"name" => "addresses"} = list]} =
             WorkflowInputs.from_rows(rows, nil)

    assert [%{"name" => "street"}] = WorkflowInputs.item_rows(list)
    assert WorkflowInputs.from_rows(%{"_empty" => "1"}, nil) == nil
  end
end
