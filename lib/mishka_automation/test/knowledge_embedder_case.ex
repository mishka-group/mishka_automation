# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeEmbedderCase do
  @moduledoc """
  The contract of an embedder (`MishkaAutomation.Knowledge.Embedder`) as one `use` line in a
  developer's own suite:

      defmodule MyExtension.EmbedderTest do
        use MishkaAutomation.Test.KnowledgeEmbedderCase,
          module: MyExtension.Knowledge.Embedder,
          settings: %{"region" => "eu"},
          model: "small-v2"
      end

  It checks that the embedder names itself, that each model it lists is found again by its id
  with a batch and a token limit, and that three texts (one in Arabic letters, one long) asked
  through `MishkaAutomation.Knowledge.Embedder.embed/6` as a piece and as a question answer three
  vectors of one size (the model's, when it names one), told on the embed span. `model:` is the
  first one `models/1` lists unless named. The embedder's calls must reach no real service: stub
  its HTTP client in the test's setup (`Req.Test`, as the core's `req_llm` embedder is in
  Automation's suite). No database is used.
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)
    settings = Keyword.get(opts, :settings, Macro.escape(%{}))
    model = Keyword.get(opts, :model)

    quote do
      @embedder unquote(module)
      @settings unquote(settings)
      @model unquote(model)

      test "#{inspect(@embedder)} names itself and its models" do
        unquote(__MODULE__).named!(@embedder, @settings)
      end

      test "#{inspect(@embedder)} answers a vector of one size for each text" do
        unquote(__MODULE__).embeds!(@embedder, @settings, @model)
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.Knowledge.Embedder

  @texts [
    "Refunds take fourteen days.",
    "سياسة الاسترداد: أربعة عشر يوماً.",
    String.duplicate("A long paragraph about shipping and delivery. ", 40)
  ]

  @doc false
  def named!(embedder, settings) do
    info = embedder.info()
    assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)
    assert {:ok, kept} = Embedder.settings(embedder, settings)

    context = %{site_id: nil, settings: kept}

    for model <- embedder.models(context) do
      assert {:ok, _found} = Embedder.model(embedder, context, model.id),
             "#{inspect(model.id)} is listed but not found by its id"

      # As the embedder lists them: `Embedder.model/3` raises a limit under 1 to 1.
      assert model.max_batch >= 1 and model.max_tokens >= 1,
             "#{inspect(model.id)} has a batch or a token limit under 1"

      assert sized?(model.dimensions), "#{inspect(model.id)} has a size that is not one"
    end
  end

  defp sized?(nil), do: true
  defp sized?(size), do: is_integer(size) and size > 0

  @doc false
  def embeds!(embedder, settings, model_id) do
    {:ok, kept} = Embedder.settings(embedder, settings)
    context = %{site_id: nil, settings: kept}
    model_id = model_id || hd(embedder.models(context)).id
    {:ok, model} = Embedder.model(embedder, context, model_id)

    space = %{
      site_id: Ecto.UUID.generate(),
      embedder: embedder.info().key,
      model: model.id,
      settings: kept,
      dimensions: model.dimensions
    }

    ref = :telemetry_test.attach_event_handlers(self(), [Embedder.span_event() ++ [:stop]])

    for purpose <- [:document, :query] do
      assert {:ok, %{vectors: vectors, tokens: tokens}} =
               Embedder.embed(embedder, @texts, purpose, space)

      assert length(vectors) == length(@texts) and tokens >= 0
      assert vectors |> MapSet.new(&length/1) |> MapSet.size() == 1

      assert_received {[:mishka_cms, :automation_knowledge, :embed, :stop], ^ref, %{count: 3},
                       %{outcome: :ok, purpose: ^purpose}}
    end

    :telemetry.detach(ref)
  end
end
