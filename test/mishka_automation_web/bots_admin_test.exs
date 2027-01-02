# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.BotsAdminTest do
  @moduledoc """
  The Bots page and one bot's page (#38, #59) in a browser's shoes, as an admin of the site, as a master on
  that site and as a master on All sites: a bot is made, talked to and answers with its sources, is
  paused, put on again, archived and brought back; each button reaches only who may use it; and another
  site's bot is not there.
  """

  # The page's host, the stand-in provider and the menu's numbers are the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [index!: 1]

  alias MishkaAutomation.{Bot, BotItem, Provision, Run}
  alias MishkaAutomation.Bots.Body
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Sidebar.Counts

  @bots "admin:dashboard:automation:bots"
  @knowledge "admin:dashboard:automation:knowledge"

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    %{admin: admin, conn: log_in(build_conn_for_host(), admin)}
  end

  defp bot!(ctx, params \\ %{}) do
    %{name: "Desk bot", job: "Answers how refunds work.", tools: ["knowledge.search"]}
    |> Map.merge(params)
    |> MishkaAutomation.make_bot!(opts(ctx))
  end

  defp say!(ctx, bot, text),
    do: MishkaAutomation.say_to_bot!(%{bot_id: bot.id, text: text}, opts(ctx))

  defp as(ctx, permissions) do
    permissions
    |> create_user_with_permissions!(site_id: ctx.site.id)
    |> then(&log_in(build_conn_for_host(), &1))
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp text(view, testid), do: view |> texts("[data-testid=#{testid}]") |> Enum.join(" ")

  # Waits for what the press starts: the window of a change reads its record before it has a form.
  defp press(view, testid) do
    view |> element("[data-testid=#{testid}]") |> render_click()
    settled(view)
  end

  defp start_from(view, key) do
    view |> element("[data-testid=start-from-card][data-key='#{key}']") |> render_click()
    settled(view)
  end

  defp rows(view), do: texts(view, "[data-testid=bots-row] [data-role=name]")

  defp asked(ctx, text) do
    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "knowledge-search", %{"input" => %{"query" => "refund"}}}
    )

    AI.expect_call(ctx.stand_in, {:tool_call, "give_answer", text})
  end

  defp stand_in(ctx) do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    Map.put(ctx, :stand_in, stand_in)
  end

  describe "Bots" do
    test "makes a bot in its window, and lists it with its numbers", ctx do
      view = open(ctx.conn, Routes.bots_path())
      assert has_element?(view, "[data-testid=bots-first]")

      press(view, "bots-new")

      form = element(view, "#bot-window form")
      assert has_element?(form)

      view
      |> form("#bot-window form", %{
        "form" => %{"name" => "Desk bot", "job" => "Answers how refunds work."}
      })
      |> render_submit()

      settled(view)
      assert [%Bot{name: "Desk bot", level: 2, owner_id: owner} = bot] = Ash.read!(Bot, opts(ctx))
      assert owner == ctx.admin.id
      assert %{state: :active} = Body.of(bot)

      settled(view)
      assert rows(view) == ["Desk bot"]
      assert text(view, "bots-tile-bots") =~ "1"
      assert {1, :plain} = Counts.for_viewer(ctx.site.id)["automation.bots"]
    end

    test "starts from a template a person changes as they like, and wakes by its schedule", ctx do
      view = open(ctx.conn, Routes.bots_path())
      press(view, "bots-new")
      assert has_element?(view, "[data-testid=start-from-card][data-key=''][aria-pressed=true]")

      start_from(view, "watcher")
      assert has_element?(view, "#bot-window input[name='form[name]'][value='Watcher bot']")

      view
      |> form("#bot-window form", %{"form" => %{"name" => "Morning look"}})
      |> render_submit()

      settled(view)

      assert [%Bot{name: "Morning look", schedule: "40 9 * * 1-5"} = bot] =
               Ash.read!(Bot, opts(ctx))

      assert %DateTime{} = bot.next_wake_at
      assert [%{name: "receipts.recent"}] = Body.tools(bot)

      page = open(ctx.conn, Routes.bot_path(bot.id))
      assert text(page, "bot-schedule") =~ "09:40"

      # An empty one begins with nothing again.
      press(view, "bots-new")
      start_from(view, "digest")
      start_from(view, "")
      refute has_element?(view, "#bot-window input[name='form[name]'][value='Digest bot']")
    end

    test "is answered for by who makes it when nobody is picked, a master on the site too", ctx do
      master = create_user_with_permissions!(["*"])
      :ok = AdminSite.keep(master, ctx.site.id)

      for {maker, name} <- [{ctx.admin, "Desk bot"}, {master, "Night bot"}] do
        view = maker |> then(&log_in(build_conn_for_host(), &1)) |> open(Routes.bots_path())
        press(view, "bots-new")

        view
        |> form("#bot-window form", %{
          "form" => %{"name" => name, "job" => "Answers how refunds work."}
        })
        |> render_submit()

        settled(view)
        assert [] = texts(view, "#bot-window div:has(> [data-invalid])")
        assert %{owner_id: owner} = bot = Enum.find(Ash.read!(Bot, opts(ctx)), &(&1.name == name))
        assert owner == maker.id
        assert %{owner_id: ^owner} = Body.of(bot)

        # Each of the two changes it, and who answers for it stays.
        for {changer, job} <- [{maker, "Answers at once."}, {ctx.admin, "Answers at night."}] do
          view =
            changer |> then(&log_in(build_conn_for_host(), &1)) |> open(Routes.bot_path(bot.id))

          press(view, "bot-head-edit")
          view |> form("#bot-window form", %{"form" => %{"job" => job}}) |> render_submit()
          settled(view)
          assert %{job: ^job, owner_id: ^owner} = Ash.get!(Bot, bot.id, opts(ctx))
        end
      end

      [night] = Enum.filter(Ash.read!(Bot, opts(ctx)), &(&1.name == "Night bot"))
      assert ctx.conn |> open(Routes.bot_path(night.id)) |> text("bot-owner") =~ "A master"
    end

    test "is given to a master by a master alone", ctx do
      master = create_user_with_permissions!(["*"])
      other = create_user_with_permissions!(["*"])
      stranger = create_user_with_permissions!(["*"], site_id: create_site!().id)
      params = %{name: "Desk bot", job: "Answers.", tools: []}
      here = AdminSite.acting(master, ctx.site.id)

      for owner <- [master, stranger] do
        assert {:error, error} =
                 MishkaAutomation.make_bot(Map.put(params, :owner_id, owner.id), opts(ctx))

        assert unmarked(Exception.message(error)) =~ "That person is not one this site can use."
      end

      assert {:error, _not_of_the_site} =
               MishkaAutomation.make_bot(Map.put(params, :owner_id, stranger.id),
                 actor: here,
                 tenant: ctx.site.id
               )

      assert {:ok, %{owner_id: owner}} =
               MishkaAutomation.make_bot(Map.put(params, :owner_id, other.id),
                 actor: here,
                 tenant: ctx.site.id
               )

      assert owner == other.id
    end

    test "says under the model that it did not pass Safety, and makes no bot", ctx do
      ctx = stand_in(ctx)
      models = Ash.read!(MishkaAutomation.Model, tenant: ctx.site.id, authorize?: false)
      :ok = Safety.keep(Enum.map(models, & &1.id), ctx.site.id, {:failed, "A tool is held"})

      view = open(ctx.conn, Routes.bots_path())
      press(view, "bots-new")

      view
      |> form("#bot-window form", %{
        "form" => %{"name" => "Desk bot", "job" => "Answers how refunds work."}
      })
      |> render_submit()

      settled(view)
      assert [field] = texts(view, "#bot-window div:has(> [data-invalid])")
      assert field =~ ~r/^Model .*did not pass Safety/
      assert [] = Ash.read!(Bot, opts(ctx))
    end

    test "finds and narrows its list, and keeps both in the address", ctx do
      one = bot!(ctx)
      bot!(ctx, %{name: "Shop bot"})
      MishkaAutomation.pause_bot!(one, %{}, opts(ctx))

      view = open(ctx.conn, Routes.bots_path(%{"state" => "held"}))
      assert rows(view) == ["Desk bot"]

      view = open(ctx.conn, Routes.bots_path(%{"q" => "shop"}))
      assert rows(view) == ["Shop bot"]

      view |> element("[data-testid=bots-state] button", "Held or archived") |> render_click()
      assert_patch(view, Routes.bots_path(%{"q" => "shop", "state" => "held"}))
      settled(view)
      assert has_element?(view, "[data-testid=bots-empty]")
    end

    test "a master sees the bots of every site, and on one site only its own", ctx do
      bot!(ctx)
      other = create_site!()
      far = create_user_with_permissions!(["*"], site_id: other.id)
      Provision.install(other.id, far)

      MishkaAutomation.make_bot!(%{name: "Far bot", job: "Far work."},
        actor: far,
        tenant: other.id
      )

      master = create_user_with_permissions!(["*"])
      everywhere = log_in(build_conn_for_host(), master)
      assert everywhere |> open(Routes.bots_path()) |> rows() == ["Desk bot", "Far bot"]

      :ok = AdminSite.keep(master, ctx.site.id)
      assert everywhere |> open(Routes.bots_path()) |> rows() == ["Desk bot"]
      assert ctx.conn |> open(Routes.bots_path()) |> rows() == ["Desk bot"]
    end

    test "only a reader sees no button that writes", ctx do
      bot = bot!(ctx)
      reader = as(ctx, [@bots])
      refute reader |> open(Routes.bots_path()) |> has_element?("[data-testid=bots-new]")

      page = open(reader, Routes.bot_path(bot.id))

      assert render(page) =~ "Answers how refunds work."

      for key <- ~w(pause edit talk),
          do: refute(has_element?(page, "[data-testid=bot-head-#{key}]"))

      # A pressed event that the page never offered does nothing.
      render_click(page, "head_pause", %{})
      render_click(page, "do_archive", %{"reason" => "Mine"})
      assert %{archived_at: nil, paused_at: nil} = Ash.get!(Bot, bot.id, opts(ctx))
    end
  end

  describe "one bot" do
    test "is talked to, and answers with the note it found and the run of its wake", ctx do
      ctx = stand_in(ctx)
      note = note!(ctx, title: "Refund policy", text: "Refunds take fourteen days.")
      index!(ctx.site)
      bot = bot!(ctx)
      address = Routes.knowledge_note_path(note.id)
      asked(ctx, %{"reply" => "Fourteen days.", "notes" => [address]})

      view = open(ctx.conn, Routes.bot_path(bot.id))
      assert text(view, "bot-latest") =~ "It has never woken"
      press(view, "bot-head-talk")

      view
      |> form("#bot-talk-window form", %{"form" => %{"text" => "How long does a refund take?"}})
      |> render_submit()

      assert_patch(view, Routes.bot_path(bot.id, "mail"))
      settled(view)
      assert text(view, "bot-item") =~ "How long does a refund take?"
      assert has_element?(view, "[data-testid=bot-item] time", "just now")

      drain()
      settled(view)
      assert text(view, "bot-item-answer") =~ "Fourteen days."

      assert has_element?(
               view,
               "[data-testid=bot-item-source][href='#{address}']",
               "Refund policy"
             )

      [%BotItem{run_id: run_id}] = Ash.read!(BotItem, opts(ctx))

      wakes = open(ctx.conn, Routes.bot_path(bot.id, "wakes"))
      assert text(wakes, "bot-wake") =~ "How long does a refund take?"
      assert has_element?(wakes, "[data-testid=bot-item-run][href='#{Routes.run_path(run_id)}']")
      assert text(wakes, "bot-number-wakes") =~ "1"

      overview = open(ctx.conn, Routes.bot_path(bot.id))
      latest = "[data-testid=bot-latest-wake]"
      assert has_element?(overview, "#{latest}[href='#{Routes.run_path(run_id)}']")

      # Who may not read runs is led to the bot's own wakes.
      reader = ctx |> as([@bots, @knowledge]) |> open(Routes.bot_path(bot.id))
      assert has_element?(reader, "#{latest}[href='#{Routes.bot_path(bot.id, "wakes")}']")

      run = open(ctx.conn, Routes.run_path(run_id))
      assert render(run) =~ "asked it a question"
    end

    test "at level 1 waits for a person, and leads whoever may answer to the card", ctx do
      ctx = stand_in(ctx)
      bot = bot!(ctx, %{level: 1, tools: []})
      say!(ctx, bot, "May I look?")
      drain()

      [%{run_id: run_id}] = Ash.read!(BotItem, opts(ctx))

      [card] =
        MishkaAutomation.Wait
        |> Ash.Query.for_read(:engine_read)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.filter(&(&1.run_id == run_id and &1.kind == :decision))

      link = "[data-testid=bot-item-card][href='#{Routes.decisions_path(card.id)}']"
      master = log_in(build_conn_for_host(), create_user_with_permissions!(["*"]))

      for conn <- [ctx.conn, master] do
        view = open(conn, Routes.bot_path(bot.id, "mail"))
        assert text(view, "bot-item") =~ "Waits for a person"
        assert has_element?(view, link)
      end

      reader = ctx |> as([@bots, @knowledge]) |> open(Routes.bot_path(bot.id, "mail"))
      assert text(reader, "bot-item") =~ "Waits for a person"
      refute has_element?(reader, "[data-testid=bot-item-card]")
    end

    test "says why it has no answer on a site without a model", ctx do
      bot = bot!(ctx, %{tools: []})
      say!(ctx, bot, "Hello?")
      drain()

      view = open(ctx.conn, Routes.bot_path(bot.id, "mail"))
      assert text(view, "bot-item") =~ "No answer"
      assert text(view, "bot-item-note") =~ "No model"
    end

    test "leads from its numbers and its owner to what they are about", ctx do
      bot = bot!(ctx)
      view = open(ctx.conn, Routes.bot_path(bot.id))

      for {testid, path} <- [
            {"bot-number-wakes", Routes.bot_path(bot.id, "wakes")},
            {"bot-number-asked", Routes.bot_path(bot.id, "wakes") <> "&result=asked"},
            {"bot-number-holds", Routes.bot_path(bot.id, "mail")},
            {"bot-number-level", Routes.trust_path()},
            {"bot-owner", Routes.person_path(ctx.admin.id)}
          ],
          do: assert(has_element?(view, "[data-testid=#{testid}][href='#{path}']"))

      reader = ctx |> as([@bots]) |> open(Routes.bot_path(bot.id))
      refute has_element?(reader, "[data-testid=bot-number-level][href]")
      refute has_element?(reader, "[data-testid=bot-owner][href]")
    end

    test "is changed on its Settings tab, and what was not saved is dropped", ctx do
      bot = bot!(ctx)
      view = open(ctx.conn, Routes.bot_path(bot.id, "settings"))
      typed = %{"form" => %{"name" => "Help bot"}}

      view |> form("[data-testid=bot-settings] form", typed) |> render_change()
      press(view, "bot-settings-discard")
      assert has_element?(view, "[data-testid=bot-settings] input[value='Desk bot']")

      view |> form("[data-testid=bot-settings] form", typed) |> render_submit()
      settled(view)

      assert %{name: "Help bot"} = Ash.get!(Bot, bot.id, opts(ctx))
      assert ["knowledge.search"] = MishkaAutomation.Bots.Page.tool_names(bot)
      assert has_element?(view, "[data-testid=bot-settings] input[value='Help bot']")

      MishkaAutomation.archive_bot!(bot, %{archive_note: "Done"}, opts(ctx))
      archived = open(ctx.conn, Routes.bot_path(bot.id, "settings"))
      assert has_element?(archived, "[data-testid=bot-settings-archived]")
      refute has_element?(archived, "[data-testid=bot-settings] form")
    end

    test "is paused with why, put on again, archived with why and brought back", ctx do
      bot = bot!(ctx)
      view = open(ctx.conn, Routes.bot_path(bot.id))

      assert Regex.scan(~r/data-testid="bot-head-(\w+)"/, render(view), capture: :all_but_first) ==
               [["pause"], ["move"], ["edit"], ["talk"]]

      press(view, "bot-head-pause")
      render_click(view, "do_pause", %{"reason" => "Old notes"})
      assert text(view, "bot-note") =~ "Old notes"
      assert text(view, "bot-state") =~ "Paused"

      press(view, "bot-head-resume")
      refute has_element?(view, "[data-testid=bot-note]")

      settings = open(ctx.conn, Routes.bot_path(bot.id, "settings"))
      press(settings, "bot-archive")
      render_click(settings, "do_archive", %{"reason" => ""})
      assert is_nil(Ash.get!(Bot, bot.id, opts(ctx)).archived_at)

      render_click(settings, "do_archive", %{"reason" => "Another does it"})
      assert text(settings, "bot-note") =~ "Another does it"
      refute has_element?(settings, "[data-testid=bot-head-talk]")

      press(settings, "bot-restore")
      assert text(settings, "bot-state") =~ "Asleep"
    end

    test "is changed in its window, by a master on All sites too", ctx do
      bot = bot!(ctx)
      master = log_in(build_conn_for_host(), create_user_with_permissions!(["*"]))
      view = open(master, Routes.bot_path(bot.id))
      assert text(view, "bot-site") =~ ctx.site.name

      press(view, "bot-head-edit")
      view |> form("#bot-window form", %{"form" => %{"name" => "Help bot"}}) |> render_submit()
      settled(view)

      assert %{name: "Help bot"} = Ash.get!(Bot, bot.id, opts(ctx))
      assert ["knowledge.search"] = MishkaAutomation.Bots.Page.tool_names(bot)
      assert render(view) =~ "Help bot"

      press(view, "bot-head-talk")

      view
      |> form("#bot-talk-window form", %{"form" => %{"text" => "Hi"}})
      |> render_submit()

      settled(view)
      assert [%{text: "Hi", site_id: site_id}] = Ash.read!(BotItem, opts(ctx))
      assert site_id == ctx.site.id

      # The site reads that an admin wrote it, never who.
      mail = ctx.conn |> open(Routes.bot_path(bot.id, "mail")) |> text("bot-item")
      assert mail =~ "A master"
    end

    test "shows a reader without Knowledge only what they wrote", ctx do
      bot = bot!(ctx, %{tools: []})
      say!(ctx, bot, "From the admin")

      page = ctx |> as([@bots]) |> open(Routes.bot_path(bot.id, "mail"))
      assert has_element?(page, "[data-testid=bot-items-empty]")

      page = ctx |> as([@bots, @knowledge]) |> open(Routes.bot_path(bot.id, "mail"))
      assert text(page, "bot-item") =~ "From the admin"
    end

    test "of another site is not here, and the workflow it runs as opens the bot", ctx do
      bot = bot!(ctx)
      other = create_site!()
      far = create_user_with_permissions!(["*"], site_id: other.id)
      # Signed in on this host, which is not the site of theirs.
      assert nil == MishkaAutomation.Bots.Page.bot(far, bot.id)

      assert {:error, {:live_redirect, %{to: to}}} =
               live(ctx.conn, Routes.workflow_path(Body.of(bot).id))

      assert to == Routes.bot_path(bot.id)
    end
  end

  describe "a bot is no person" do
    test "People lists none, and shows the bots with who answers for them", ctx do
      bot = bot!(ctx)
      view = open(ctx.conn, Routes.people_path())
      settled(view)
      assert has_element?(view, "[data-testid=people-bot][data-bot='#{bot.id}']", "Desk bot")

      people = MishkaAutomation.People.Roster.rows(ctx.site.id, %{}, 0, 50, DateTime.utc_now())
      refute bot.account_id in Enum.map(people, & &1.id)
    end

    test "People and the page of who answers for them put the bots that woke the most today first",
         ctx do
      [quiet, busy, yesterday] =
        for name <- ~w(Quiet Busy Yesterday), do: bot!(ctx, %{name: name})

      now = DateTime.utc_now()

      wakes =
        [{busy, now}, {busy, now}, {quiet, now}] ++
          List.duplicate({yesterday, DateTime.add(now, -2, :day)}, 3)

      for {{bot, at}, number} <- Enum.with_index(wakes, 1),
          do:
            Ash.Seed.seed!(Run, %{
              workflow_id: Body.of(bot).id,
              site_id: ctx.site.id,
              state: :succeeded,
              number: number,
              inserted_at: at
            })

      master = create_user_with_permissions!(["*"])

      for conn <- [ctx.conn, log_in(build_conn_for_host(), master)],
          path <- [Routes.people_path(), Routes.person_path(ctx.admin.id)] do
        view = conn |> open(path) |> settled()
        names = texts(view, "[data-testid=people-bot]")

        assert ["Busy", "Quiet", "Yesterday"] ==
                 Enum.map(names, fn row -> Enum.find(~w(Busy Quiet Yesterday), &(row =~ &1)) end)
      end
    end

    test "Made counts the bots a person answers for, on People as they are made", ctx do
      bot!(ctx, %{name: "Old bot"}) |> MishkaAutomation.archive_bot!(opts(ctx))
      view = ctx.conn |> open(Routes.people_path()) |> settled()
      made = "[data-testid=people-row][data-person='#{ctx.admin.id}']"
      assert has_element?(view, made, "nothing yet")

      MishkaAutomation.Test.HubPageCase.settled(view, fn -> bot!(ctx) end)

      assert view |> element(made) |> render() |> unmarked() =~ "1 bot"
    end

    test "no picker of people offers its account", ctx do
      bot = bot!(ctx)
      state = %{current_user: ctx.admin, defaults: %{site_id: ctx.site.id}, field_values: %{}}

      for pick <- [:people, :site_people, :newcomers, :outsiders] do
        offered =
          MishkaCmsCore.Accounts.User
          |> Ash.Query.for_read(:picker_read)
          |> then(&apply(MishkaAutomationWeb.Pickers, pick, [&1, state]))
          |> Ash.read!(authorize?: false)
          |> then(&if(is_list(&1), do: &1, else: &1.results))

        refute bot.account_id in Enum.map(offered, & &1.id)
      end
    end
  end
end
