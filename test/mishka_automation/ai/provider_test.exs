# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ProviderTest do
  @moduledoc """
  A provider plugin's catalog (#265): the family of a model is its id without its version tokens,
  and a hosted provider's newest model of each family is its current one, which a first key adds.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Provider

  doctest MishkaAutomation.AI.Provider

  test "a hosted provider marks the newest model of each family as current, one a family" do
    for kind <- [:anthropic, :openai] do
      models = Provider.catalog(kind)
      current = Enum.filter(models, & &1.current?)

      assert current != []
      assert length(current) < length(models)

      assert current |> Enum.map(&Provider.family(&1.id)) |> Enum.uniq() |> length() ==
               length(current)
    end
  end
end
