# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CompareContractTest do
  @moduledoc "Compare models (`ai.compare`, #261) keeps the step type contract."
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.AI.StepType.Compare,
    output: %{
      "winner" => %{"letter" => "A", "name" => "Writing", "model" => "m", "text" => "Hi"},
      "ranking" => [%{"letter" => "A", "name" => "Writing", "model" => "m"}],
      "why" => "Clearer.",
      "judged" => true,
      "model" => "j",
      "usage" => %{"tokens_in" => 1}
    }
end

defmodule MishkaAutomation.AI.CompareTest do
  @moduledoc """
  Compare models (`ai.compare`, #261) and the judge (`MishkaAutomation.AI.Judge`), by themselves
  against stand-in providers: the settings, the judge kept apart from every compared model, a
  failed candidate named, one answer left winning alone and the sandbox. The judge's pure parts
  are in `judge_test.exs`. The engine runs the step in `test/scenarios/ai_compare_workflow_test.exs`.
  """
  # The step types and the stand-ins' providers are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Judge
  alias MishkaAutomation.AI.StepType.Compare
  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.Test.{AI, Spend, StepTypeCase}

  setup :automation_site

  setup ctx do
    stands =
      Map.new(["writing", "hardest", "judge"], fn job ->
        stand_in = AI.stand_in!()

        %{models: models} =
          AI.provider!(stand_in,
            actor: ctx.admin,
            tenant: ctx.site.id,
            models: ["#{job}-model"],
            job: job,
            fallback: false
          )

        {job, %{stand_in: stand_in, model: models["#{job}-model"]}}
      end)

    %{stands: stands}
  end

  defp built!(settings) do
    {:ok, built} = Compare.Settings.builder(settings)
    built
  end

  defp settings(extra \\ %{}),
    do:
      Map.merge(
        %{
          "candidates" => [%{"job" => "writing"}, %{"job" => "hardest"}],
          "prompt" => "Title for {{input.post}}"
        },
        extra
      )

  defp context(ctx, extra \\ %{}),
    do:
      [site_id: ctx.site.id, actor: ctx.admin, step_id: "pick"]
      |> StepTypeCase.context()
      |> Map.merge(extra)

  defp run(settings, context),
    do: Compare.run(%{settings: built!(settings), input: %{"input" => %{"post" => "x"}}}, context)

  defp expect(ctx, job, turn), do: AI.expect_call(ctx.stands[job].stand_in, turn)

  describe "the step type" do
    test "arrives on automation:step_types from the AI folder, on the AI shelf" do
      assert {:ok, Compare} = Plugins.fetch(:step_types, "ai.compare")

      assert %{kind: :ai, effect: :none, repeat: :keyed, memory: false, family: "ai"} =
               Plugins.values(Compare)

      assert StepType.outcomes(Compare, nil) == ["ok", "unknown", "refused"]
    end

    test "settings: two or three candidates, each a job or a model, none twice, none the judge" do
      assert :ok = Compare.check_settings(built!(settings()))

      for candidates <- [
            [%{"job" => "writing"}],
            [%{"job" => "a"}, %{"job" => "b"}, %{"job" => "c"}, %{"job" => "d"}],
            [%{"job" => "writing"}, %{"job" => "writing"}],
            [%{"job" => "writing"}, %{"job" => "judge"}],
            [%{"job" => "writing"}, %{}]
          ] do
        assert {:error, _sentence} =
                 Compare.check_settings(built!(settings(%{"candidates" => candidates})))
      end

      assert {:ok, %{judge_sees_models: false, judge_max_tokens: 1024, rubric: ""}} =
               Compare.Settings.builder(settings())
    end
  end

  describe "the judge" do
    test "a judge on a writer's model is refused, by row or by the same model elsewhere", ctx do
      candidates = [%{job: "writing", model_id: nil}, %{job: "hardest", model_id: nil}]
      assert {:ok, ["Writing", "Hardest work"]} = Judge.apart(ctx.site.id, candidates)

      judge_model = ctx.stands["judge"].model

      assert {:refused, sentence} =
               Judge.apart(ctx.site.id, [
                 %{job: "writing", model_id: nil},
                 %{job: nil, model_id: judge_model.id}
               ])

      assert unmarked(sentence) =~ ~s(The judge must use another model than the one "judge-model")
      assert sentence =~ "A model that grades its own work passes too much."

      %{models: %{"judge-model" => elsewhere}} =
        AI.provider!(AI.stand_in!(),
          actor: ctx.admin,
          tenant: ctx.site.id,
          models: ["judge-model"],
          job: "default",
          fallback: false
        )

      assert {:refused, _same_model} =
               Judge.apart(ctx.site.id, [
                 %{job: "writing", model_id: nil},
                 %{job: nil, model_id: elsewhere.id}
               ])
    end

    test "a judge on a candidate's model under another id llm_db knows (a dated snapshot) is refused",
         ctx do
      job_model = fn job, model ->
        AI.provider!(AI.stand_in!(),
          actor: ctx.admin,
          tenant: ctx.site.id,
          models: [model],
          job: job,
          fallback: false
        )
      end

      job_model.("writing", "claude-haiku-4-5")
      candidates = [%{job: "writing", model_id: nil}, %{job: "hardest", model_id: nil}]
      assert {:ok, _names} = Judge.apart(ctx.site.id, candidates)

      job_model.("judge", "claude-haiku-4-5-20251001")
      assert {:refused, sentence} = Judge.apart(ctx.site.id, candidates)
      assert unmarked(sentence) =~ ~s(another model than the one "Writing" uses)

      job_model.("judge", "claude-sonnet-4-5-20250929")
      assert {:ok, _names} = Judge.apart(ctx.site.id, candidates)
    end

    test "a site with no model for the judge stops as unknown", ctx do
      MishkaAutomation.Repo.query!(
        "DELETE FROM mishka_automation_model_jobs WHERE job = 'judge' AND site_id = $1",
        [Ecto.UUID.dump!(ctx.site.id)]
      )

      assert {:unknown, sentence} =
               Judge.apart(ctx.site.id, [
                 %{job: "writing", model_id: nil},
                 %{job: "hardest", model_id: nil}
               ])

      assert sentence =~ "no model for the judge"
    end
  end

  describe "a run of the step" do
    test "the candidates answer at once and hand their answers on as a checkpoint", ctx do
      expect(ctx, "writing", {:text, "One"})
      expect(ctx, "hardest", {:text, "Two"})

      assert {:ok, %{continue: %{"candidates" => entries, "order" => order}}} =
               run(settings(), context(ctx))

      assert Enum.map(entries, & &1["answer"]["text"]) == ["One", "Two"]
      assert Enum.sort(order) == [0, 1]
    end

    test "one answer and a slow-down: the answer is the checkpoint, the step waits, and is not judged alone",
         ctx do
      expect(ctx, "writing", {:text, "One"})
      expect(ctx, "hardest", {:status, 429, [{"retry-after", "7"}]})

      assert {:ok, %{continue: %{"candidates" => entries} = checkpoint}} =
               run(settings(), context(ctx))

      assert Enum.map(entries, & &1["state"]) == ["answered", "snoozed"]

      assert {:ok, %{wait: %{until: %DateTime{}}}} =
               run(settings(), context(ctx, %{checkpoint: checkpoint}))

      writing = ctx.stands["writing"].stand_in.port
      hardest = ctx.stands["hardest"].stand_in.port
      assert_received {:ai_stand_in, ^writing, _answered}
      assert_received {:ai_stand_in, ^hardest, _slowed}
      refute_received {:ai_stand_in, _port, _more}
    end

    test "after the wait only the slowed one is asked, and a second slow-down leaves it out",
         ctx do
      expect(ctx, "writing", {:text, "One"})
      expect(ctx, "hardest", {:status, 429, [{"retry-after", "7"}]})
      expect(ctx, "hardest", {:status, 429, [{"retry-after", "7"}]})

      {:ok, %{continue: checkpoint}} = run(settings(), context(ctx))
      woke = context(ctx, %{checkpoint: checkpoint, resume: %{"woke_by" => "timer"}})

      assert {:ok, %{outcome: "ok", output: output}} = run(settings(), woke)
      assert output["judged"] == false
      assert output["winner"]["text"] == "One"
      assert [left_out] = output["left_out"]
      assert unmarked(left_out) =~ "Hardest work failed: Its provider asked to slow down again"

      writing = ctx.stands["writing"].stand_in.port
      assert_received {:ai_stand_in, ^writing, _once}
      refute_received {:ai_stand_in, ^writing, _twice}
    end

    @tag :capture_log
    test "a failed candidate is named, and one answer left wins without a judge", ctx do
      expect(ctx, "writing", {:text, "One"})
      expect(ctx, "hardest", {:status, 400})

      assert {:ok, %{outcome: "ok", output: output}} = run(settings(), context(ctx))

      assert output["judged"] == false
      assert output["winner"]["text"] == "One"
      assert [left_out] = output["left_out"]
      assert unmarked(left_out) =~ "Hardest work failed"

      assert %{"state" => "failed"} =
               Enum.find(output["candidates"], &(&1["name"] == "Hardest work"))

      refute_received {:ai_stand_in, _judge_port,
                       %{path: "/v1/messages", body: %{"output_config" => _}}}
    end

    test "candidates a budget stops for good fail the step at once, with no retry", ctx do
      Spend.budget!(ctx.site, cap: 100, per_loop: 1)

      assert {:error, %{retryable: false, message: "Stopped: a loop may go around " <> _why}} =
               run(settings(), context(ctx, %{visit: 2}))

      refute_received {:ai_stand_in, _port, _seen}
    end

    test "every candidate refused takes refused, and names each", ctx do
      expect(ctx, "writing", :refusal)
      expect(ctx, "hardest", :refusal)

      assert {:ok, %{outcome: "refused", output: %{"why" => why}}} = run(settings(), context(ctx))
      assert unmarked(why) =~ "Writing refused"
      assert unmarked(why) =~ "Hardest work refused"
    end

    test "a sandbox try writes the step down with its sample and asks no model", ctx do
      assert {:ok, %{outcome: "ok", recorded: true, output: output}} =
               run(settings(), context(ctx, %{sandbox: true}))

      assert %{"recorded" => true, "sample" => true, "winner" => %{"letter" => "A"}} = output
      refute_received {:ai_stand_in, _port, _seen}
    end
  end
end
