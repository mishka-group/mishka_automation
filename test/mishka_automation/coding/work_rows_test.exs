# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.WorkRowsTest do
  @moduledoc "The rows of a task without a repository: what is kept of them and which names are refused."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.WorkRows

  doctest WorkRows, import: true

  test "a value is kept as it was typed, and an empty row is none" do
    assert WorkRows.value(%{"name" => " rows ", "value" => " tea"}) ==
             %{"name" => "rows", "value" => " tea"}

    assert WorkRows.value(%{"name" => " ", "value" => ""}) == nil
    assert WorkRows.value(%{"value" => "tea"}) == %{"name" => "", "value" => "tea"}
  end

  test "more rows than a task takes are refused" do
    rows = for n <- 1..51, do: %{"name" => "row_#{n}"}
    assert WorkRows.refused(rows) =~ "At most"
    assert rows |> tl() |> WorkRows.refused() == nil
  end

  test "a field that was just added is a needed text, and one that was switched off stays off" do
    rows = %{"0" => %{"name" => ""}, "1" => %{"kind" => "date", "needed" => "false"}}

    assert %{"form" => %{"fields" => fields}} =
             WorkRows.started(%{"form" => %{"fields" => rows}})

    assert fields == %{
             "0" => %{"name" => "", "kind" => "text", "needed" => true},
             "1" => %{"kind" => "date", "needed" => false}
           }

    assert WorkRows.started(%{"form" => %{}}) == %{"form" => %{}}
  end
end
