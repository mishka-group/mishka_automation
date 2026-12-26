# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.BotMailPageTest do
  @moduledoc """
  What a person does with an item of a team that is not its job (#58), and with an answer the chat did not take: as an
  admin of the site, a master and a reader, with another site beside it.
  """

  # The page's host and the stand-in provider are the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.BotDesk, only: [answers: 2, desk: 1, now: 1, say!: 2, team!: 2]
  import MishkaAutomation.Test.Chat

  alias MishkaAutomation.{BotItem, Provision, Scope}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomationWeb.Routes

  @bots "admin:dashboard:automation:bots"
  @knowledge "admin:dashboard:automation:knowledge"

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    ctx = Map.put(ctx, :admin, admin)

    %{
      admin: admin,
      conn: log_in(build_conn_for_host(), admin),
      team: team!(ctx, name: "Desk"),
      there: team!(ctx, name: "Billing")
    }
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  defp settled(view) do
    _first = render_async(view)
    _then = render_async(view)
    view
  end

  defp text(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> Enum.map_join(
      " ",
      &(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" "))
    )
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp item!(ctx, team \\ nil) do
    team = team || ctx.team

    MishkaAutomation.Bot
    |> Ash.get!(team.lead_id, tenant: team.site_id, authorize?: false)
    |> say!(ctx.admin)
  end

  defp mail(conn, item, folder \\ "inbox"),
    do:
      open(
        conn,
        Routes.team_path(item.team_id, "mail") <> "&folder=#{folder}&item=#{item.id}"
      )

  # Fills the window of "Not the team's job" and saves it.
  defp away(view, params, team \\ nil) do
    press(view, "item-away")
    view |> form("#item-window form", %{"form" => Map.take(params, ["what"])}) |> render_change()
    view |> form("#item-window form", %{"form" => params}) |> render_change()

    if team do
      view
      |> element("#item-window [id^=search-select-][id$=-team_id]")
      |> render_hook("relation_select", %{
        "filter" => "team_id",
        "id" => team.id,
        "label" => team.name
      })
    end

    view |> element("#item-window form") |> render_submit()
    settled(view)
  end

  describe "an item that is not the team's job" do
    test "goes to the lead of another team with its thread, by an admin and by a master", ctx do
      master = log_in(build_conn_for_host(), create_user_with_permissions!(["*"]))

      for conn <- [ctx.conn, master] do
        item = item!(ctx)
        view = mail(conn, item)
        away(view, %{"what" => "send", "words" => "It is about an invoice."}, ctx.there)

        there = ctx.there.id
        lead = ctx.there.lead_id
        assert %{team_id: ^there, bot_id: ^lead, state: :waiting, wake: true} = now(item)
        assert has_element?(view, "[data-testid=team-item-none]")

        thread = conn |> mail(now(item)) |> text("team-thread")
        assert thread =~ "How long does a refund take?"
        assert thread =~ "sent it on from Desk"
        assert thread =~ "It is about an invoice."
      end
    end

    test "tells whoever wrote it in the person's words, or nobody", ctx do
      told = item!(ctx)
      view = mail(ctx.conn, told)
      away(view, %{"what" => "tell", "say" => "The billing team answers that."})
      assert %{state: :closed} = now(told)
      assert view |> text("team-thread") =~ "The billing team answers that."

      quiet = item!(ctx)
      view = mail(ctx.conn, quiet)
      away(view, %{"what" => "close"})
      assert %{state: :closed} = now(quiet)
    end

    test "stays when no team is picked, and with a team of another site or without a lead", ctx do
      item = item!(ctx)
      view = mail(ctx.conn, item)
      press(view, "item-away")
      refute view |> element("#item-window form") |> render() =~ ~s(value="#{ctx.team.name}")
      away(view, %{"what" => "send"})
      assert %{state: :waiting, team_id: team_id} = now(item)
      assert team_id == ctx.team.id

      site = create_site!()
      far = create_user_with_permissions!(["*"], site_id: site.id)
      Provision.install(site.id, far)
      theirs = team!(%{site: site, admin: far}, name: "Far desk")

      for %{id: id} <- [theirs, ctx.team],
          do: assert({:error, _refused} = Scope.update(item, :send_on, %{team_id: id}, ctx.admin))

      assert {:error, _refused} =
               Scope.update(item, :send_on, %{team_id: ctx.there.id}, far)

      assert %{state: :waiting} = now(item)
    end

    test "is not a reader's to send away", ctx do
      item = item!(ctx)
      reader = create_user_with_permissions!([@bots, @knowledge], site_id: ctx.site.id)
      view = build_conn_for_host() |> log_in(reader) |> mail(item)
      refute has_element?(view, "[data-testid=item-away]")

      assert {:error, _refused} =
               Scope.update(item, :send_on, %{team_id: ctx.there.id}, reader)
    end
  end

  describe "an answer the chat did not take" do
    setup ctx do
      Map.merge(desk(ctx), %{chat: connect_chat!(ctx)})
    end

    setup ctx do
      say(ctx.chat, "Hello")
      drain()
      [room] = rooms(ctx.chat)
      {:ok, _room} = Scope.update(room, :arrange, %{team_id: ctx.team.id}, ctx.admin)
      answers(ctx, "Fourteen days.")
      answer_with(ctx.chat, :gone)
      say(ctx.chat, "How long does a refund take?")
      drain()
      [item] = Ash.read!(BotItem, tenant: ctx.site.id, authorize?: false, page: false)
      %{item: item}
    end

    test "stands in Sent as not delivered, and goes again when a person presses it", ctx do
      assert %{state: :answered} = ctx.item
      view = mail(ctx.conn, ctx.item, "sent")
      assert text(view, "team-folder-sent") =~ "1 · 1 not delivered"
      assert text(view, "team-mail-row") =~ "Not delivered"
      assert text(view, "team-item-undelivered") =~ "The chat did not take the answer."

      press(view, "item-again")
      assert view |> settled() |> text("team-mail-row") =~ "Answered"

      # The chat refuses it once more, and the open page says so by itself, a master's on every site too.
      master = log_in(build_conn_for_host(), create_user_with_permissions!(["*"]))
      pages = [view, mail(master, ctx.item, "sent")]
      drain()

      for page <- pages do
        _heard = render(page)
        assert page |> settled() |> text("team-mail-row") =~ "Not delivered"
        assert has_element?(page, "[data-testid=item-again]")
      end

      answer_with(ctx.chat, :ok)
      press(view, "item-again")
      drain()
      assert ctx.chat |> lines() |> List.last() |> elem(1) =~ "Fourteen days."

      view = mail(ctx.conn, ctx.item, "sent")
      assert text(view, "team-folder-sent") == "Sent 1"
      assert text(view, "team-item") =~ "Answered"
      refute has_element?(view, "[data-testid=item-again]")
    end

    test "is seen by a reader, who cannot send it, and by nobody of another site", ctx do
      reader = create_user_with_permissions!([@bots, @knowledge], site_id: ctx.site.id)
      view = build_conn_for_host() |> log_in(reader) |> mail(ctx.item, "sent")
      assert has_element?(view, "[data-testid=team-item-undelivered]")
      refute has_element?(view, "[data-testid=item-again]")
      render_click(view, "item_again", %{"id" => ctx.item.id})
      assert [%{state: :failed} | _more] = deliveries(ctx.chat)

      site = create_site!()
      far = create_user_with_permissions!(["*"], site_id: site.id)
      assert is_nil(Page.item(far, ctx.item.id))
    end
  end
end
