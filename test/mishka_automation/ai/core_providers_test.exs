# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CoreProvidersTest do
  @moduledoc """
  The core's model providers hold the provider contract (`MishkaAutomation.Test.AIProviderCase`),
  as an extension's provider is held in its own suite, and a hosted one lists its models from
  `llm_db` with no retired or deprecated one. A model added by hand thinks when `llm_db` says
  so at the provider of the row's address, and gets room for its thinking on the OpenAI wire.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Provider

  defmodule Anthropic do
    @moduledoc false
    use MishkaAutomation.Test.AIProviderCase, module: MishkaAutomation.AI.Provider.Anthropic
  end

  defmodule OpenAi do
    @moduledoc false
    use MishkaAutomation.Test.AIProviderCase, module: MishkaAutomation.AI.Provider.OpenAi
  end

  defmodule Google do
    @moduledoc false
    use MishkaAutomation.Test.AIProviderCase, module: MishkaAutomation.AI.Provider.Google
  end

  defmodule Local do
    @moduledoc false
    use MishkaAutomation.Test.AIProviderCase,
      module: MishkaAutomation.AI.Provider.Local,
      provider: %{base_url: "http://localhost:11434/v1"}
  end

  defmodule Compatible do
    @moduledoc false
    use MishkaAutomation.Test.AIProviderCase,
      module: MishkaAutomation.AI.Provider.OpenAiCompatible,
      provider: %{base_url: "https://gateway.example/v1"}
  end

  test "a hosted provider lists today's models, and a model it does not know still gets a wire" do
    models = Provider.Anthropic.models(%{})
    assert Enum.any?(models, &(&1.id == "claude-opus-5-5"))
    assert Enum.all?(models, &is_map(&1.abilities))

    assert Provider.Anthropic.spec(%{}, "claude-opus-5-5") == "anthropic:claude-opus-5-5"

    assert %{provider: :anthropic, extra: %{wire: %{protocol: "anthropic_messages"}}} =
             Provider.Anthropic.spec(%{}, "a-model-of-tomorrow")

    assert %{provider: :openai, extra: %{wire: %{protocol: "openai_chat"}}} =
             Provider.OpenAiCompatible.spec(%{wire: :openai_chat}, "deepseek-v4.1-flash")

    assert %{provider: :anthropic} =
             Provider.OpenAiCompatible.spec(%{wire: :anthropic}, "deepseek-v4.1-flash")
  end

  test "a model added by hand thinks when llm_db says so at the provider of the row's address" do
    compatible = Provider.OpenAiCompatible
    openai = %{wire: :openai_chat, base_url: "https://opencode.ai/inference/go/openai/v1/"}
    anthropic = %{wire: :anthropic, base_url: "https://opencode.ai/inference/go/anthropic"}

    assert %{thinking: true, tools: false} =
             Provider.model_abilities(compatible, openai, "deepseek-v4.1-flash")

    assert Provider.model_abilities(compatible, anthropic, "deepseek-v4.1-flash").thinking
    refute Provider.model_abilities(compatible, openai, "a-model-of-tomorrow").thinking

    refute Provider.model_abilities(
             compatible,
             %{openai | base_url: "https://gateway.example/v1"},
             "deepseek-v4.1-flash"
           ).thinking

    assert Provider.model_abilities(
             Provider.Anthropic,
             %{wire: :anthropic, base_url: nil},
             "claude-opus-5-5"
           ).thinking
  end

  test "a model that thinks on the OpenAI chat wire gets room for its thinking above the answer" do
    assert Provider.most_tokens(64, %{thinking: true}, :low, :openai_chat) == 64 + 1024
    assert Provider.most_tokens(64, %{thinking: true}, nil, :openai_chat) == 64 + 8192
    assert Provider.most_tokens(64, %{thinking: false}, :low, :openai_chat) == 64
    assert Provider.most_tokens(nil, %{thinking: true}, :low, :openai_chat) == nil
  end

  test "a model that thinks with a budget on the Messages wire gets max_tokens above it" do
    go = %{wire: :anthropic, base_url: "https://opencode.ai/inference/go/anthropic"}
    own = %{wire: :anthropic, base_url: nil}
    budgeted = Provider.model_abilities(Provider.OpenAiCompatible, go, "deepseek-v4.1-flash")
    adaptive = Provider.model_abilities(Provider.Anthropic, own, "claude-opus-5-5")

    assert %{thinking: true, thinking_budget: true} = budgeted
    assert %{thinking: true, thinking_budget: false} = adaptive

    for {effort, most} <- [low: 1225, medium: 2249, high: 4297] do
      assert Provider.most_tokens(64, budgeted, effort, :anthropic) == most
      assert Provider.most_tokens(most, budgeted, effort, :anthropic) == most
    end

    assert Provider.most_tokens(64, adaptive, :high, :anthropic) == 64
    assert Provider.most_tokens(64, budgeted, nil, :anthropic) == 64
    assert Provider.most_tokens(nil, budgeted, :low, :anthropic) == nil
  end

  test "the models Anthropic may ask itself when one refuses" do
    assert Provider.server_fallback(Provider.Anthropic, "claude-opus-5-5") ==
             ["claude-opus-5", "claude-opus-4-8"]

    assert Provider.server_fallback(Provider.Anthropic, "claude-haiku-5-5") == []
    assert Provider.server_fallback(Provider.OpenAiCompatible, "claude-opus-5-5") == []

    for id <- Provider.server_fallback(Provider.Anthropic, "claude-fable-5-2"),
        do: assert({:ok, %{cost: %{output: _price}}} = LLMDB.model(:anthropic, id))
  end
end
