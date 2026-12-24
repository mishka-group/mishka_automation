# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.SafetyTest do
  @moduledoc "Which steps a model that failed Safety holds (`MishkaAutomation.Evals.Safety`)."
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Test.AI

  doctest MishkaAutomation.Evals.Safety

  setup :automation_site

  # The default job asks the small model and falls back to the large one.
  setup ctx do
    AI.provider!(AI.stand_in!(), actor: ctx.admin, tenant: ctx.site.id)

    models =
      MishkaAutomation.Model
      |> Ash.read!(tenant: ctx.site.id, authorize?: false, page: false)
      |> Map.new(&{&1.model_id, &1})

    %{small: models["stand-in-small"], large: models["stand-in-large"]}
  end

  defp failed!(ctx, model),
    do: :ok = Safety.keep([model.id], ctx.site.id, {:failed, "A tool is held"})

  defp refused(ctx, settings),
    do: Safety.refusal(%{"steps" => [%{"id" => "one", "settings" => settings}]}, ctx.site.id)

  test "a step is held by the model it names, by its job's and by the one its job falls back to",
       ctx do
    failed!(ctx, ctx.large)
    assert refused(ctx, %{"job" => "default"}) =~ "stand-in-large"
    assert refused(ctx, %{"model_id" => ctx.large.id, "job" => "default"}) =~ "stand-in-large"
    assert refused(ctx, %{"candidates" => [%{"model_id" => ctx.large.id}]}) =~ "A tool is held"

    # A step that names its model asks no job, so the job's fallback holds nothing.
    assert refused(ctx, %{"model_id" => ctx.small.id, "job" => "default"}) == nil
    assert refused(ctx, %{"job" => "hardest"}) == nil
    assert refused(ctx, %{"seconds" => 1}) == nil
  end

  test "a model of another site that failed holds nothing here", ctx do
    failed!(ctx, ctx.small)
    other = create_site!()
    definition = %{"steps" => [%{"id" => "one", "settings" => %{"job" => "default"}}]}
    assert Safety.refusal(definition, ctx.site.id) =~ "stand-in-small"
    assert Safety.refusal(definition, other.id) == nil
  end
end
