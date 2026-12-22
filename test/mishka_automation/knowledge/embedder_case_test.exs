# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EmbedderCaseTest do
  @moduledoc """
  The embedder contract a developer runs (`MishkaAutomation.Test.KnowledgeEmbedderCase`) refuses
  an embedder that lists a limit no call can keep. The ones it passes are in `req_llm_test.exs`
  and `contracts_test.exs`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Test.KnowledgeEmbedderCase

  defmodule NoBatch do
    @moduledoc "An embedder whose model takes no text a call."
    use MishkaAutomation.Knowledge.Embedder,
      key: "test.no_batch",
      label: "No batch",
      summary: "Lists a batch of no texts."

    @impl true
    def models(_context),
      do: [%{id: "none", dimensions: 8, max_batch: 0, max_tokens: 512}]

    @impl true
    def embed(_texts, _ask, _context), do: {:error, "Never asked."}
  end

  test "a listed batch under one text fails the contract, naming the model" do
    assert_raise ExUnit.AssertionError, ~r/"none" has a batch or a token limit under 1/, fn ->
      KnowledgeEmbedderCase.named!(NoBatch, %{})
    end
  end
end
