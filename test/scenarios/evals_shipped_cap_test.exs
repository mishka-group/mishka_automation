# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsShippedCapTest do
  @moduledoc """
  Every suite a site gets by itself runs with what it ships with (#335): its cap holds the dearest of its examples
  at all its tries, and half as much again for what the others cost, on a model at the price of a large one. A night
  holds each of them too. "Checks and judges" gets its examples from what people mark, so it ships with none.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}

  alias MishkaAutomation.Evals.{Example, Night, Provide}
  alias MishkaAutomation.{EvalSuite, Plugins}
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Install.Extensions

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    prices = for name <- ~w(stand-in-small stand-in-large), into: %{}, do: {name, {"5", "25"}}
    AI.provider!(AI.stand_in!(), actor: ctx.admin, tenant: ctx.site.id, prices: prices)
    create_project!([name: "Shop"], actor: ctx.admin, tenant: ctx.site.id)
    :ok
  end

  test "each suite's cap holds its dearest example with room for the others", ctx do
    Provide.missing(ctx.site.id)

    worst =
      for suite <- Ash.read!(EvalSuite, tenant: ctx.site.id, authorize?: false),
          {:ok, subject} = Plugins.fetch(:eval_subjects, suite.subject),
          function_exported?(subject, :worst, 2),
          examples(suite) != [],
          into: %{},
          do: {suite.subject, dearest(subject, suite)}

    assert %{"automation.builder" => _, "automation.safety" => _, "automation.steps" => _} = worst

    for {key, {dearest, cap}} <- worst do
      assert Decimal.lte?(Decimal.mult(dearest, "1.5"), cap),
             "#{key} ships with a cap of #{cap}, and one example may cost #{dearest}"

      assert Decimal.lte?(cap, Night.of(ctx.site.id).cap)
    end
  end

  # What its dearest example may cost at all its tries, and what one run of it may.
  defp dearest(subject, suite) do
    {:ok, state} = subject.rehearsed(suite, %{})
    tries = suite.tries || Plugins.values(subject).tries

    dearest =
      suite
      |> examples()
      |> Enum.map(&(&1 |> Example.of() |> subject.worst(state) |> Decimal.mult(tries)))
      |> Enum.max(Decimal)

    {dearest, suite.cap}
  end
end
