# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideNotes.ArticlesContractTest do
  @moduledoc """
  The linked source of `OutsideNotes` against its contract, with the test kit alone: a draft is
  never indexed, a private article reads only for its author. Only the extension's own
  resource is read (ETS), so it needs no database.
  """

  use MishkaAutomation.Test.KnowledgeSourceCase,
    async: true,
    module: OutsideNotes.Knowledge.Articles

  defp article!(site_id, attrs) do
    OutsideNotes.Article
    |> Ash.Changeset.for_create(
      :write,
      Map.merge(%{site_id: site_id, title: "Refunds", slug: "refunds", body: "Words."}, attrs),
      tenant: site_id,
      authorize?: false
    )
    |> Ash.create!()
  end

  test "a draft is never indexed, and a private article reads only for its author" do
    site_id = Ash.UUID.generate()
    author = %{id: Ash.UUID.generate()}
    source = assert_linked_source(OutsideNotes.Knowledge.Articles)

    published = article!(site_id, %{})
    draft = article!(site_id, %{published: false})
    private = article!(site_id, %{author_id: author.id, private: true})

    assert %{id: id} = assert_indexed(source, site_id, published)
    assert id == published.id
    refute_indexed(source, site_id, draft)
    assert_readable(source, nil, site_id, published)
    assert_readable(source, author, site_id, private)
    refute_readable(source, %{id: Ash.UUID.generate()}, site_id, private)
    assert_reach(source, private, ["user:#{author.id}"])
    assert_reach(source, published, ["public"])
  end
end

defmodule OutsideNotes.KeepContractTest do
  @moduledoc "The capturing source of `OutsideNotes` against its contract, with the test kit alone."

  use MishkaAutomation.Test.KnowledgeSourceCase,
    async: true,
    module: OutsideNotes.Knowledge.Keep

  test "an article is kept by its slug, as its reader may read it" do
    site_id = Ash.UUID.generate()

    OutsideNotes.Article
    |> Ash.Changeset.for_create(
      :write,
      %{site_id: site_id, title: "Refunds", slug: "refunds", body: "Refunds take 14 days."},
      tenant: site_id,
      authorize?: false
    )
    |> Ash.create!()

    context = %{actor: nil, site_id: site_id}
    captured = assert_captured(OutsideNotes.Knowledge.Keep, %{slug: "refunds"}, context)
    assert %{title: "Refunds", format: :markdown} = captured

    assert {:error, _sentence} = OutsideNotes.Knowledge.Keep.fetch(%{slug: "nope"}, context)
  end
end

defmodule OutsideNotes.EmbedderContractTest do
  @moduledoc "The embedder of `OutsideNotes` against its contract, with the test kit alone."
  use MishkaAutomation.Test.KnowledgeEmbedderCase,
    async: true,
    module: OutsideNotes.Knowledge.Embedder
end

defmodule OutsideNotes.RerankerContractTest do
  @moduledoc "The reranker of `OutsideNotes` against its contract, with the test kit alone."
  use MishkaAutomation.Test.KnowledgeRerankerCase,
    async: true,
    module: OutsideNotes.Knowledge.Reranker,
    model: "overlap"
end

defmodule OutsideNotes.OrgParserContractTest do
  @moduledoc "The Org parser of `OutsideNotes` against its contract, with the test kit alone."
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: OutsideNotes.Knowledge.OrgParser,
    samples: [
      {"* Refunds\nWithin 14 days.\n- Ask the desk\n- Wait for the mail",
       [:heading, :paragraph, :list]}
    ]
end

defmodule OutsideNotes.NoPriceTableContractTest do
  @moduledoc "The cleaner of old price tables against its contract."
  use MishkaAutomation.Test.KnowledgeCleanerCase,
    async: true,
    module: OutsideNotes.Knowledge.NoPriceTable,
    goes: [%{type: :table, header: ["Price", "Ended"], rows: [["9", "2020-01-01"]]}],
    stays: [%{type: :table, header: ["Price"], rows: [["9"]]}]
end

defmodule OutsideNotes.BySectionContractTest do
  @moduledoc "The cut by section of `OutsideNotes` against its contract, with the test kit alone."
  use MishkaAutomation.Test.KnowledgeChunkerCase,
    async: true,
    module: OutsideNotes.Knowledge.BySection
end

defmodule OutsideNotes.TitlesContractTest do
  @moduledoc "The titles arm of `OutsideNotes` against its contract, with the test kit alone."
  use MishkaAutomation.Test.KnowledgeRetrieverCase,
    async: true,
    module: OutsideNotes.Knowledge.Titles
end
