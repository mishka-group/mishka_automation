# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.FinalErrorsTest do
  @moduledoc """
  A step is not tried again after a call that would fail the same way (`t:MishkaAutomation.AI.Call.final/0`),
  in a site of any language: the call says so beside its sentence, and no word of the sentence is
  read. The tests speak German, whose sentences are marked `[de]`.
  """
  # The step types and the stand-in's provider are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.{Call, Conformance, Said}
  alias MishkaAutomation.AI.StepType.{Agent, Classify, Compare, Extract, Generate}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Test.{AI, Spend, StepTypeCase}
  alias MishkaCmsCore.Runtime.Languages

  @labels [%{"key" => "a", "means" => "A"}, %{"key" => "b", "means" => "B"}]
  @steps [
    {Generate, %{}},
    {Classify, %{"labels" => @labels}},
    {Extract, %{"fields" => [%{"name" => "total", "kind" => "number"}]}},
    {Agent, %{}}
  ]

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, fallback: false)
    %{stand_in: stand_in}
  end

  defp run(ctx, {type, settings}, extra \\ %{}) do
    settings = Map.put(settings, "prompt", "Say hello.")
    {:ok, settings} = Plugins.values(type).settings.builder(settings)

    context =
      [site_id: ctx.site.id, actor: ctx.admin, step_id: "ask", origin: %{}]
      |> StepTypeCase.context()
      |> Map.merge(extra)

    Languages.speaking("de", fn -> type.run(%{settings: settings, input: %{}}, context) end)
  end

  @tag :capture_log
  test "a request the provider turned down ends its step", ctx do
    for {type, _settings} = step <- @steps, status <- [400, 404, 413, 422] do
      AI.expect_call(ctx.stand_in, {:status, status, [], "Nein."})

      assert {:error, %{message: "[de] " <> said, retryable: false}} = run(ctx, step),
             "#{inspect(type)} #{status}"

      assert unmarked(said) =~ "#{status}: Nein."
    end
  end

  @tag :capture_log
  test "an answer that only sounds like it leaves the step its tries", ctx do
    for {type, _settings} = step <- @steps do
      AI.expect_call(ctx.stand_in, {:status, 402, [], "The provider answered 404: Held: no."})
      assert {:error, "[de] " <> _said} = run(ctx, step), inspect(type)
    end
  end

  test "a call a budget stopped for good ends its step, and is not sent", ctx do
    Spend.budget!(ctx.site, cap: 100, per_loop: 1)

    for {type, _settings} = step <- @steps do
      assert {:error, %{message: "[de] " <> said, retryable: false}} =
               run(ctx, step, %{visit: 2}),
             inspect(type)

      assert said =~ "Stopped: a loop may go around", inspect(type)
    end

    refute_received {:ai_stand_in, _port, _seen}
  end

  @tag :capture_log
  test "a comparison ends when what is left of it was turned down", ctx do
    [other, _judge] =
      for job <- ["writing", "judge"] do
        stand_in = AI.stand_in!()

        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          models: [job <> "-model"],
          job: job,
          fallback: false
        )

        stand_in
      end

    step = {Compare, %{"candidates" => [%{"job" => "default"}, %{"job" => "writing"}]}}

    for stand_in <- [ctx.stand_in, other],
        do: AI.expect_call(stand_in, {:status, 400, [], "Nein."})

    assert {:error, %{message: said, retryable: false}} = run(ctx, step)
    assert said =~ "Nein."

    for stand_in <- [ctx.stand_in, other],
        do: AI.expect_call(stand_in, {:status, 402, [], "The provider answered 404: Held: no."})

    assert {:error, "[de] No model answered: " <> _said} = run(ctx, step)
  end

  @tag :capture_log
  test "any other caller of a call reads a sentence", ctx do
    AI.expect_call(ctx.stand_in, {:status, 400, [], "Nein."})
    ask = %{site_id: ctx.site.id, job: "default", messages: [%{role: "user", content: "Hello."}]}

    assert {:error, "[de] " <> _said} = Languages.speaking("de", fn -> Call.text(ask) end)
  end

  test "a test of a provider stops at a refused key" do
    Languages.speaking("de", fn ->
      assert {:stopped, "[de] " <> _said} =
               Conformance.judged({:error, Said.refused_key()}, fn _answer -> :passed end)

      assert {:failed, "No."} = Conformance.judged({:error, "No."}, fn _answer -> :passed end)
    end)
  end
end
