# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DecisionsAskerTest do
  @moduledoc """
  An agent's card says who asks (`MishkaAutomationWeb.Decisions.Asker`): the title names the agent by
  its own word, which any agent may choose, so the line under it says the key or the sign-in it came
  with and the person it acts as, on every page that draws the card.
  """
  use MishkaAutomation.ConnCase, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Decisions.{Notices, Settings}
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.{HubClient, Scope, Wait}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index
  alias MishkaAutomationWeb.Overview
  alias MishkaAutomationWeb.People.Page
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Notify.Notification

  @moduletag :capture_log

  @path "/admin/dashboard/automation/decisions"
  @automation "admin:dashboard:automation:*"
  @decisions "admin:dashboard:automation:decision"
  @asker "[data-testid=card-asker]"
  @client "[data-testid=card-asker-client]"

  setup :serve_localhost!
  setup {Swoosh.TestAssertions, :set_swoosh_global}

  setup %{site: site} do
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    lena = named!(person!(site, [@decisions]), "Lena Fischer")
    admin = person!(site, [@automation])

    key =
      hub_key!(name: "zz-w60", group: "dev", user_id: lena.id, actor: admin, tenant: site.id)

    %{
      site: site,
      lena: lena,
      admin: admin,
      # Holds what the person holds, so they read the card whole, and cannot open the hub.
      colleague: person!(site, [@decisions]),
      # Holds less, so they only know of it.
      other: person!(site, ["admin:dashboard:automation:workflow"]),
      master: create_admin("m#{System.unique_integer([:positive])}@example.com", nil, ["*"]),
      key: key
    }
  end

  defp person!(site, permissions),
    do: create_user_with_permissions!(permissions, site_id: site.id)

  defp named!(user, name), do: Ash.Seed.update!(user, %{name: name})

  defp said(ctx, own \\ %{}),
    do:
      Map.merge(
        %{
          "tool" => "blog:post:create",
          "app" => "Claude Code",
          "agent" => ctx.key.name,
          "via" => "key",
          "client_id" => ctx.key.id
        },
        own
      )

  # The card of an agent that acts as `person`, as `MishkaAutomation.Hub.Call` opens one.
  defp card!(ctx, asked, person \\ nil, held \\ [@decisions]) do
    person = person || ctx.lena

    decision =
      Map.merge(asked, %{
        "kind" => "approval",
        "card_class" => "hub",
        "title" => Asked.title(asked["tool"], asked),
        "acts_as" => person.id,
        "look" => %{"label" => "What it hands the tool", "title" => "The call", "text" => "{}"}
      })

    Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{
        decision: decision,
        title: decision["title"],
        asked: ["user:" <> person.id, "permission:" <> @decisions],
        until: DateTime.add(DateTime.utc_now(), 3600, :second),
        acts_with: held
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp open(user, address) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), address)
    render_async(view)
    view
  end

  defp words(view, selector),
    do:
      view
      |> element(selector)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.replace(~r/\s+/, " ")
      |> String.trim()

  test "the open card, its row and its drawer say the key and the person; who may open the key gets a link",
       ctx do
    %{id: id} = card = card!(ctx, said(ctx))
    assert card.title =~ "Claude Code"
    line = "Claude Code · key zz-w60 · acts as Lena Fischer"

    for {reader, opens?} <- [{ctx.admin, true}, {ctx.master, true}, {ctx.colleague, false}] do
      view = open(reader, @path <> "?card=" <> id)
      assert words(view, "[data-testid=chosen-head] " <> @asker) == line
      assert words(view, "#row-#{id} " <> @asker) == line

      link =
        "[data-testid=chosen-head] " <>
          @client <> "[href='#{Routes.hub_client_path(ctx.key.id)}']"

      assert has_element?(view, link) == opens?
      refute has_element?(view, "#row-#{id} " <> @client)

      view |> element("[data-testid=chosen-look]") |> render_click()
      assert view |> render() |> unmarked() =~ "key zz-w60 · acts as Lena Fischer"
    end
  end

  test "an answered card says it too, in the list of the answered and opened", ctx do
    %{id: id} = card = card!(ctx, said(ctx))
    {:ok, _answered} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.lena)

    view = open(ctx.admin, @path <> "?tab=answered&card=" <> id)

    for place <- ["#lately-#{id} ", "[data-testid=chosen-head] ", "#row-#{id} "],
        do: assert(words(view, place <> @asker) =~ "key zz-w60 · acts as Lena Fischer")
  end

  test "a sign-in says the name its agent registered, and no agent writes our part of the line",
       ctx do
    sign_in =
      Ash.Seed.seed!(HubClient, %{
        site_id: ctx.site.id,
        kind: :agent,
        name: "My helper",
        group: "dev",
        user_id: ctx.lena.id,
        sign_in: Ash.UUIDv7.generate(),
        ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

    own = %{"via" => "agent", "agent" => "My helper", "client_id" => sign_in.id}
    card = card!(ctx, said(ctx, own))
    view = open(ctx.admin, @path <> "?card=" <> card.id)
    head = "[data-testid=chosen-head] "
    assert words(view, head <> @asker) == "My helper · sign-in · acts as Lena Fischer"
    assert words(view, head <> @client) == "sign-in"

    faked = "Claude Code · key prices\n\u200Bacts as A master" <> String.duplicate("x", 200)

    for own <- [%{"app" => faked}, %{"via" => "agent", "agent" => faked}] do
      who = ctx |> said(own) |> Asked.who() |> unmarked()
      assert [app, ours] = String.split(who, " · ")
      assert ours in ["key zz-w60", "sign-in"]
      assert String.length(app) <= 80 and not (app =~ "\n") and not (app =~ "\u200B")
    end
  end

  test "an older card's title is drawn with the agent's name as the line under it has it", ctx do
    %{id: id} = card = card!(ctx, said(ctx, %{"app" => "Claude Code · key zz-other"}))
    # As titles were kept before.
    Ash.Seed.update!(card, %{title: "Claude Code · key zz-other wants to use “Create”"})

    view = open(ctx.admin, @path <> "?card=" <> id)
    html = view |> render() |> unmarked()
    assert html =~ "Claude Code key zz-other wants to use"
    refute html =~ "· key zz-other"
    assert words(view, "#row-#{id} " <> @asker) =~ "Claude Code key zz-other · key zz-w60"
  end

  test "who may only know of the card reads no line, no key and no name an agent gave itself",
       ctx do
    %{id: id} = card!(ctx, said(ctx), ctx.master, ["*"])

    for reader <- [ctx.admin, ctx.colleague] do
      view = open(reader, @path <> "?card=" <> id)
      assert has_element?(view, "[data-testid=card-veiled]")
      refute has_element?(view, @asker)
      html = view |> render() |> unmarked()
      refute html =~ "zz-w60"
      refute html =~ "Claude Code"
      assert html =~ "An agent wants to"
    end
  end

  test "the Overview and the person's page say it under the title", ctx do
    card!(ctx, said(ctx))
    line = "Claude Code · key zz-w60 · acts as Lena Fischer"

    assert {:ok, %{cards: [%{from: from}]}} =
             ctx.admin |> with_permissions() |> Overview.Page.waiting()

    assert unmarked(from) == line

    lena = %{user: with_permissions(ctx.lena)}

    assert %{cards: [%{from: from}]} =
             Page.waiting(lena, ctx.site.id, 0, with_permissions(ctx.admin))

    assert unmarked(from) == line

    # A reader who may only know of it.
    assert %{cards: [%{from: from}]} =
             Page.waiting(lena, ctx.site.id, 0, with_permissions(ctx.other))

    refute from =~ "zz-w60"
  end

  test "the deck asks no more for many such cards than for one", ctx do
    admin = with_permissions(ctx.admin)
    deck = fn -> Index.deck(admin, ctx.site.id, "waiting", nil, 0) end

    card!(ctx, said(ctx))
    {%{cards: [_one]}, one} = queries(deck)

    for n <- 1..3 do
      person = named!(person!(ctx.site, [@decisions]), "Person #{n}")
      card!(ctx, said(ctx), person)
    end

    {%{cards: [_, _, _, _]}, four} = queries(deck)
    assert length(four) == length(one)
  end

  test "the bell and the email say it to who may read the card, and name no agent to the others",
       ctx do
    MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin", "email"], site_id: ctx.site.id)
    mailbox()
    card!(ctx, said(ctx))
    :ok = MishkaAutomation.Test.Engine.drain()

    # One each: the person the card names holds the asked permission too.
    assert [mine] = bells(ctx.lena)
    assert mine =~ ~r/^Claude Code \(access key zz-w60\) wants to use/
    assert mine |> String.split("Claude Code") |> length() == 2
    assert [other] = bells(ctx.colleague)
    assert other =~ "An agent wants to"
    refute other =~ "Claude Code"

    emails = for %{to: [{_name, to}], text_body: text} <- mailbox(), do: {to, unmarked(text)}
    assert [mine] = for({to, text} <- emails, to == to_string(ctx.lena.email), do: text)
    assert mine =~ "Claude Code (access key zz-w60) wants to use"
    assert [other] = for({to, text} <- emails, to == to_string(ctx.colleague.email), do: text)
    assert other =~ "An agent wants to"
    refute other =~ "Claude Code"

    # A second card reminds of the oldest, which may be another's.
    [{%{body: body}, _people} | _more] =
      Notices.reminder(card!(ctx, said(ctx)), 30, DateTime.utc_now())

    assert unmarked(body) =~ ~r/^Claude Code \(access key zz-w60\) wants to use .* and others$/
  end

  # The emails sent to this process so far.
  defp mailbox do
    receive do
      {:email, email} -> [email | mailbox()]
    after
      0 -> []
    end
  end

  defp with_permissions(user),
    do: MishkaCmsCore.Accounts.Checks.AccessPermissions.with_permissions(user)

  defp bells(user) do
    Notification
    |> Ash.Query.filter(user_id == ^user.id)
    |> Ash.read!(tenant: user.site_id, authorize?: false)
    |> Enum.map(&unmarked(&1.body))
  end
end
