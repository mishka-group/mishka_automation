# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.MaterialTest do
  @moduledoc """
  What a judge reads of one answer (#333): what it started from, what its steps read, and what the model
  wrote. A number, a list and an empty field are said as a page says them.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Evals.Material

  doctest Material

  test "fields are a line each, and an empty one is not there" do
    outcome = %{"title" => "Mugs", "tags" => ["blue"], "price" => 12, "note" => ""}

    assert %{start: "about: mugs", read: [], answer: [{"answer", said}]} =
             Material.of(outcome, %{"about" => "mugs"})

    assert said == ~s(price: 12\ntags: ["blue"]\ntitle: Mugs)
  end
end
