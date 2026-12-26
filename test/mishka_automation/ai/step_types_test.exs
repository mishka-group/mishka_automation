# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.GenerateContractTest do
  @moduledoc "Generate (`ai.generate`, #259) keeps the step type contract."
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.AI.StepType.Generate,
    output: %{"text" => "Hello", "model" => "m", "usage" => %{"tokens_in" => 1}}
end

defmodule MishkaAutomation.AI.ExtractContractTest do
  @moduledoc "Extract (`ai.extract`, #259) keeps the step type contract."
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.AI.StepType.Extract,
    output: %{"total" => 12, "model" => "m", "usage" => %{"tokens_in" => 1}}
end

defmodule MishkaAutomation.AI.ClassifyContractTest do
  @moduledoc "Classify (`ai.classify`, #259) keeps the step type contract."
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.AI.StepType.Classify,
    output: %{"label" => "refund", "why" => "Money back.", "confidence" => 90, "model" => "m"}
end

defmodule MishkaAutomation.AI.StepTypesTest do
  @moduledoc """
  The one-call AI steps (#259), run by themselves against the stand-in provider
  (`MishkaAutomation.Test.AI`): their settings, their prompt (placeholders filled, the prefix
  byte-equal from run to run), their answers (text, a typed object retried once when it does not
  fit, a label that is an outcome), a refusal, a slow-down that waits on the engine's timer, the
  sandbox's written-down answer, the log line and the card. The engine runs them in
  `test/scenarios/ai_steps_workflow_test.exs`.
  """
  # The step types and the stand-in's provider are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Prompt
  alias MishkaAutomation.AI.StepType.{Agent, Classify, Compare, Extract, Generate}
  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.StepType.Output
  alias MishkaAutomation.Test.{AI, StepTypeCase}

  describe "the settings of an AI step" do
    @caps [
      {Agent, :rounds, 1, 20, [0, -1, 21], "Most rounds must be from 1 to 20."},
      {Agent, :max_tool_calls, 1, 100, [0, -1, 101], "Most tool calls must be from 1 to 100."},
      {Agent, :max_minutes, 1, 120, [0, -1, 121], "Most minutes must be from 1 to 120."},
      {Agent, :timeout_hours, 1, 720, [0, -1, 721], nil},
      {Agent, :max_tokens, 1, 64_000, [0, -1, 64_001], nil},
      {Agent, :max_cost, 0.01, 1000, [0, 0.0, 0.009, -5],
       "Most cost must be 0.01 or more. Leave it empty for no cap."},
      {Compare, :judge_max_tokens, 1, 64_000, [0, -1, 64_001], nil}
    ]

    test "refuse a cap that caps nothing or is past its most, in words that name both ends" do
      for {type, key, least, most, wrong, said} <- @caps do
        for value <- [least, most],
            do: assert(problems(type, %{key => value}) == [], "#{key} #{value}")

        for value <- wrong do
          assert [%{"field" => field, "message" => message}] = problems(type, %{key => value})
          assert field =~ to_string(key)
          message = unmarked(message)
          refute message =~ "you have sent", "#{key} #{value}: #{message}"
          if said, do: assert(message == said), else: assert(message =~ "must be from 1 to")
        end
      end
    end

    test "say what a row of a list needs, whatever of it does not fit" do
      long = String.duplicate("a", 61)

      for label <- [
            %{"key" => "a"},
            %{"key" => long, "means" => "m"},
            %{"key" => "b", "means" => ""}
          ] do
        assert [%{"field" => "labels", "message" => message}] =
                 problems(Classify, %{labels: [%{"key" => "ok", "means" => "Fine"}, label]})

        assert unmarked(message) =~ "Each label needs a key of small letters"
        assert unmarked(message) =~ ~s("What it means" is required too)
      end

      for field <- [%{"name" => long}, %{"name" => "Bad name"}, %{"help" => "h"}] do
        assert [%{"message" => message}] = problems(Extract, %{fields: [field]})
        assert unmarked(message) =~ "Each field needs a name of small letters"
      end
    end

    defp problems(type, settings) do
      base = %{
        Agent => %{},
        Compare => %{"candidates" => [%{"job" => "default"}, %{"job" => "writing"}]},
        Classify => %{},
        Extract => %{}
      }

      settings = Map.new(settings, fn {key, value} -> {to_string(key), value} end)

      MishkaAutomation.Resources.Changes.Draft.problems(%{
        "meta" => %{"name" => "Desk"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [
          %{
            "id" => "ask",
            "group" => "g",
            "type" => Plugins.values(type).key,
            "name" => "Ask",
            "settings" => base[type] |> Map.put("prompt", "x") |> Map.merge(settings)
          }
        ]
      })
      |> Enum.reject(& &1["warning"])
    end
  end

  defmodule Invoice do
    @moduledoc false
    use GuardedStruct

    guardedstruct do
      field :number, String.t(), enforce: true, derives: "validate(string)"
      field :paid, boolean(), enforce: true, derives: "validate(boolean)"
    end
  end

  defmodule Priced do
    @moduledoc false
    use GuardedStruct

    guardedstruct do
      field :number, String.t(), enforce: true, derives: "validate(string)"
      field :model, String.t(), derives: "validate(string)"
      field :usage, String.t(), derives: "validate(string)"
    end
  end

  defmodule OffersShapes do
    @moduledoc false
    @shapes [Invoice, Priced, Enum]
    def call(data), do: {:reply, Map.update(data, :shapes, @shapes, &(&1 ++ @shapes))}
  end

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, fallback: false)
    %{stand_in: stand_in, follow: AI.follow_calls()}
  end

  defp context(ctx, extra \\ %{}),
    do:
      [site_id: ctx.site.id, actor: ctx.admin, step_id: "ask"]
      |> StepTypeCase.context()
      |> Map.merge(extra)

  defp built!(module, settings) do
    {:ok, built} = Plugins.values(module).settings.builder(settings)
    built
  end

  defp run(module, settings, data, context),
    do: module.run(%{settings: built!(module, settings), input: data}, context)

  @labels [
    %{"key" => "refund", "means" => "The customer wants their money back."},
    %{"key" => "question", "means" => "The customer asks something."}
  ]

  describe "the step types" do
    test "arrive on automation:step_types from the AI folder, on the AI shelf" do
      for {key, module} <- [
            {"ai.generate", Generate},
            {"ai.extract", Extract},
            {"ai.classify", Classify}
          ] do
        assert {:ok, ^module} = Plugins.fetch(:step_types, key)

        assert %{kind: :ai, effect: :none, repeat: :keyed, memory: false, family: "ai"} =
                 Plugins.values(module)

        assert StepType.repeat(%{"type" => key}) == :keyed
        assert MishkaAutomation.Engine.Piece.durable?(%{"type" => key})
      end
    end

    test "settings: a prompt is needed; effort, the output cap and the labels are checked" do
      assert {:ok, %{job: "default", max_tokens: 1024, effort: "low"}} =
               Generate.Settings.builder(%{"prompt" => " Write. ", "effort" => "LOW"})

      assert {:error, _} = Generate.Settings.builder(%{"prompt" => ""})
      assert {:error, _} = Generate.Settings.builder(%{"prompt" => "x", "effort" => "huge"})
      assert {:error, _} = Generate.Settings.builder(%{"prompt" => "x", "max_tokens" => 0})
      assert {:error, _} = Generate.Settings.builder(%{"prompt" => "x", "model_id" => "nope"})

      assert {:error, _} = Classify.check_settings(built!(Classify, %{"prompt" => "x"}))

      assert {:error, _} =
               Classify.check_settings(
                 built!(Classify, %{"prompt" => "x", "labels" => [hd(@labels), hd(@labels)]})
               )

      assert {:error, _} =
               Classify.check_settings(
                 built!(Classify, %{
                   "prompt" => "x",
                   "labels" => [hd(@labels), %{"key" => "unsure", "means" => "?"}]
                 })
               )

      assert :ok =
               Classify.check_settings(built!(Classify, %{"prompt" => "x", "labels" => @labels}))
    end

    test "extract: fields or a shape, unique names, none its output keeps, a shape Jido can read" do
      :ok = plug_in(:step_types, OffersShapes)
      fields = [%{"name" => "total", "kind" => "number"}]

      assert :ok = Extract.check_settings(built!(Extract, %{"prompt" => "x", "fields" => fields}))
      assert {:error, _} = Extract.check_settings(built!(Extract, %{"prompt" => "x"}))

      assert {:error, _} =
               Extract.check_settings(
                 built!(Extract, %{"prompt" => "x", "fields" => fields ++ fields})
               )

      assert {:error, _} =
               Extract.check_settings(
                 built!(Extract, %{"prompt" => "x", "fields" => [%{"name" => "model"}]})
               )

      shape = inspect(Invoice)
      assert :ok = Extract.check_settings(built!(Extract, %{"prompt" => "x", "shape" => shape}))

      assert {:error, unknown} =
               Extract.check_settings(
                 built!(Extract, %{"prompt" => "x", "shape" => "No.Such.Module.Here"})
               )

      assert unknown =~ "No.Such.Module.Here"

      assert {:error, _not_a_shape} =
               Extract.check_settings(built!(Extract, %{"prompt" => "x", "shape" => "Enum"}))

      assert {:error, taken} =
               Extract.check_settings(
                 built!(Extract, %{"prompt" => "x", "shape" => inspect(Priced)})
               )

      assert taken =~ "model" and taken =~ "usage"
      refute taken =~ "number"
    end

    test "extract: a shape no plugin offers is not found, even when its module is loaded" do
      settings = built!(Extract, %{"prompt" => "x", "shape" => inspect(Invoice)})

      assert {:error, said} = Extract.check_settings(settings)
      assert said =~ "No installed extension offers"
      assert Extract.schema(settings) == :error
      refute Invoice in Extract.shapes()
      assert Output.entries(Extract, settings) == nil
      assert Output.missing(Extract, settings, ["anything", "in", "it"]) == nil
    end

    test "extract: the values of a shape are those a later step may read" do
      :ok = plug_in(:step_types, OffersShapes)
      settings = %{"prompt" => "x", "shape" => inspect(Invoice)}

      kinds = Map.new(Output.entries(Extract, settings), &{&1.name, &1.kind})
      assert %{"number" => "text", "paid" => "true | false", "model" => "text"} = kinds
      assert Output.missing(Extract, settings, ["paid"]) == nil
      assert Output.missing(Extract, settings, ["payed"]) == "payed"
    end

    test "a label list becomes the step's outcomes, stored or built" do
      settings = built!(Classify, %{"prompt" => "x", "labels" => @labels})
      assert Classify.outcomes_of(settings) == ["refund", "question", "unsure", "refused"]

      assert StepType.outcomes(Classify, %{"labels" => @labels, "unsure" => false}) ==
               ["refund", "question", "refused"]

      assert StepType.outcomes(Generate, nil) == ["ok", "refused"]
    end
  end

  describe "the prompt" do
    test "placeholders are filled in the message, and the system prompt names no value of the run",
         ctx do
      settings = %{
        "prompt" => "Reply to order {{input.order}}: {{input.message}}",
        "instructions" => "You write short, kind replies.",
        "max_tokens" => 64
      }

      for {order, text} <- [{7, "Where is my parcel?"}, {8, "Thanks!"}] do
        AI.expect_call(ctx.stand_in, {:text, "On its way."})
        data = %{"input" => %{"order" => order, "message" => text}}
        assert {:ok, %{outcome: "ok"}} = run(Generate, settings, data, context(ctx))
      end

      first = AI.assert_asked(ctx.stand_in).body
      second = AI.assert_asked(ctx.stand_in).body

      assert [%{"role" => "user", "content" => "Reply to order 7: Where is my parcel?"}] =
               first["messages"]

      assert [%{"content" => "Reply to order 8: Thanks!"}] = second["messages"]
      assert first["system"] == second["system"]
      assert first["max_tokens"] == 64
    end

    test "the stable prefix: task, instructions, then nothing of the run" do
      settings =
        built!(Classify, %{
          "prompt" => "{{input.text}}",
          "labels" => @labels,
          "instructions" => "Be strict."
        })

      system = Classify.system(settings)

      assert system =~ "- refund: The customer wants their money back."
      assert String.ends_with?(system, "Be strict.")

      assert Prompt.messages(settings, %{"input" => %{"text" => "a"}}) !=
               Prompt.messages(settings, %{"input" => %{"text" => "b"}})

      refute system =~ "\u2068"
    end
  end

  describe "an answer" do
    test "generate hands on its text, model, usage and card, and logs a line with the cost",
         ctx do
      AI.expect_call(ctx.stand_in, {:text, "Thank you for writing.", usage: %{in: 40, out: 6}})

      assert {:ok, %{outcome: "ok", output: output, log: [line]}} =
               run(Generate, %{"prompt" => "Say thanks."}, %{}, context(ctx))

      assert %{
               "text" => "Thank you for writing.",
               "model" => "stand-in-small",
               "fell_back" => nil,
               "usage" => %{"tokens_in" => 40, "tokens_out" => 6}
             } = output

      assert %{"chips" => ["stand-in-small"], "look" => %{"text" => "Thank you for writing."}} =
               output["card"]

      assert line.level == "info"
      assert line.message =~ "stand-in-small"
      assert line.message =~ "40"
      AI.assert_called(ctx.follow, site_id: ctx.site.id, outcome: :answered, job: "default")
    end

    test "classify picks a label, which is the outcome, sends the labels as the only answers",
         ctx do
      AI.expect_call(
        ctx.stand_in,
        {:object, %{"label" => "refund", "why" => "They ask for money back.", "confidence" => 91}}
      )

      settings = %{"prompt" => "{{input.text}}", "labels" => @labels}

      assert {:ok, %{outcome: "refund", output: output}} =
               run(Classify, settings, %{"input" => %{"text" => "Refund me."}}, context(ctx))

      assert %{"label" => "refund", "confidence" => 91, "why" => "They ask for money back."} =
               output

      assert ["refund", _sure, "stand-in-small"] = output["card"]["chips"]

      %{body: body} = AI.assert_asked(ctx.stand_in)
      schema = body["output_config"]["format"]["schema"]
      assert schema["properties"]["label"]["enum"] == ["refund", "question", "unsure"]
      # Anthropic's output format refuses minimum and maximum on an integer (a recorded 400)
      assert schema["properties"]["confidence"] == %{"type" => "integer"}
      refute Map.has_key?(body, "tool_choice")
    end

    test "an answer that does not fit is asked once more with what was wrong", ctx do
      AI.expect_call(
        ctx.stand_in,
        {:object, %{"label" => "question", "why" => "?", "confidence" => 500}}
      )

      AI.expect_call(
        ctx.stand_in,
        {:object, %{"label" => "question", "why" => "They ask.", "confidence" => 70}}
      )

      settings = %{"prompt" => "Is it open on Sunday?", "labels" => @labels}

      assert {:ok, %{outcome: "question", output: output, log: [_first, _second]}} =
               run(Classify, settings, %{}, context(ctx))

      assert output["usage"]["tokens_in"] == 24
      _first = AI.assert_asked(ctx.stand_in)
      %{body: %{"messages" => messages}} = AI.assert_asked(ctx.stand_in)
      assert [_user, %{"role" => "assistant"}, %{"role" => "user", "content" => said}] = messages
      assert inspect(said) =~ "confidence must be from 0 to 100"
    end

    test "classify: a second answer that does not fit is unsure, or fails when unsure is not allowed",
         ctx do
      wrong = {:object, %{"label" => "angry", "why" => "?", "confidence" => 5}}
      for _ <- 1..4, do: AI.expect_call(ctx.stand_in, wrong)

      assert {:ok, %{outcome: "unsure", output: %{"label" => "unsure"}}} =
               run(Classify, %{"prompt" => "x", "labels" => @labels}, %{}, context(ctx))

      assert {:error, said} =
               run(
                 Classify,
                 %{"prompt" => "x", "labels" => @labels, "unsure" => false},
                 %{},
                 context(ctx)
               )

      assert said =~ "did not fit twice"
    end

    test "extract reads its fields, checked by kind; a second wrong answer takes invalid", ctx do
      fields = [
        %{"name" => "total", "kind" => "number", "help" => "The sum to pay."},
        %{"name" => "customer", "kind" => "text", "needed" => false}
      ]

      AI.expect_call(ctx.stand_in, {:object, %{"total" => 42.5}})

      assert {:ok, %{outcome: "ok", output: %{"total" => 42.5} = output}} =
               run(Extract, %{"prompt" => "Pay 42.50", "fields" => fields}, %{}, context(ctx))

      refute Map.has_key?(output, "customer")
      %{body: body} = AI.assert_asked(ctx.stand_in)

      assert %{
               "required" => ["total"],
               "properties" => %{"total" => %{"description" => "The sum to pay."}}
             } =
               body["output_config"]["format"]["schema"]

      AI.expect_call(ctx.stand_in, {:object, %{"total" => "a lot"}})
      AI.expect_call(ctx.stand_in, {:object, %{"customer" => "Ann"}})

      assert {:ok, %{outcome: "invalid", output: %{"errors" => errors, "answer" => answer}}} =
               run(Extract, %{"prompt" => "Pay", "fields" => fields}, %{}, context(ctx))

      assert ["total is needed."] = errors
      assert answer == %{"customer" => "Ann"}
      _first = AI.assert_asked(ctx.stand_in)

      %{body: %{"messages" => [_user, _answer, %{"content" => said}]}} =
        AI.assert_asked(ctx.stand_in)

      assert inspect(said) =~ "total must be a number."
    end

    test "extract holds a text to its most letters, and a needed text to hold some", ctx do
      fields = [%{"name" => "title", "help" => "One line.", "most" => 5}]
      settings = %{"prompt" => "x", "fields" => fields}
      AI.expect_call(ctx.stand_in, {:object, %{"title" => "Too long"}})
      AI.expect_call(ctx.stand_in, {:object, %{"title" => "Short"}})

      assert {:ok, %{outcome: "ok", output: %{"title" => "Short"}}} =
               run(Extract, settings, %{}, context(ctx))

      %{body: body} = AI.assert_asked(ctx.stand_in)

      assert body["output_config"]["format"]["schema"]["properties"]["title"] ==
               %{"type" => "string", "description" => "One line. At most 5 letters."}

      %{body: %{"messages" => [_user, _answer, %{"content" => said}]}} =
        AI.assert_asked(ctx.stand_in)

      assert unmarked(said) =~ "title must be at most 5 letters."

      for _try <- 1..2, do: AI.expect_call(ctx.stand_in, {:object, %{"title" => " \n"}})

      assert {:ok, %{outcome: "invalid", output: %{"errors" => ["title is needed."]}}} =
               run(Extract, settings, %{}, context(ctx))
    end

    test "extract holds a text to the only answers it may be, and tells the model them", ctx do
      fields = [%{"name" => "urgency", "choices" => "low, normal,high,"}]
      settings = %{"prompt" => "x", "fields" => fields}
      AI.expect_call(ctx.stand_in, {:object, %{"urgency" => "Highest"}})
      AI.expect_call(ctx.stand_in, {:object, %{"urgency" => "high"}})

      assert {:ok, %{outcome: "ok", output: %{"urgency" => "high"}}} =
               run(Extract, settings, %{}, context(ctx))

      %{body: body} = AI.assert_asked(ctx.stand_in)

      assert body["output_config"]["format"]["schema"]["properties"]["urgency"]["enum"] ==
               ["low", "normal", "high"]

      %{body: %{"messages" => [_user, _answer, %{"content" => said}]}} =
        AI.assert_asked(ctx.stand_in)

      assert unmarked(said) =~ "urgency must be one of: low, normal, high."
    end

    test "extract, sent back with a note its prompt reads: any field said, changed or left out counts",
         ctx do
      fields = [%{"name" => "title"}, %{"name" => "tag", "needed" => false}]
      settings = %{"prompt" => "Change: {{steps.look.output.note}}", "fields" => fields}

      data = %{
        "steps" => %{
          "look" => %{"outcome" => "changes", "output" => %{"note" => "Take the tag off."}},
          "ask" => %{"output" => %{"title" => "Mugs", "tag" => "new", "model" => "m"}}
        }
      }

      AI.expect_call(ctx.stand_in, {:object, %{"title" => "Mugs"}})

      assert {:ok, %{output: %{"card" => %{"chips" => [_model]}}}} =
               run(Extract, settings, data, context(ctx))

      for _ask <- 1..2,
          do: AI.expect_call(ctx.stand_in, {:object, %{"title" => "Mugs ", "tag" => "new"}})

      assert {:ok, %{outcome: "ok", log: [_first, _second], output: output}} =
               run(Extract, settings, data, context(ctx))

      assert [said, _model] = output["card"]["chips"]
      assert unmarked(said) == "The model changed nothing after your note."
      assert output["title"] == "Mugs "

      AI.expect_call(ctx.stand_in, {:object, %{"title" => "Mugs", "tag" => "new"}})
      answered = put_in(data["steps"]["look"]["outcome"], "approved")
      assert {:ok, %{log: [_only]}} = run(Extract, settings, answered, context(ctx))
    end

    test "extract with an extension's shape builds its guarded_struct", ctx do
      :ok = plug_in(:step_types, OffersShapes)
      AI.expect_call(ctx.stand_in, {:object, %{"number" => "INV-7", "paid" => false}})
      settings = %{"prompt" => "Invoice INV-7, not paid.", "shape" => inspect(Invoice)}

      assert {:ok, %{outcome: "ok", output: %{"number" => "INV-7", "paid" => false}}} =
               run(Extract, settings, %{}, context(ctx))
    end
  end

  describe "a refusal and a slow-down" do
    test "a refusal takes refused, with its sentence", ctx do
      AI.expect_call(ctx.stand_in, :refusal)

      assert {:ok, %{outcome: "refused", output: %{"refused" => true, "why" => why}, log: [line]}} =
               run(Generate, %{"prompt" => "x"}, %{}, context(ctx))

      assert why =~ "refused"
      assert line.level == "warn"
    end

    test "a slow-down waits on the engine's timer, and a second one ends the try", ctx do
      AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
      now = ~U[2026-12-21 10:00:00Z]

      assert {:ok, %{wait: %{until: until}}} =
               run(Generate, %{"prompt" => "x"}, %{}, context(ctx, %{now: now}))

      assert DateTime.diff(until, now) > 0

      AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})

      assert {:error, said} =
               run(Generate, %{"prompt" => "x"}, %{}, context(ctx, %{resume: %{}}))

      assert said =~ "again"
    end

    test "a slow-down on the second call keeps the first answer, which the provider billed",
         ctx do
      AI.expect_call(
        ctx.stand_in,
        {:object, %{"label" => "angry", "why" => "?", "confidence" => 5}}
      )

      AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})

      assert {:ok, %{wait: %{until: %DateTime{}}, kept: %{answers: [first]}}} =
               run(Classify, %{"prompt" => "x", "labels" => @labels}, %{}, context(ctx))

      assert %MishkaAutomation.AI.Call.Answer{object: object} = first
      assert MishkaAutomation.Shapes.to_data(object)["label"] == "angry"

      AI.expect_call(ctx.stand_in, {:object, %{"total" => "a lot"}})
      AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
      fields = [%{"name" => "total", "kind" => "number"}]

      assert {:ok, %{wait: %{until: %DateTime{}}, kept: %{answers: [_first]}}} =
               run(Extract, %{"prompt" => "x", "fields" => fields}, %{}, context(ctx))
    end
  end

  describe "the sandbox" do
    test "writes the step down with its sample and calls no model, unless Run it for real", ctx do
      settings = %{"prompt" => "{{input.text}}", "labels" => @labels}
      sandbox = context(ctx, %{sandbox: true})

      assert {:ok, %{outcome: "refund", recorded: true, output: output}} =
               run(Classify, settings, %{"input" => %{"text" => "Hi"}}, sandbox)

      assert %{"recorded" => true, "sample" => true, "label" => "refund"} = output
      assert output["would"]["prompt"] == "Hi"
      assert output["would"]["system"] =~ "- question:"
      refute_received {:ai_stand_in, _port, _seen}

      AI.expect_call(ctx.stand_in, {:text, "Real."})

      assert {:ok, %{outcome: "ok", output: %{"text" => "Real."}}} =
               run(
                 Generate,
                 %{"prompt" => "x"},
                 %{},
                 Map.put(sandbox, :stand_in, %{"mode" => "run"})
               )

      assert [_warning] = Generate.sandbox_warnings(nil, %{sandbox: "run"})
    end
  end
end
