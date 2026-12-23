# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EvalRerankTest do
  @moduledoc """
  An eval run shows a site's reranker beside the search without it (#243): the run names the
  reranker, its numbers are the reranked search's, and `unranked` keeps the same numbers of the
  fused order, so a person sees what the reranker adds or takes away. On the test reranker
  (`MishkaAutomation.Test.KnowledgeStubReranker`), with no provider called.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.KnowledgeEval

  alias MishkaAutomation.EvalRun
  alias MishkaAutomation.Knowledge

  setup :automation_site

  setup %{site: site, admin: admin} do
    {:ok, memory} = Knowledge.site_memory(site.id)

    loud =
      note!(memory,
        title: "Refunds everywhere",
        text: "Refunds refunds refunds: refunds take days, refunds take time.",
        actor: admin
      )

    quiet =
      note!(memory, title: "Refund window", text: "A refund takes fourteen days.", actor: admin)

    for n <- 1..3,
        do:
          note!(memory,
            title: "Refunds #{n}",
            text: "Refunds refunds take days #{n}.",
            actor: admin
          )

    index!(site)
    %{loud: loud, quiet: quiet}
  end

  test "a run with no reranker names none and keeps no unranked numbers", ctx do
    suite = suite!(ctx.site, ctx.admin)
    case!(suite, "window", question: "refunds take days", expect: [ctx.quiet])

    run = run!(suite)
    assert %EvalRun{about: %{"reranker" => nil}} = run
    assert %{"unranked" => nil} = ranks(run)
  end

  test "a run with a reranker shows its numbers beside the same search without it", ctx do
    stub_reranker(ctx.site, prefer: ["fourteen"])
    suite = suite!(ctx.site, ctx.admin)
    case!(suite, "window", question: "refunds take days", expect: [ctx.quiet])

    run = run!(suite)
    assert %EvalRun{about: %{"reranker" => "test.stub prefer"}, passing: 1, cases: 1} = run

    assert %{"mrr" => 1.0, "unranked" => %{"cases" => 1, "passing" => 0, "mrr" => mrr}} =
             ranks(run)

    assert mrr < 1.0
    assert_case(run, "window", state: :pass, rank: 1)
  end
end
