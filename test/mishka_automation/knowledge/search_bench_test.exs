# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SearchBenchTest do
  @moduledoc """
  The speed bar of search (#232): on a site of 10,000 pieces, a search answers in under 50 ms,
  read from its own span (`MishkaAutomation.Knowledge.Search.span_event/0`), the median of ten
  after one warm search. Its corpus is drawn by Zipf's law from 3,000 words, as real text is.

  Tagged `:bench`: it runs on CI (`CI` set) and is left out locally unless asked:

      mix test test/mishka_automation/knowledge/search_bench_test.exs --include bench
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.{Knowledge, KnowledgeItem, KnowledgePiece}
  alias MishkaAutomation.Knowledge.{Reader, Search}

  @moduletag :bench
  @moduletag timeout: 300_000

  # A vocabulary of 3,000 made-up words, drawn by Zipf's law (the n-th word about 1/n as often as
  # the first), as the words of real text are: a common word is in many pieces, a rare one in few.
  @syllables ~w(ka lo mi ne su ta ri po ve da lu ze mo fa ni)
  @vocabulary for(a <- @syllables, b <- @syllables, c <- @syllables, do: a <> b <> c)
              |> Enum.take(3000)
  @weights Enum.scan(1..3000, 0.0, fn rank, sum -> sum + 1 / rank end)

  setup :automation_site

  test "a search of a site of 10,000 pieces answers in under 50 ms", %{site: site, admin: admin} do
    {:ok, memory} = Knowledge.site_memory(site.id)

    :rand.seed(:exsss, {1, 2, 3})
    for at <- 1..50, do: note!(memory, title: "Note #{at}", text: zipf(60), actor: admin)
    index!(site)

    items = Ash.read!(KnowledgeItem, tenant: site.id, authorize?: false)

    items
    |> Enum.flat_map(fn item -> for place <- 2..201, do: piece(item, place) end)
    |> Ash.bulk_create(KnowledgePiece, :keep,
      tenant: site.id,
      authorize?: false,
      return_records?: false,
      batch_size: 1000
    )

    assert Ash.count!(KnowledgePiece, tenant: site.id, authorize?: false) >= 10_000
    MishkaAutomation.Repo.query!("ANALYZE mishka_automation_knowledge_pieces")

    {:ok, reader} = Reader.new(admin)
    ref = watch_telemetry([Search.span_event() ++ [:stop]])
    {:ok, _warm} = Knowledge.search(Enum.at(@vocabulary, 500), reader)

    # Questions of two to five words: a common word with rarer ones, as people ask. The hundred
    # most common words stand for the stop words a language's configuration drops, so a
    # question's words come after them.
    questions =
      for at <- 1..10 do
        rarer =
          for _word <- 1..(1 + rem(at, 4)), do: Enum.at(@vocabulary, 100 + :rand.uniform(1400))

        Enum.join([Enum.at(@vocabulary, 30 + at) | rarer], " ")
      end

    times =
      for question <- questions do
        {:ok, _result} = Knowledge.search(question, reader)
        assert_received {_stop, ^ref, %{duration: duration}, _metadata}
        System.convert_time_unit(duration, :native, :microsecond)
      end

    IO.puts("search of 10,000 pieces: #{inspect(Enum.sort(times))} µs")
    # The median of ten under 50 ms: six of them are.
    assert Enum.count(times, &(&1 < 50_000)) >= 6
  end

  defp piece(item, place) do
    text = zipf(60)

    %{
      item_id: item.id,
      memory_id: item.memory_id,
      place: place,
      text: text,
      title: item.title,
      heading_path: [],
      tokens: 78,
      overlap: 0,
      hash: :crypto.hash(:sha256, "#{item.id}#{place}") |> Base.encode16(case: :lower),
      language: "en",
      search_config: "english",
      scope: :site,
      reach: []
    }
  end

  defp zipf(count) do
    total = List.last(@weights)

    Enum.map_join(1..count, " ", fn _at ->
      draw = :rand.uniform() * total
      Enum.at(@vocabulary, Enum.find_index(@weights, &(&1 >= draw)) || 2999)
    end)
  end
end
