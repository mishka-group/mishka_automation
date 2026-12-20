# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SearchLeaksTest do
  @moduledoc """
  Search never answers more than the notes' own rules let a reader see (#232): on one site with
  notes of every scope, in a project memory and the site's, of two people's notebooks, and on a
  second site, any reader asking any question finds only notes they read through
  `MishkaAutomation.KnowledgeNote` itself (`refute_leaks/2`). The same holds in hybrid mode
  (#236), with every piece of both sites embedded on the test embedder, so the meaning arm, which
  ranks vectors and not words, is filtered before it ranks as the words arm is.
  """

  use MishkaAutomation.Test.Case, async: true
  use ExUnitProperties

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge

  setup :automation_site

  @words ~w(refund desk days shipping invoice owner policy gift)

  setup %{site: site, admin: admin, project: project} do
    {:ok, site_memory} = Knowledge.site_memory(site.id)

    project_memory =
      memory!(site, name: "Plans", kind: :project, project_id: project.id, actor: admin)

    viewer = reader(site, project: project)
    writer = reader(site, permissions: ["admin:dashboard:automation:knowledge:write"])
    stranger = reader(site)

    other = create_site!()
    {:ok, other_memory} = Knowledge.site_memory(other.id)
    note!(other_memory, title: "Other site", text: Enum.join(@words, " "))
    index!(other)

    for {word, at} <- Enum.with_index(@words) do
      text = "#{word} #{Enum.at(@words, rem(at + 1, length(@words)))} notes."
      note!(site_memory, title: "Site #{word}", text: text, actor: admin)

      note!(project_memory,
        title: "Project #{word}",
        text: text,
        scope: :project,
        project_id: project.id,
        actor: admin
      )

      note!(nil, title: "Writer #{word}", text: text, actor: writer)
    end

    index!(site)

    %{
      other: other,
      readers: [
        admin,
        viewer,
        writer,
        stranger,
        create_user_with_permissions!(["*"], site_id: nil)
      ]
    }
  end

  property "any reader asking any question finds only notes it may read", %{
    readers: readers,
    site: site
  } do
    check all(
            reader <- member_of(readers),
            question <-
              list_of(member_of(@words ++ ["the", "?", ~s(")]), min_length: 1, max_length: 4),
            max_runs: 25
          ) do
      result = search(reader, Enum.join(question, " "), site_id: site.id, limit: 50)
      refute_leaks(result, reader)
      assert Enum.all?(result.hits, &(&1.title != "Other site"))
    end
  end

  property "in hybrid mode too, any reader asking any question finds only notes it may read", %{
    readers: readers,
    site: site,
    other: other
  } do
    concepts = Enum.chunk_every(@words, 2)
    for at <- [site, other], do: stub_embedder(at, concepts)
    embed!(site)

    check all(
            reader <- member_of(readers),
            question <-
              list_of(member_of(@words ++ ["money", "the", "?"]), min_length: 1, max_length: 4),
            max_runs: 25
          ) do
      result = search(reader, Enum.join(question, " "), site_id: site.id, limit: 50)
      assert result.mode in [:hybrid, :words]
      refute_leaks(result, reader)
      assert Enum.all?(result.hits, &(&1.title != "Other site"))
    end

    assert search(hd(readers), "refund", site_id: site.id).mode == :hybrid
  end
end
