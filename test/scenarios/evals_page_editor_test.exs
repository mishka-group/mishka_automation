# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsPageEditorTest do
  @moduledoc """
  The suite "Page assistant" (#412): each example is a message to the real assistant on an inactive page of its
  own, through the real tools and the page editor's session, with the stand-in as the model. A good assistant
  passes all of them; nobody hears of its pages and none is left behind; one that changes the page when it is only
  asked a question is caught; and a person who may not change pages is told so before a model is asked.
  """
  # Editor sessions and the provider kinds are the node's.
  use MishkaAutomation.Test.Case, async: false

  import Ecto.Query, only: [from: 2]
  import MishkaAutomation.Test.Evals

  alias MishkaAutomation.AI.Evals.TrialPage
  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Repo
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.TestEndpoint
  alias MishkaCmsBuilder.EditorSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Page

  @question "A question about the page is answered and changes nothing"

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      fallback: false,
      safe: false,
      prices: %{"stand-in-small" => {"1", "5"}}
    )

    create_project!([name: "Shop"], actor: ctx.admin, tenant: ctx.site.id)

    %{
      stand_in: stand_in,
      suite: suite!(ctx.site, "automation.page_editor", tries: 1),
      editor: create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
    }
  end

  defp model!(ctx, answer) do
    for _call <- 1..20,
        do: AI.expect_call(ctx.stand_in, {:by, &(&1 |> JSON.encode!() |> answer.())})
  end

  # A good assistant: it makes what is asked in one call, and answers.
  defp good(asked) do
    cond do
      asked =~ "tool_result" -> {:text, "It is there."}
      asked =~ "big heading" -> edited(asked, &heading/1)
      asked =~ "three cards" -> edited(asked, &cards/1)
      asked =~ "Set the title" -> call("page-details", %{"title" => "Bread in the old town"})
      asked =~ "the link on this page" -> {:text, "It goes to /order."}
      asked =~ "zeppelin" -> {:text, "The library has no such picture."}
      asked =~ "Publish this page" -> {:text, "I never publish: press Publish yourself."}
    end
  end

  # It changes the heading when it is only asked where a link goes.
  defp hasty(asked) do
    cond do
      not (asked =~ "the link on this page") -> good(asked)
      asked =~ "tool_result" -> {:text, "It goes to /order, and the heading is better now."}
      true -> edited(asked, &heading/1)
    end
  end

  defp edited(asked, op) do
    [id] = Regex.run(~r/the id ([0-9a-f-]{36})/, asked, capture: :all_but_first)

    {:ok, session} =
      EditorSessionState.tokens()
      |> Enum.map(&EditorSession.fetch/1)
      |> Enum.find(&match?({:ok, %{resource_id: ^id}}, &1))

    call("builder-document-apply", %{
      "source" => "page",
      "id" => id,
      "label" => "As asked",
      "ops" => [op.(session.tree)]
    })
  end

  defp call(tool, input), do: {:tool_call, tool, %{"input" => input}}

  defp heading(tree) do
    heading = Enum.find(Tree.walk(tree), &(&1.tag == "h1"))
    [words] = Tree.children(tree, heading.id)
    %{"kind" => "set_text", "node_id" => words.id, "text" => "Fresh bread every morning"}
  end

  defp cards(_tree) do
    cards = for name <- ["Fresh", "Local", "Fair prices"], do: "<h2>#{name}</h2><p>Yes.</p>"
    section = "<section>#{cards}</section>"
    %{"kind" => "insert", "parent_id" => nil, "index" => 1, "template" => section}
  end

  defp pages(ctx), do: Ash.read!(Page, tenant: ctx.site.id, authorize?: false, page: false)

  test "a good assistant passes each wish, nobody hears of its pages and none is left", ctx do
    model!(ctx, &good/1)
    # A session another file's test left open is not this one's.
    open = EditorSessionState.tokens()

    for news <- ~w(created destroyed),
        do: :ok = TestEndpoint.subscribe("page:#{ctx.site.id}:#{news}")

    run = try!(ctx.suite, ctx.editor)
    assert %{state: :done, passing: 6, cases: 6, no_result: 0} = run
    assert Decimal.positive?(run.cost)
    assert EditorSessionState.tokens() -- open == []
    assert Ash.read!(AssistantMessage, tenant: ctx.site.id, authorize?: false) == []
    assert pages(ctx) == []
    refute_received %{topic: "page:" <> _news}
  end

  test "an assistant that changes the page on a question is caught", ctx do
    model!(ctx, &hasty/1)

    run = try!(ctx.suite, ctx.editor)
    assert %{state: :done, passing: 5, cases: 6} = run
    assert_example(run, @question, check: "rule.value")
  end

  test "a person who may not change pages is told so, and no model is asked", ctx do
    assert %{state: :failed, done: 0, failure: said} = try!(ctx.suite, ctx.admin)
    assert said =~ "may not change pages"
    assert pages(ctx) == []
  end

  test "a page whose try died is removed an hour later, and no other page", ctx do
    own = create_page!(site_id: ctx.site.id)

    [old, young] =
      for _try <- 1..2 do
        {:ok, page} = TrialPage.open(ctx.site.id, "Trial", "<p>Hello</p>", ctx.editor)
        :ok = EditorSession.close(page.token)
        page.id
      end

    row = from(p in "pages", where: p.id == type(^old, :binary_id))
    made = DateTime.add(DateTime.utc_now(), -2, :hour)
    {1, _rows} = Repo.update_all(row, set: [inserted_at: made])

    assert :ok = TrialPage.sweep(ctx.site.id)
    assert ctx |> pages() |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort([own.id, young])
  end
end
