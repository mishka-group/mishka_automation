# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.RankingTest do
  @moduledoc """
  How a hybrid search ranks (`MishkaAutomation.Knowledge.Search`), on real notes with the stub
  embedder's crafted vectors (`MishkaAutomation.Test.KnowledgeStubEmbedder`): the owner's
  questions of #236, where an article that held one common word of the question came first. A
  hit only meaning found is all meaning's (100/0); a piece that holds only a common word of a
  long question is not ranked above the note that answers it; a piece barely closer than an
  average one is not a hit (the meaning arm's floor); the score says how well a hit answers,
  not its place; and a question that names something exactly trusts its words.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.{Question, Reader}

  setup :automation_site

  setup %{site: site} = ctx do
    {:ok, memory} = Knowledge.site_memory(site.id)

    stub_embedder(site, [
      ["refund", "money back", "repaid"],
      ["support", "talk to a human", "chat"],
      ["cli", "command line"]
    ])

    note!(memory,
      title: "Refund policy",
      text: "A refund is repaid within fourteen days of the request.",
      actor: ctx.admin
    )

    note!(memory,
      title: "Support hours",
      text: "Support answers chat from nine to six on weekdays.",
      actor: ctx.admin
    )

    note!(memory,
      title: "Get started with the CLI",
      text:
        Enum.map_join(1..6, "\n\n", fn n ->
          "## Step #{n}\n\nRun the command line tool and get its version, then get the next step."
        end),
      actor: ctx.admin
    )

    note!(memory,
      title: "Office plants",
      text: "Water the ferns on Fridays.",
      actor: ctx.admin
    )

    index!(site)
    embed!(site)
    {:ok, reader} = Reader.new(ctx.admin)
    %{reader: reader}
  end

  defp titles(%{hits: hits}), do: Enum.map(hits, & &1.title)

  test "a hit only meaning found is 100/0 meaning, at a score near one", %{reader: reader} do
    assert {:ok, %{mode: :hybrid, hits: [hit | _rest]}} =
             Knowledge.search("when can I talk to a human", reader)

    assert hit.title == "Support hours"
    assert hit.share == %{meaning: 1.0, words: +0.0}
    assert hit.score >= 0.9
  end

  test "a piece holding one common word of the question is not ranked above the answer",
       %{reader: reader} do
    # "get" is in the CLI article's title and text, so the words arm finds it first; no word of
    # the question is in the refund note, which meaning finds.
    assert {:ok, %{hits: [first | rest]} = result} =
             Knowledge.search("how long do I have to get my money back", reader)

    assert first.title == "Refund policy"
    assert first.share.meaning == 1.0

    case Enum.find(rest, &(&1.title == "Get started with the CLI")) do
      nil -> :ok
      article -> assert article.score < first.score and article.score <= 0.5
    end

    refute "Office plants" in titles(result)
  end

  test "a piece barely closer than an average one is not a hit", %{reader: reader} do
    # Every note is some distance from any question: the plants note shares no concept and no
    # word with it, so it is under the floor and not answered at all.
    assert {:ok, result} = Knowledge.search("money back", reader)
    assert "Refund policy" in titles(result)
    refute "Office plants" in titles(result)
    refute "Support hours" in titles(result)
  end

  test "the score is how well a hit answers: half the words, at words' weight of half, is a quarter",
       %{reader: reader} do
    # "chat" is the support note's concept, so meaning finds it and not the plants note; "ferns"
    # is one of the plants note's words.
    assert {:ok, %{hits: hits}} = Knowledge.search("ferns chat", reader)
    assert %{share: %{words: 1.0}, score: 0.25} = Enum.find(hits, &(&1.title == "Office plants"))
    assert %{score: support} = Enum.find(hits, &(&1.title == "Support hours"))
    assert support > 0.5
  end

  test "a question naming something exactly trusts its words" do
    assert Question.new("refund-rules").exact?
    assert Question.new(~s("fourteen days")).exact?
    assert Question.new("order k241").exact?
    refute Question.new("when can I talk to a human for help").exact?
  end
end
