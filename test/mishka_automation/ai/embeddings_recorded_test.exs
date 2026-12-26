# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.EmbeddingsRecordedTest do
  @moduledoc """
  Search by meaning on a real model (#236): OpenCode Go's `text-embedding-3-small`, on a row that
  speaks the Anthropic wire and embeds at another address of the same host. Five notes of a small
  shop, five questions asked in other words, and one that nothing answers.

  Every run replays `test/fixtures/ai/opencode_go/embeddings/*.json` through the stand-in provider,
  with no key and no network. A recording run (`MISHKA_AI_RECORD=1`, `MISHKA_AI_TEST_ENV` naming the
  env file outside the repository) asks each once and writes its fixture again, scrubbed, stopped at
  $0.05 and at the first "slow down".
  """
  # The embedder's calls go over TCP to the stand-in here, not to the suite's stub.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge.Embedder.ReqLlm
  alias MishkaAutomation.Test.{AI, AIStandIn}

  @fixtures "test/fixtures/ai/opencode_go/embeddings"
  @address "https://opencode.ai/inference/go/openai/v1"
  @model "text-embedding-3-small"

  @notes [
    returns: {
      "Returns",
      "Any article may be returned within 30 days when it was not worn. The refund is paid within a week."
    },
    delivery: {
      "Delivery times",
      "Orders leave our warehouse on weekdays and reach you in two to four working days."
    },
    hours: {
      "Opening hours",
      "The shop opens at nine and closes at six. On Saturdays it closes at two, on Sundays it stays shut."
    },
    recipe: {
      "Lentil soup",
      "Fry an onion, add red lentils, cumin and stock, then simmer it for 25 minutes."
    },
    leave: {
      "Holiday rule",
      "Staff ask for leave two weeks ahead. At most two people of one team are away at once."
    }
  ]

  @questions [
    returns: "can I send my shoes back?",
    delivery: "when will my parcel be here?",
    hours: "are you there at the weekend?",
    recipe: "what could I cook for dinner tonight?",
    leave: "how early must I tell my boss about a vacation?"
  ]

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :automation_site

  setup do
    stubbed = Application.get_env(:mishka_automation, ReqLlm)
    Application.put_env(:mishka_automation, ReqLlm, [])
    on_exit(fn -> Application.put_env(:mishka_automation, ReqLlm, stubbed) end)
  end

  defp turn(name),
    do: AI.recorded(@address, "OPENCODE_API_KEY", Path.join(@fixtures, "#{name}.json"))

  defp provider!(ctx, stand_in) do
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"

    on_provider!(ctx.site,
      actor: ctx.admin,
      kind: "openai_compatible",
      name: "OpenCode Go",
      wire: :anthropic,
      base_url: stand_in.url <> "/anthropic",
      embeds_url: stand_in.url <> "/v1",
      keys: [key]
    )
  end

  defp first(ctx, question) do
    case search(ctx.admin, question).hits do
      [%{cite: %{note_id: id}} | _more] -> id
      [] -> nil
    end
  end

  test "a question in other words finds its note first by meaning, and none by words", ctx do
    memory = memory!(ctx.site, actor: ctx.admin)

    notes =
      Map.new(@notes, fn {name, {title, text}} ->
        {name, note!(memory, title: title, text: text, actor: ctx.admin).id}
      end)

    index!(ctx.site)

    assert for({name, question} <- @questions, first(ctx, question) == notes[name], do: name) ==
             []

    stand_in = AI.stand_in!([turn("notes")])
    provider = provider!(ctx, stand_in)

    space =
      space!(ctx.site, "req_llm",
        model: @model,
        settings: %{"provider" => provider.slug, "price_in" => 0.02, "context" => 8192}
      )

    embed!(ctx.site)
    assert_received {:ai_stand_in, _port, %{path: "/v1/embeddings", body: %{"input" => sent}}}
    assert length(sent) == length(@notes)

    assert %{embedded: 5, dimensions: 1536, tokens: tokens, cost: cost} =
             Ash.reload!(space, tenant: ctx.site.id, authorize?: false)

    assert tokens in 50..500
    assert_in_delta Decimal.to_float(Decimal.new("#{cost}")), tokens * 0.02 / 1_000_000, 1.0e-6

    for {name, question} <- @questions do
      AI.expect_call(stand_in, turn(name))
      assert {name, first(ctx, question)} == {name, notes[name]}
    end

    AI.expect_call(stand_in, turn("nothing"))
    assert first(ctx, "what is the wifi password?") == nil
  end
end
