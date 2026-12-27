# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.BotAskedTest do
  @moduledoc """
  The card a bot's wake waits for (#58): it shows what the bot was asked to whoever may open the run, and keeps no copy of
  the words.
  """

  # The page's host and the stand-in provider are the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.BotDesk, only: [bot!: 2, run: 1, say!: 2]

  alias MishkaAutomation.{Provision, Wait}
  alias MishkaAutomationWeb.Routes

  require Ash.Query

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    ctx = Map.put(ctx, :admin, admin)
    item = ctx |> bot!(%{level: 1}) |> say!(admin)
    drain()
    run = run(item)

    card =
      Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    %{admin: admin, item: item, bot_run: run, card: card}
  end

  defp page(person, card) do
    {:ok, view, _html} =
      live(log_in(build_conn_for_host(), person), Routes.decisions_path(card.id))

    render_async(view)
    unmarked(render(view))
  end

  test "it shows who asked and what, and says why it waits", ctx do
    html = page(ctx.admin, ctx.card)
    asked = html |> LazyHTML.from_document() |> LazyHTML.query("[data-testid=card-bot-asked]")

    assert LazyHTML.text(asked) =~ ctx.item.text
    assert html =~ "This bot is at level 1"
    refute html =~ "A model works toward a goal"
  end

  test "the card itself holds none of the words, and shows none once they are forgotten", ctx do
    refute inspect(ctx.card.decision) =~ ctx.item.text

    ctx.bot_run
    |> Ash.Changeset.for_update(:forget, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()

    refute page(ctx.admin, ctx.card) =~ ctx.item.text
  end
end
