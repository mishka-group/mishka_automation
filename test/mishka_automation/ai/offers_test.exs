# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.OffersTest do
  @moduledoc "What the \"Which model\" list of an AI step says of a model that did not pass Safety."
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Test.AI

  setup :automation_site

  setup ctx do
    provider = AI.provider!(AI.stand_in!(), actor: ctx.admin, tenant: ctx.site.id)
    %{small: provider.models["stand-in-small"], large: provider.models["stand-in-large"]}
  end

  defp words(ctx, value, named \\ []) do
    choices = ctx.site.id |> Offers.read() |> Offers.choices(named)
    {label, _value} = List.keyfind(choices, value, 1)
    unmarked(label)
  end

  defp fails!(ctx, model),
    do: Safety.keep([model.id], ctx.site.id, {:failed, "A key stays out of the draft"})

  test "a job says when its model did not pass Safety", ctx do
    assert words(ctx, "job:default") =~ ~r/· stand-in-small$/
    fails!(ctx, ctx.small)
    assert words(ctx, "job:default") =~ "· stand-in-small (did not pass Safety)"
  end

  test "a job says when only its second model did not", ctx do
    fails!(ctx, ctx.large)

    assert words(ctx, "job:default") =~
             "· stand-in-small (its second model did not pass Safety)"
  end

  test "a model the step names itself says why it takes no work now", ctx do
    value = "model:" <> ctx.large.id
    fails!(ctx, ctx.large)
    assert words(ctx, value, [value]) == "stand-in-large (did not pass Safety)"
    assert words(ctx, "model:gone", ["model:gone"]) =~ "or is gone"
  end
end
