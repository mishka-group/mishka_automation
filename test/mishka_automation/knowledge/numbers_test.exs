# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NumbersTest do
  @moduledoc """
  The Knowledge page's numbers (#233): each counts only what the person may read, of their own
  site, in one query; the pieces' embedded count is the live space's (#236).
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.Numbers

  doctest Numbers

  setup :automation_site

  setup %{site: site} do
    {:ok, site_memory} = Knowledge.site_memory(site.id)
    %{site_memory: site_memory}
  end

  test "notes counts by scope, the scopes that hold one and those waiting for a person", ctx do
    note!(ctx.site_memory, title: "A", text: "One.", actor: ctx.admin)
    note!(ctx.site_memory, title: "B", text: "Two.", actor: ctx.admin)
    note!(nil, title: "Mine", text: "Three.", actor: ctx.admin)

    numbers = Numbers.notes(ctx.admin, ctx.site.id)
    assert %{total: 3, scopes: 2, waiting: 0} = numbers
    assert numbers.by_scope.site == 2
    assert numbers.by_scope.personal == 1
    assert numbers.by_scope.run == 0
  end

  test "a person of the site does not count another person's own note", ctx do
    note!(nil, title: "Mine", text: "Three.", actor: ctx.admin)
    other = reader(ctx.site)
    assert %{total: 0} = Numbers.notes(other, ctx.site.id)
  end

  test "another site counts nothing of this one", ctx do
    note!(ctx.site_memory, title: "A", text: "One.", actor: ctx.admin)
    %{site: other_site, admin: other_admin} = automation_site(%{})
    assert %{total: 0} = Numbers.notes(other_admin, other_site.id)
    assert %{count: 0, found: nil, usual_ms: nil} = Numbers.searches(other_admin, other_site.id)
  end

  test "kinds counts each kind word and all, kept to the page's filters", ctx do
    note!(ctx.site_memory, title: "Article", text: "One.", kind: :article, actor: ctx.admin)
    note!(ctx.site_memory, title: "Chat", text: "Two.", kind: :chat, actor: ctx.admin)
    note!(nil, title: "My chat", text: "Three.", kind: :chat, actor: ctx.admin)

    assert %{"all" => 3, "art" => 1, "chat" => 2, "file" => 0, "les" => 0} =
             Numbers.kinds(ctx.admin, ctx.site.id, %{})

    assert %{"all" => 2, "chat" => 1} =
             Numbers.kinds(ctx.admin, ctx.site.id, %{"mem" => ctx.site_memory.id})

    assert %{"all" => 1, "chat" => 1} =
             Numbers.kinds(ctx.admin, ctx.site.id, %{"scope" => "personal"})

    assert %{"all" => 3} = Numbers.kinds(ctx.admin, ctx.site.id, %{"mem" => "not-an-id"})
  end

  test "searches counts today's searches, the share that found something and their usual time",
       ctx do
    note!(ctx.site_memory,
      title: "Refunds",
      text: "A refund takes fourteen days.",
      actor: ctx.admin
    )

    index!(ctx.site)
    search(ctx.admin, "refund", site_id: ctx.site.id)
    search(ctx.admin, "zebra", site_id: ctx.site.id)

    assert %{count: 2, found: 50, usual_ms: ms} = Numbers.searches(ctx.admin, ctx.site.id)
    assert is_integer(ms)
    assert %{count: count, embedded: nil} = Numbers.pieces(ctx.admin, ctx.site.id)
    assert count > 0
    assert Numbers.reads(ctx.admin, ctx.site.id) == 0
  end

  test "pieces counts those with a vector in the live space, of what the person may read", ctx do
    note!(ctx.site_memory,
      title: "Refunds",
      text: "A refund takes fourteen days.",
      actor: ctx.admin
    )

    note!(nil, title: "Mine", text: "My own refund notes.", actor: ctx.admin)
    index!(ctx.site)
    stub_embedder(ctx.site, [["refund"]])
    embed!(ctx.site)

    note!(ctx.site_memory,
      title: "Late",
      text: "Shipping waits for the embed job.",
      actor: ctx.admin
    )

    index!(ctx.site)

    assert %{count: 3, embedded: 2} = Numbers.pieces(ctx.admin, ctx.site.id)
    assert %{count: 2, embedded: 1} = Numbers.pieces(reader(ctx.site), ctx.site.id)
  end
end
