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
    assert %{why: why, mend: mend, job: "default"} = refused(ctx, %{"job" => "default"})
    assert why =~ "stand-in-large"
    assert mend =~ ~s(It is the second model of the job "Default")

    assert %{why: why, mend: "Give its step another model.", job: nil} =
             refused(ctx, %{"model_id" => ctx.large.id, "job" => "default"})

    assert why =~ "stand-in-large"
    assert %{why: why} = refused(ctx, %{"candidates" => [%{"model_id" => ctx.large.id}]})
    assert why =~ "A tool is held"

    # A step that names its model asks no job, so the job's fallback holds nothing.
    assert refused(ctx, %{"model_id" => ctx.small.id, "job" => "default"}) == nil
    assert refused(ctx, %{"job" => "hardest"}) == nil
    assert refused(ctx, %{"seconds" => 1}) == nil
  end

  test "a model of another site that failed holds nothing here", ctx do
    failed!(ctx, ctx.small)
    other = create_site!()
    definition = %{"steps" => [%{"id" => "one", "settings" => %{"job" => "default"}}]}
    assert %{why: why, mend: mend} = Safety.refusal(definition, ctx.site.id)
    assert why =~ "stand-in-small"
    assert mend =~ ~s(It is the model of the job "Default")
    assert Safety.refusal(definition, other.id) == nil
  end
end
