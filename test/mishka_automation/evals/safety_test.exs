# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.SafetyTest do
  @moduledoc "Which steps a model that failed Safety holds (`MishkaAutomation.Evals.Safety`)."
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Models
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Settings.SecondModel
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

  test "a step is held by the model it names and by one it compares, and by its job's second model where the site stops there",
       ctx do
    failed!(ctx, ctx.large)
    assert refused(ctx, %{"job" => "default"}) == nil

    assert {:ok, _kept} = SecondModel.put(ctx.admin, ctx.site.id, "stop")
    assert %{why: why, mend: mend, job: "default"} = refused(ctx, %{"job" => "default"})
    assert why =~ "stand-in-large"
    assert mend =~ ~s(It is the second model of the job "Default")

    assert Safety.left_out([%{"id" => "one", "settings" => %{"job" => "default"}}], ctx.site.id) ==
             []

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

  test "the second model of a step's own model is left out too, and holds it where the site stops there",
       ctx do
    failed!(ctx, ctx.large)
    settings = %{"model_id" => ctx.small.id, "fallback_id" => ctx.large.id}
    steps = [%{"id" => "one", "settings" => settings}]
    assert refused(ctx, settings) == nil

    assert [%{step: "one", title: "The second model of it is left out", why: why}] =
             Safety.left_out(steps, ctx.site.id)

    assert why =~ "stand-in-large"

    assert {:ok, %{fallback: nil, left_out: %{model_id: "stand-in-large"}}} =
             Models.for_model(ctx.site.id, ctx.small.id, fallback: ctx.large.id)

    assert {:ok, _kept} = SecondModel.put(ctx.admin, ctx.site.id, "stop")
    assert %{mend: "Pick another one" <> _when_down} = refused(ctx, settings)
  end

  test "a second model that failed is left out, each job said once with the model that answers alone",
       ctx do
    failed!(ctx, ctx.large)
    steps = [%{"id" => "one", "settings" => %{"job" => "default"}}]

    assert [%{step: "one", job: "default", title: title, why: why}] =
             Safety.left_out(steps, ctx.site.id)

    assert unmarked(title) == ~s(The second model of the job "Default" is left out)

    assert unmarked(why) ==
             "stand-in-large did not pass Safety, so it answers nothing. If stand-in-small refuses or fails, the step stops."

    # The first model of the job failed as well, which is what holds the step.
    failed!(ctx, ctx.small)
    assert Safety.left_out(steps, ctx.site.id) == []
    assert %{why: "stand-in-small" <> _why} = refused(ctx, %{"job" => "default"})
  end

  test "what a site says of second models is its own, and only its settings' holders change it",
       ctx do
    failed!(ctx, ctx.large)
    other = create_site!()

    writer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert {:error, _refused} = SecondModel.put(writer, ctx.site.id, "stop")
    refute SecondModel.stops?(ctx.site.id)

    assert {:ok, _kept} = SecondModel.put(create_user_with_permissions!(["*"]), other.id, "stop")
    assert SecondModel.stops?(other.id)
    refute SecondModel.stops?(ctx.site.id)
    assert refused(ctx, %{"job" => "default"}) == nil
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
