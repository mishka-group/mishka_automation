# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CoreProvidersTest do
  @moduledoc """
  The core's model providers hold the provider contract (`MishkaAutomation.Test.AIProviderCase`),
  as an extension's provider is held in its own suite, and a hosted one lists its models from
  `llm_db` with no retired or deprecated one.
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
end
