# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubClientTabsTest do
  @moduledoc """
  What the tabs of one client of the hub do (#67): the groups with the one it gets, what it called
  today, the Key of an access key and the Sign-in of an agent with their buttons, and the band of a
  client that is revoked or has ended; and "Long results" of the hub page, for who may change it.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.Test.Hub, only: [call_hub: 4, hub_answer: 1]

  alias MishkaAutomation.Hub.AnswerSize
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.Protocol.{AshAi, Full}
  alias MishkaAutomation.{HubCall, HubClient, HubServer, People}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Test.Factory

  @called "#hub-client-called [data-testid=hub-server-tool]"
  @reader ["admin:dashboard:automation:hub:keys"]
  @manage "admin:dashboard:automation:hub:manage"

  defp server!(ctx) do
    Ash.Seed.seed!(HubServer, %{
      site_id: ctx.site.id,
      name: "Tracker",
      url: "https://tracker.example.com/mcp",
      auth: "none",
      prefix: "tracker#{System.unique_integer([:positive])}",
      health: :healthy,
      tools: [%{"name" => "list"}, %{"name" => "close"}]
    })
  end

  defp call!(ctx, client, tool, attrs \\ %{}) do
    Ash.Seed.seed!(
      HubCall,
      Map.merge(
        %{
          site_id: ctx.site.id,
          client_id: client.id,
          group: client.group,
          tool: tool,
          outcome: :ok
        },
        attrs
      )
    )
  end

  defp agent!(ctx, attrs \\ %{}) do
    Ash.Seed.seed!(
      HubClient,
      Map.merge(
        %{
          site_id: ctx.site.id,
          kind: :agent,
          name: "Desk agent",
          app: "Claude Code",
          group: "read",
          read_only: true,
          user_id: ctx.site_admin.id,
          sign_in: Ash.UUIDv7.generate(),
          ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
        },
        attrs
      )
    )
  end

  # A key of a person of the site who may do more than its admin.
  defp wider_key!(ctx, attrs \\ %{}) do
    wider = create_user_with_permissions!(["*"], site_id: ctx.site.id)

    HubClient
    |> Ash.Changeset.for_create(:issue, Map.merge(%{name: "wider", group: "read"}, attrs),
      actor: wider,
      tenant: ctx.site.id
    )
    |> Ash.create!()
  end

  defp count(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector) |> Enum.count()

  # The tab, then what its blocks read.
  defp open_tab(conn, client, tab) do
    {:ok, view, _html} = open_hub(conn, :client, client, tab: tab)
    render_async(view)
    view
  end

  describe "What it may call" do
    test "lists the groups, its own first and connected, and Change opens the window", ctx do
      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        view = open_tab(conn, ctx.key, "tools")
        row = "[data-testid=hub-client-group-row]"

        assert has_element?(view, row <> "[data-group=read][data-on=true]", "Connected")
        assert has_element?(view, row <> "[data-group=all][data-on=false]", "Not allowed")
        assert count(view, row <> "[data-on=true]") == 1
        assert has_element?(view, "[data-testid=hub-client-groups-limit]", "Read only")

        view |> element("[data-testid=hub-client-groups-change]") |> render_click()
        assert has_element?(view, "#hub-scope-window [data-testid=hub-scope-save]")
      end
    end

    test "says what it called today, with its own calls, and follows a new one", ctx do
      server = server!(ctx)
      list = "outside:" <> server.prefix <> ":list"
      close = "outside:" <> server.prefix <> ":close"
      other = hub_key!(ctx, name: "other")

      view = open_tab(ctx.site_admin_conn, ctx.key, "tools")
      refute has_element?(view, @called)
      assert has_element?(view, "#hub-client-called", "It has not called a tool today.")

      for _n <- 1..2, do: call!(ctx, ctx.key, list)
      call!(ctx, other, list)
      call!(ctx, other, close)
      call!(ctx, ctx.key, "find_tools")
      call!(ctx, ctx.key, close, %{inserted_at: DateTime.add(DateTime.utc_now(), -2, :day)})

      view = open_tab(ctx.site_admin_conn, ctx.key, "tools")
      assert count(view, @called) == 1
      row = @called <> ~s([data-tool="#{list}"])
      assert has_element?(view, row <> " [data-testid=hub-server-tool-calls][data-calls='2']")

      settled(view, fn ->
        HubCall
        |> Ash.Changeset.for_create(
          :log,
          %{client_id: ctx.key.id, group: ctx.key.group, tool: close, outcome: :ok},
          tenant: ctx.site.id,
          authorize?: false
        )
        |> Ash.create!()
      end)

      assert count(view, @called) == 2
    end
  end

  describe "a key whose MCP only reads" do
    test "is said to read only, whatever its own switch says", ctx do
      key = hub_key!(ctx, name: "open", group: "read", read_only: false, actor: ctx.master)
      refute key.read_only

      view = open_tab(ctx.site_admin_conn, key, "key")
      assert has_element?(view, "[data-testid=hub-client-may]", "Only reads")
      refute has_element?(view, "[data-testid=automation-hub-client-page]", "may change things")

      free = hub_key!(ctx, name: "free", group: "all", read_only: false, actor: ctx.master)
      view = open_tab(ctx.site_admin_conn, free, "key")
      assert has_element?(view, "[data-testid=hub-client-may]", "May change things")
    end

    test "both windows say that turning Read only off changes nothing there", ctx do
      {:ok, hub, _html} = open_hub(ctx.master_conn)
      hub |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      client = open_tab(ctx.master_conn, ctx.key, "tools")
      client |> element("[data-testid=hub-client-groups-change]") |> render_click()

      for {view, window} <- [{hub, "#hub-key-window"}, {client, "#hub-scope-window"}] do
        form = fn values -> form(view, window <> " form", %{"form" => values}) end

        form.(%{"read_only" => "false"}) |> render_change()
        assert has_element?(view, window, "every tool of this MCP does")

        form.(%{"read_only" => "true"}) |> render_change()
        refute has_element?(view, window, "every tool of this MCP does")
      end
    end
  end

  test "Tools it sees counts the list as the door answers it", ctx do
    {:ok, _saved} =
      MishkaCmsCore.Settings.put(Full.budget_key(), 0, site_id: ctx.site.id)

    {200, %{"tools" => tools}} =
      build_conn_for_host()
      |> call_hub(ctx.key.__metadata__.token, ctx.key.group, "tools/list")
      |> hub_answer()

    held = Facts.tools_held(ctx.key)
    assert held.listed == length(tools)
    assert held.listed == held.sees - held.unlisted + held.own
    assert held.own == length(AshAi.own_tools(%{site_id: ctx.site.id}))
  end

  describe "the Key tab" do
    test "says what is known of the key, never the key, and its buttons ask first", ctx do
      view = open_tab(ctx.site_admin_conn, ctx.key, "key")
      assert has_element?(view, "[data-testid=hub-client-key]", ctx.key.prefix)
      assert has_element?(view, "[data-testid=hub-client-key]", "sealed, shown once")
      assert has_element?(view, "[data-testid=hub-client-key-rules]", "After 180 days")

      for {button, asked} <- [{"rotate", "Rotate the key of"}, {"revoke", "Revoke"}] do
        view |> element("[data-testid=hub-client-key-#{button}]") |> render_click()
        assert has_element?(view, "#admin-question", asked)
      end
    end

    test "a key of someone who may do more offers no rotate, says why, and is still revoked",
         ctx do
      key = wider_key!(ctx)

      for {conn, offered?} <- [{ctx.master_conn, true}, {ctx.site_admin_conn, false}] do
        view = open_tab(conn, key, "key")

        for button <- [
              "[data-testid=hub-client-key-rotate]",
              "[data-testid=hub-client-head-rotate]"
            ],
            do: assert(has_element?(view, button) == offered?)

        assert has_element?(view, "[data-testid=hub-client-key-not-yours]") != offered?
      end

      view = open_tab(ctx.site_admin_conn, key, "key")
      view |> element("[data-testid=hub-client-key-revoke]") |> render_click()
      view |> element("#admin-question-dialog") |> render_submit(%{"reason" => "Not used now"})
      assert %{revoked_at: %DateTime{}} = Ash.reload!(key, authorize?: false)
    end

    test "a key of someone who may do more can only be made to do less", ctx do
      key = wider_key!(ctx, %{read_only: false, calls_a_minute: 60})
      view = open_tab(ctx.site_admin_conn, key, "tools")
      view |> element("[data-testid=hub-client-groups-change]") |> render_click()

      assert has_element?(view, "#hub-scope-window", words("you can only make it do less"))
      assert has_element?(view, "#hub-scope-window", words("At most 60."))

      view
      |> form("#hub-scope-window form", %{
        "form" => %{
          "read_only" => "true",
          "calls_a_minute" => "30",
          "why" => "It asks too often"
        }
      })
      |> render_submit()

      assert %{read_only: true, calls_a_minute: 30, group: "read"} =
               Ash.reload!(key, authorize?: false)

      own = open_tab(ctx.site_admin_conn, ctx.key, "tools")
      own |> element("[data-testid=hub-client-groups-change]") |> render_click()
      refute has_element?(own, "#hub-scope-window", words("you can only make it do less"))
    end

    test "a rotate the reader may not do says why, and shows no key", ctx do
      view = open_tab(ctx.site_admin_conn, wider_key!(ctx), "key")

      assert view |> render_hook("hub_do_rotate", %{}) |> unmarked() =~
               "A key may act only as you"

      refute has_element?(view, "[data-testid=hub-key-token]")
    end

    test "a key another person rotated still acts as its person, who reads why it stopped", ctx do
      person = create_user_with_permissions!(@reader, site_id: ctx.site.id)
      rotator = create_user_with_permissions!(@reader ++ [@manage], site_id: ctx.site.id)

      rotated =
        ctx
        |> hub_key!(name: "theirs", actor: person)
        |> Ash.Changeset.for_update(:rotate, %{}, actor: rotator, tenant: ctx.site.id)
        |> Ash.update!()

      assert rotated.user_id == person.id
      conn = log_in(build_conn_for_host(), person)

      {:ok, view, _html} = open_hub(conn, :client, rotated)
      assert has_element?(view, "[data-testid=hub-client-head-person]", People.display(person))
      refute has_element?(view, "[data-testid=hub-client-maker-lost]")

      rotator
      |> Ash.Changeset.for_update(
        :assign_permissions,
        %{permission_ids: Enum.map(@reader, &Factory.named_permission!(&1).id)},
        authorize?: false,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      {:ok, view, _html} = open_hub(conn, :client, rotated)
      assert has_element?(view, "[data-testid=hub-client-head-person]", People.display(person))

      assert view |> element("[data-testid=hub-client-maker-lost-why]") |> render() |> unmarked() =~
               "Its key was given out by #{People.display(rotator)}, who may no longer make one for #{People.display(person)}"
    end

    test "a revoked key has neither button, and the band says when and why", ctx do
      ctx.key
      |> Ash.Changeset.for_update(:revoke, %{why: "The laptop was lost"},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.update!()

      view = open_tab(ctx.site_admin_conn, ctx.key, "key")
      assert has_element?(view, "[data-testid=hub-client-revoked]", "The laptop was lost")
      refute has_element?(view, "[data-testid=hub-client-key-rotate]")
      refute has_element?(view, "[data-testid=hub-client-key-revoke]")
      assert has_element?(open_tab(ctx.site_admin_conn, ctx.key, "tools"), "#hub-client-called")
    end
  end

  describe "the Sign-in tab" do
    test "an agent has it in place of Key, for a site admin and a master", ctx do
      agent = agent!(ctx)

      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        view = open_tab(conn, agent, "sign_in")
        tab = "[data-testid=hub-client-sign-in]"

        assert has_element?(view, tab, "Claude Code")
        assert has_element?(view, tab, "a new token every hour, by itself")
        assert has_element?(view, tab, "or after 30 days without a call")
        refute has_element?(view, "[data-testid=hub-client-key]")
        refute has_element?(view, "[role=tab]", "Key")

        view |> element("[data-testid=hub-client-sign-in-end]") |> render_click()
        assert has_element?(view, "#admin-question", "signs in again")
      end
    end

    test "the agents of a machine say each has a token for its one task", ctx do
      view = open_tab(ctx.site_admin_conn, agent!(ctx, %{kind: :runner, app: nil}), "sign_in")

      assert has_element?(view, "[data-testid=hub-client-sign-in]", "a token for its one task")
      refute has_element?(view, "[data-testid=hub-client-sign-in-end]")
    end

    test "one that has ended says so", ctx do
      ended = agent!(ctx, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :day)})
      view = open_tab(ctx.site_admin_conn, ended, nil)
      assert has_element?(view, "[data-testid=hub-client-ended]", "It ended on")
      refute has_element?(open_tab(ctx.site_admin_conn, ctx.key, nil), "[role=status]", "Ended")
    end
  end

  describe "the hub page's head" do
    test "shows the hub's own evals to who may read them", ctx do
      {:ok, view, _html} = open_hub(ctx.master_conn)
      render_async(view)
      assert has_element?(view, "a[data-testid=hub-evals]", "Evals")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      render_async(view)
      refute has_element?(view, "[data-testid=hub-evals]")
    end
  end

  describe "Long results" do
    test "who may change the settings saves how a long answer is shortened", ctx do
      settings =
        Factory.create_user_with_permissions!(
          ["admin:dashboard:automation:hub", "admin:dashboard:automation:settings"],
          site_id: ctx.site.id
        )

      {:ok, view, _html} = open_hub(log_in(build_conn_for_host(), settings))
      view |> element("[data-testid=hub-more-long]") |> render_click()

      form = "[id^=hub-long-form] form"
      assert has_element?(view, form <> " input[type=radio][value=start][checked]")
      assert has_element?(view, form <> " input[type=radio][value=summary][disabled]")

      view |> form(form, %{"form" => %{"max" => "100", "how" => "ends"}}) |> render_submit()
      assert has_element?(view, "[data-testid=hub-long-save]")
      refute AnswerSize.of(ctx.site.id)[:ends]

      view |> form(form, %{"form" => %{"max" => "2000", "how" => "ends"}}) |> render_submit()
      assert has_element?(view, "[data-role=gervaz-toast]", ~r/2.?000/)
      refute has_element?(view, "[data-testid=hub-long-save]")
      assert AnswerSize.of(ctx.site.id) == [bytes: 6_000, ends: true]
    end

    test "a master on All sites sets it for every site that did not choose", ctx do
      # The settings' cache is the node's, so what every site gets goes with the test.
      on_exit(fn ->
        for key <- ~w(automation.hub.answer_tokens automation.hub.answer_ends),
            do: SettingsState.delete(nil, key)
      end)

      other = create_site!()
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn)
      view |> element("[data-testid=hub-more-long]") |> render_click()
      assert has_element?(view, "[data-testid=hub-long-reach]", "For every site")

      view
      |> form("[id^=hub-long-form] form", %{"form" => %{"max" => "4000", "how" => "start"}})
      |> render_submit()

      refute has_element?(view, "[data-testid=hub-long-save]")
      for id <- [ctx.site.id, other.id], do: assert(AnswerSize.of(id)[:bytes] == 12_000)
    end
  end
end
