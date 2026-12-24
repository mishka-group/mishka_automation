# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.RecordsTest do
  @moduledoc "The records of a value a check reads one by one, and the place that carries its record."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.Check.Records

  doctest MishkaAutomation.Evals.Check.Records

  test "a value with no record in it is read whole" do
    assert Records.each(%{"records" => []}) == [{nil, %{"records" => []}}]
    assert Records.each([%{"title" => "Tea"}]) == [{nil, [%{"title" => "Tea"}]}]
  end

  test "a place carries the record it is in, and none when it is in none" do
    assert Records.mark(%{"said" => "No alt"}, "a") == %{"said" => "No alt", "record" => "a"}
    assert Records.mark(%{"said" => "No alt"}, nil) == %{"said" => "No alt"}
  end
end
