# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.EmbeddingsRecordedTest do
  @moduledoc """
  Search by meaning on two real models (#236), on a row of OpenCode Go that speaks the Anthropic wire
  and embeds at another address of the same host: `text-embedding-3-small`, whose similarities start
  low, and `qwen3-embedding-8b`, whose start high, so that a note on another topic passes a floor that
  does not know the model. Five notes of a small shop, five questions asked in other words, and one
  that nothing answers; then three notes and two such questions in German and in Arabic, since the
  everyday sentences a small space is measured against are English
  (`MishkaAutomation.Knowledge.Spaces.sentences/0`).

  A recorded answer holds the vectors of the notes by their place, and notes indexed together may be taken
  in any order, so each note is indexed before the next is written.

  Every run replays `test/fixtures/ai/opencode_go/embeddings/<model>/*.json` through the stand-in provider,
  with no key and no network. A recording run (`MISHKA_AI_RECORD=1`, `MISHKA_AI_TEST_ENV` naming the
  env file outside the repository) asks once for each fixture that is not there and writes it, scrubbed,
  stopped at $0.05, and judges nothing: with `--max-failures 1` it ends at the first refusal. Delete a
  fixture to have it asked again.
  """
  # The embedder's calls go over TCP to the stand-in here, not to the suite's stub.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge.Embedder.ReqLlm
  alias MishkaAutomation.Test.{AI, AIStandIn}

  @fixtures "test/fixtures/ai/opencode_go/embeddings"
  @address "https://opencode.ai/inference/go/openai/v1"

  @sets %{
    "en" => %{
      notes: [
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
      ],
      questions: [
        returns: "can I send my shoes back?",
        delivery: "when will my parcel be here?",
        hours: "are you there at the weekend?",
        recipe: "what could I cook for dinner tonight?",
        leave: "how early must I tell my boss about a vacation?"
      ],
      nothing: "what is the wifi password?"
    },
    "de" => %{
      notes: [
        returns: {
          "Rückgabe",
          "Ungetragene Ware nehmen wir 30 Tage lang zurück. Geld gibt es innerhalb einer Woche wieder."
        },
        delivery: {
          "Lieferzeit",
          "Bestellungen verlassen unser Lager an Werktagen und sind in zwei bis vier Tagen bei Ihnen."
        },
        recipe: {
          "Linsensuppe",
          "Eine Zwiebel anbraten, rote Linsen, Kreuzkümmel und Brühe dazugeben und 25 Minuten köcheln lassen."
        }
      ],
      questions: [returns: "kann ich meine Schuhe umtauschen?"],
      nothing: "wie heißt das WLAN-Passwort?"
    },
    "ar" => %{
      notes: [
        returns: {
          "الإرجاع",
          "يمكن إرجاع أي قطعة لم تُلبس خلال ثلاثين يومًا، ويُدفع المبلغ خلال أسبوع."
        },
        delivery: {
          "مدة التوصيل",
          "تغادر الطلبات مستودعنا في أيام العمل وتصل إليكم في يومين إلى أربعة أيام."
        },
        recipe: {
          "شوربة العدس",
          "يُقلى البصل ثم يضاف العدس الأحمر والكمون والمرق، ويترك على نار هادئة 25 دقيقة."
        }
      ],
      questions: [returns: "هل أستطيع أن أعيد حذائي؟"],
      nothing: "ما هي كلمة مرور الواي فاي؟"
    }
  }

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

  # What a small space is measured against is the same in every language.
  defp turn(%{model: model, language: language}, name) do
    dir = if name == "plain", do: "", else: language
    fixture = Path.join([@fixtures, model, dir, "#{name}.json"])

    case File.exists?(fixture) do
      true -> {:recorded, fixture}
      false -> AI.recorded(@address, "OPENCODE_API_KEY", fixture)
    end
  end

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

  defp found(ctx, question),
    do: ctx.admin |> search(question) |> Map.fetch!(:hits) |> Enum.map(& &1.cite.note_id)

  # A search the provider did not answer goes on by words, so this ends a recording at its first refusal.
  defp by_meaning(ctx, question) do
    found = search(ctx.admin, question)
    assert {found.mode, found.said} == {:hybrid, nil}
    Enum.map(found.hits, & &1.cite.note_id)
  end

  # `below` are the questions whose note this model finds under another one: the holiday rule is closer to
  # a weekend for it than the opening hours are.
  for {model, size, below, settings} <- [
        {"text-embedding-3-small", 1536, [], %{"price_in" => 0.02, "context" => 8192}},
        {"qwen3-embedding-8b", 1024, [:hours],
         %{"price_in" => 0.01, "context" => 8192, "dimensions" => 1024}}
      ],
      language <- ["en", "de", "ar"] do
    @tag model: model, size: size, below: below, settings: settings, language: language
    test "#{model}, #{language}: a question in other words finds its note, one nothing answers none",
         ctx do
      %{notes: notes, questions: questions, nothing: nothing} = @sets[ctx.language]
      ids = written!(ctx, notes)
      assert Enum.flat_map(questions, fn {_name, asked} -> found(ctx, asked) end) == []

      stand_in = AI.stand_in!([turn(ctx, "notes")])
      space = on_model!(ctx, stand_in)
      embed!(ctx.site)
      assert %{embedded: embedded} = Ash.reload!(space, tenant: ctx.site.id, authorize?: false)
      assert embedded == length(notes)

      # The first question is followed by what a small space is measured against.
      answers =
        for {{name, asked}, at} <- Enum.with_index(questions ++ [nothing: nothing]) do
          AI.expect_call(stand_in, turn(ctx, name))
          if at == 0, do: AI.expect_call(stand_in, turn(ctx, "plain"))
          {name, by_meaning(ctx, asked)}
        end

      if not AI.recording?(), do: judged(ctx, space, ids, answers)
    end
  end

  defp written!(ctx, notes) do
    memory = memory!(ctx.site, actor: ctx.admin)

    Map.new(notes, fn {name, {title, text}} ->
      note = note!(memory, title: title, text: text, actor: ctx.admin)
      index!(ctx.site)
      {name, note.id}
    end)
  end

  defp on_model!(ctx, stand_in) do
    provider = provider!(ctx, stand_in)
    settings = Map.put(ctx.settings, "provider", provider.slug)
    space!(ctx.site, "req_llm", model: ctx.model, settings: settings)
  end

  defp judged(%{size: size} = ctx, space, ids, answers) do
    assert_received {:ai_stand_in, _port, %{path: "/v1/embeddings", body: %{"input" => sent}}}
    assert length(sent) == map_size(ids)

    assert %{dimensions: ^size, tokens: tokens, cost: cost} =
             Ash.reload!(space, tenant: ctx.site.id, authorize?: false)

    assert tokens in 50..500

    assert_in_delta Decimal.to_float(Decimal.new("#{cost}")),
                    tokens * ctx.settings["price_in"] / 1_000_000,
                    1.0e-6

    {nothing, answers} = Keyword.pop!(answers, :nothing)
    assert for({name, found} <- answers, ids[name] not in found, do: name) == []
    assert for({name, [top | _]} <- answers, top != ids[name], do: name) -- ctx.below == []
    assert nothing == []
  end
end
