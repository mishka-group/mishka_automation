# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.OfRunTest do
  @moduledoc """
  What a run gives an eval example (#331): what its models wrote without what a step says of its call,
  and one source in four held back, always the same ones. Reading a real run is in
  `MishkaAutomation.Scenarios.EvalsFromRunsTest`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.OfRun

  doctest OfRun

  test "about one page in four is held back, whatever its address says after the path" do
    held = for n <- 1..400, OfRun.held?(%{"url" => "https://example.com/p/#{n}"}), do: n
    assert length(held) in 70..130

    for n <- held do
      assert OfRun.held?(%{"url" => "https://example.com/p/#{n}/?from=mail"})
    end

    assert OfRun.held?(%{"text" => "Hi"}) == OfRun.held?(%{"text" => "Hi"})
  end

  test "only the fields a step's author named are what it wrote, when they are named" do
    step = %{
      "output" => %{"title" => "Mugs", "language" => "en", "usage" => %{}},
      "shape" => [%{"name" => "title", "kind" => "text"}]
    }

    assert OfRun.wrote(step) == %{"title" => "Mugs"}
  end
end
