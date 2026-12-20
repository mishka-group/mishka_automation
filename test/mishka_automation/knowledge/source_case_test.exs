# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SourceCaseTest do
  @moduledoc """
  The test kit of a linked source (`MishkaAutomation.Test.KnowledgeSourceCase`) as an outside
  developer runs it on the test shelf's plain map: the contract test it writes passes, and its
  assertions tell a published page from a draft and an owner from someone else. Only the shelf's
  own resource is read (ETS), so the case needs no database.
  """

  use MishkaAutomation.Test.KnowledgeSourceCase,
    async: true,
    source: hd(MishkaAutomation.Test.KnowledgeShelf.sources([]))

  alias MishkaAutomation.Test.KnowledgeShelf
  alias MishkaAutomation.Test.KnowledgeShelf.ShelfPage

  defp page!(site_id, attrs) do
    ShelfPage
    |> Ash.Changeset.for_create(
      :write,
      Map.merge(%{site_id: site_id, title: "Page", slug: "p", body: "<p>Words.</p>"}, attrs),
      tenant: site_id,
      authorize?: false
    )
    |> Ash.create!()
  end

  test "a draft is never indexed, and an owned page reads only for its owner" do
    site_id = Ash.UUID.generate()
    owner = %{id: Ash.UUID.generate()}
    other = %{id: Ash.UUID.generate()}
    source = assert_linked_source(hd(KnowledgeShelf.sources([])))

    published = page!(site_id, %{})
    draft = page!(site_id, %{published: false})
    owned = page!(site_id, %{owner_id: owner.id})

    assert %{id: id} = assert_indexed(source, site_id, published)
    assert id == published.id
    refute_indexed(source, site_id, draft)
    assert_readable(source, nil, site_id, published)
    assert_readable(source, owner, site_id, owned)
    refute_readable(source, other, site_id, owned)
    refute_readable(source, owner, Ash.UUID.generate(), published)
    assert_reach(source, owned, ["user:#{owner.id}"])
    assert_reach(source, published, ["public"])
  end

  test "a source that does not meet the contract fails with its reason" do
    broken = %{hd(KnowledgeShelf.sources([])) | text: [:nope]}

    assert_raise ExUnit.AssertionError, ~r/has no attribute or calculation \[:nope\]/, fn ->
      assert_linked_source(broken)
    end
  end
end
