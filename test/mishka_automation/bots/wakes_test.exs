# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.WakesTest do
  @moduledoc """
  "Talk to it" (#59, `MishkaAutomation.Bots.Wakes`), through the real engine against the stand-in provider:
  an item wakes the bot as a run under its own account with its reason, and ends with the answer and the
  notes it came from; a paused bot, one that used its day and one that is archived start nothing; and
  nobody reaches through a bot, or reads of it, what they may not read themselves.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [note!: 2, index!: 1]

  require Ash.Query

  alias MishkaAutomation.{Bot, BotItem, Knowledge, Provision, Run, StepRun, Wait, Workflow}
  alias MishkaAutomation.Bots.{Body, Page, Wakes}
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.{AdminSite, User}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Notify.Notification

  @bots "admin:dashboard:automation:bots:write"
  @knowledge "admin:dashboard:automation:knowledge"
  @refunds "Refunds take fourteen days from the day the desk hears of them."

  # An admin of all of the site, who may install Automation's permissions.
  setup do
    site = create_site!()
    %{site: site, admin: create_user_with_permissions!(["*"], site_id: site.id)}
  end

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    Provision.install(ctx.site.id, ctx.admin)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    watch_telemetry(Wakes.events())
    {:ok, memory} = Knowledge.site_memory(ctx.site.id)
    note = note!(memory, title: "Refund policy", text: @refunds, actor: ctx.admin)
    index!(ctx.site)
    %{stand_in: stand_in, note: note, address: Routes.knowledge_note_path(note.id)}
  end

  defp bot!(ctx, params \\ %{}) do
    %{name: "Desk bot", job: "Answers how refunds work.", tools: ["knowledge.search"]}
    |> Map.merge(params)
    |> MishkaAutomation.make_bot!(opts(ctx))
  end

  defp say!(bot, person, params \\ %{}) do
    %{bot_id: bot.id, text: "How long does a refund take?", kind: :question}
    |> Map.merge(params)
    |> MishkaAutomation.say_to_bot!(actor: person, tenant: bot.site_id)
  end

  defp searches(ctx),
    do:
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "knowledge-search", %{"input" => %{"query" => "refund"}}}
      )

  defp answers(ctx, text, sources),
    do:
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "give_answer", %{"reply" => text, "notes" => sources}}
      )

  defp now(item),
    do: Ash.get!(BotItem, item.id, action: :read, tenant: item.site_id, authorize?: false)

  defp run(item),
    do:
      Ash.get!(Run, now(item).run_id,
        action: :read_any,
        authorize?: false,
        load: [:started_by_text]
      )

  defp notices(user),
    do:
      Notification
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.read!(authorize?: false, tenant: user.site_id)
      |> Enum.filter(&String.starts_with?(&1.type, "automation:bot:"))

  defp person!(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  describe "a question" do
    test "wakes the bot under its own account and is answered with the notes it found", ctx do
      bot = bot!(ctx)
      searches(ctx)

      answers(ctx, "Fourteen days.", [
        ctx.address,
        "/admin/dashboard/automation/knowledge/made-up"
      ])

      item = say!(bot, ctx.admin)
      assert %{state: :waiting, run_id: nil} = item
      drain()

      assert %{state: :answered, answer: "Fourteen days.", note: nil} = answered = now(item)
      assert answered.sources == [%{"title" => "Refund policy", "address" => ctx.address}]
      assert %Decimal{} = answered.cost

      run = run(item)
      assert run.started_by_kind == :bot
      assert run.started_by_id == bot.account_id
      assert run.reason =~ "asked it a question"
      assert run.state == :succeeded
      assert run.workflow_id == Body.of(bot).id

      assert_received {[:mishka_cms, :automation_bot, :woke], _ref, _count, %{item_id: id}}
      assert id == item.id
      assert_received {[:mishka_cms, :automation_bot, :answered], _ref, _ms, meta}
      refute inspect(meta) =~ "Fourteen"

      assert [%{type: "automation:bot:answered", body: "Desk bot"} = notice] = notices(ctx.admin)
      assert notice.link == Routes.bot_path(bot.id, "mail")
    end

    test "tells the model its job, who asks and what, and gives it no tool but its own", ctx do
      bot = bot!(ctx, %{words: "Never promise a date.", persona: "calm"})
      answers(ctx, "I do not know.", [])
      say!(bot, ctx.admin)
      drain()

      assert_received {:ai_stand_in, _port, %{body: body}}
      asked = inspect(body, limit: :infinity, printable_limit: :infinity)
      assert asked =~ "Answers how refunds work."
      assert asked =~ "Never promise a date."
      assert asked =~ "How long does a refund take?"
      names = Enum.map(body["tools"], & &1["name"])
      assert Enum.sort(names) == ["give_answer", "knowledge-search"]
    end

    test "whose answer names a note it never found keeps no source", ctx do
      answers(ctx, "Fourteen days.", [ctx.address])
      item = ctx |> bot!() |> say!(ctx.admin)
      drain()

      assert %{state: :answered, sources: []} = now(item)
    end

    test "the model could not answer ends with why, and tells whoever asked", ctx do
      AI.expect_call(ctx.stand_in, {:status, 400})
      item = ctx |> bot!() |> say!(ctx.admin)
      drain()

      assert %{state: :failed, answer: nil, note: note} = now(item)
      assert is_binary(note) and note != ""
      assert [%{severity: :warn}] = notices(ctx.admin)
    end
  end

  test "at level 1 a person lets a wake go first, and the item says it waits for one", ctx do
    bot = bot!(ctx, %{level: 1})
    answers(ctx, "Here.", [])
    item = say!(bot, ctx.admin)
    drain()

    assert %{state: :taken, asks: true} = Ash.load!(now(item), [:asks], authorize?: false)
    assert %{numbers: %{asked_today: 1}} = Ash.load!(bot, [:numbers], opts(ctx))
    assert %{asked: 1, mail: 1, bots: 1, awake: 1} = Page.numbers(ctx.admin)

    [card] = Ash.read!(Wait, opts(ctx))
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()
    assert %{state: :answered, asks: false} = Ash.load!(now(item), [:asks], authorize?: false)
  end

  describe "a bot that may not wake" do
    test "keeps what comes while it is paused, and takes it once it is on again", ctx do
      bot = ctx |> bot!() |> MishkaAutomation.pause_bot!(%{pause_note: "Old notes"}, opts(ctx))
      item = say!(bot, ctx.admin)
      drain()
      assert %{state: :waiting, run_id: nil} = now(item)

      answers(ctx, "Here.", [])
      MishkaAutomation.resume_bot!(bot, opts(ctx))
      drain()
      assert %{state: :answered} = now(item)
    end

    test "puts off what comes over its wakes of the day, and tells its owner once", ctx do
      bot = bot!(ctx, %{wakes_a_day: 1})
      answers(ctx, "One.", [])
      first = say!(bot, ctx.admin)
      drain()

      more = for _ <- 1..2, do: say!(bot, ctx.admin)
      drain()

      assert %{state: :answered} = now(first)

      for item <- more do
        assert %{state: :waiting, not_before: %DateTime{} = tomorrow} = now(item)
        assert DateTime.after?(tomorrow, DateTime.utc_now())
      end

      assert [_once] = Enum.filter(notices(ctx.admin), &(&1.type == "automation:bot:capped"))

      # More wakes a day let it go on.
      for _ <- more, do: answers(ctx, "More.", [])
      MishkaAutomation.edit_bot!(bot, %{wakes_a_day: 5}, opts(ctx))
      drain()
      for item <- more, do: assert(%{state: :answered} = now(item))
    end

    test "are told to the master who answers for it, and it still runs as its own account", ctx do
      master = create_user_with_permissions!(["*"])
      maker = AdminSite.acting(master, ctx.site.id)
      bot = bot!(%{ctx | admin: maker}, %{wakes_a_day: 1})

      answers(ctx, "Here.", [])
      item = say!(bot, ctx.admin)
      drain()
      assert %{state: :answered} = now(item)
      assert run(item).started_by_id == bot.account_id

      say!(bot, ctx.admin)
      drain()
      assert [%{type: "automation:bot:capped"}] = notices(master)
    end

    test "ends what waits when it is archived, and is asked nothing after it", ctx do
      bot = ctx |> bot!() |> MishkaAutomation.pause_bot!(%{}, opts(ctx))
      item = say!(bot, ctx.admin)
      MishkaAutomation.archive_bot!(bot, %{archive_note: "Not needed"}, opts(ctx))
      drain()

      assert %{state: :failed, run_id: nil, note: "The bot was archived."} = now(item)
      assert %{state: :archived} = Body.of(bot)

      assert_raise Ash.Error.Invalid, ~r/archived/, fn -> say!(bot, ctx.admin) end
    end

    test "is stopped in its run when it is archived", ctx do
      bot = bot!(ctx)
      item = say!(bot, ctx.admin)
      assert {:ok, %{state: :taken, run_id: run_id}} = Wakes.begin(item)
      MishkaAutomation.archive_bot!(bot, %{archive_note: "Not needed"}, opts(ctx))
      drain()

      assert Ash.get!(Run, run_id, action: :read_any, authorize?: false).state == :cancelled
      assert %{state: :failed, note: "Not needed"} = now(item)
      refute_received {:ai_stand_in, _port, _asked}
    end
  end

  test "what is written without a wake is read when something else wakes the bot", ctx do
    bot = bot!(ctx)
    quiet = say!(bot, ctx.admin, %{wake: false, text: "The desk moved."})
    drain()
    assert %{state: :waiting} = now(quiet)

    for text <- ["First.", "Second."], do: answers(ctx, text, [])
    loud = say!(bot, ctx.admin)
    drain()

    assert %{state: :answered} = now(loud)
    assert %{state: :answered} = now(quiet)
  end

  describe "who reaches a bot" do
    test "only a person who may use every tool it has", ctx do
      bot = bot!(ctx)
      no_notes = person!(ctx, [@bots])

      assert_raise Ash.Error.Invalid, ~r/which you may not use yourself/, fn ->
        say!(bot, no_notes)
      end

      assert %{state: :waiting} = say!(bot, person!(ctx, [@bots, @knowledge]))
      no_tool = bot!(ctx, %{name: "Thinker", tools: []})
      assert %{state: :waiting} = say!(no_tool, no_notes)
    end

    test "never another site's person, by any of its ids", ctx do
      bot = bot!(ctx)
      item = say!(bot, ctx.admin)
      other = create_site!()
      stranger = create_user_with_permissions!(["*"], site_id: other.id)

      assert {:error, _refused} =
               MishkaAutomation.say_to_bot(%{bot_id: bot.id, text: "Hi"},
                 actor: stranger,
                 tenant: other.id
               )

      for tenant <- [ctx.site.id, other.id] do
        assert [] = Ash.read!(BotItem, actor: stranger, tenant: tenant)
        assert {:error, _gone} = Ash.get(BotItem, item.id, actor: stranger, tenant: tenant)
      end
    end

    test "each reads their own items, and all of them only with Knowledge", ctx do
      bot = bot!(ctx, %{tools: []})
      [one, two] = for _ <- 1..2, do: person!(ctx, [@bots])
      mine = say!(bot, one)
      theirs = say!(bot, two)
      read = &(BotItem |> Ash.read!(actor: &1, tenant: ctx.site.id) |> Enum.map(fn i -> i.id end))

      assert read.(one) == [mine.id]
      assert read.(two) == [theirs.id]

      assert Enum.sort(read.(person!(ctx, [@bots, @knowledge]))) ==
               Enum.sort([mine.id, theirs.id])

      assert read.(person!(ctx, ["admin:dashboard:automation:workflow:read"])) == []
    end

    test "a master writes to a bot of any site, and the site never learns their name", ctx do
      master = create_user_with_permissions!(["*"], site_id: nil)
      bot = bot!(ctx)
      answers(ctx, "Here.", [])

      item =
        BotItem
        |> Ash.Changeset.for_create(
          :master_say,
          %{site_id: ctx.site.id, bot_id: bot.id, text: "Are you there?"},
          actor: master
        )
        |> Ash.create!()

      drain()
      assert %{state: :answered} = now(item)
      run = run(item)
      assert run.reason =~ "A master"
      refute inspect(run) =~ to_string(master.email)
      assert_received {:ai_stand_in, _port, %{body: body}}
      refute inspect(body, limit: :infinity) =~ to_string(master.email)
    end
  end

  describe "the workflow it runs as" do
    test "is on no list, and no person changes it", ctx do
      bot = bot!(ctx)
      body = Body.of(bot)
      assert %{listed: false} = Ash.load!(body, :listed, authorize?: false)

      refute body.id in (Workflow
                         |> Ash.Query.for_read(:pick)
                         |> Ash.Query.filter(listed)
                         |> Ash.read!(opts(ctx))
                         |> Enum.map(& &1.id))

      assert {:error, %Ash.Error.Forbidden{}} =
               body |> Ash.Changeset.for_update(:pause, %{}, opts(ctx)) |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.archive_workflow(body, %{}, opts(ctx))
    end

    test "is archived with it and brought back with it, still the same row", ctx do
      bot = bot!(ctx)
      %{id: id} = Body.of(bot)

      archived = MishkaAutomation.archive_bot!(bot, %{archive_note: "Not needed"}, opts(ctx))

      assert %{id: ^id, state: :archived, archived_at: %DateTime{}, archived_reason: "Not needed"} =
               Body.of(bot)

      MishkaAutomation.restore_bot!(archived, opts(ctx))
      assert %{id: ^id, state: state, archived_at: nil} = Body.of(bot)
      assert state != :archived
    end

    test "shows no wake to a member of its project", ctx do
      answers(ctx, "Here.", [])
      item = ctx |> bot!() |> say!(ctx.admin)
      drain()
      member = person!(ctx, ["admin:dashboard:automation:workflow:read"])

      MishkaAutomation.ProjectMember
      |> Ash.Changeset.for_create(
        :add,
        %{
          project_id: Body.of(now(item) |> bot_of()).project_id,
          user_id: member.id,
          role: :publisher
        },
        opts(ctx)
      )
      |> Ash.create!()

      run_id = now(item).run_id
      reader = [actor: member, tenant: ctx.site.id]
      assert {:error, _none} = Ash.get(Run, run_id, reader)
      assert [] = StepRun |> Ash.Query.for_read(:of_run, %{run_id: run_id}, reader) |> Ash.read!()
      assert {:ok, _run} = Ash.get(Run, run_id, opts(ctx))
    end

    test "follows a change of the bot, for the next wake", ctx do
      bot = bot!(ctx)
      changes = %{name: "New name", level: 1, at_once: 3, run_minutes: 4}
      MishkaAutomation.edit_bot!(bot, changes, opts(ctx))

      assert %{name: "New name", level: 1, max_parallel_runs: 3, max_run_seconds: 240} =
               workflow = Body.of(bot)

      assert workflow.draft["limits"]["level"] == 1
    end

    test "is refused under the bot's model while that, or the first one of its job, failed Safety; a second one is left out",
         ctx do
      models =
        MishkaAutomation.Model
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Map.new(&{&1.model_id, &1})

      %{"stand-in-small" => small, "stand-in-large" => large} = models
      bot = bot!(ctx)
      :ok = Safety.keep([large.id], ctx.site.id, {:failed, "A tool is held"})

      refused = fn answer ->
        assert {:error, %{errors: [%{field: :model_id, message: message}]}} = answer
        assert message =~ "did not pass Safety"
      end

      refused.(MishkaAutomation.edit_bot(bot, %{model_id: large.id}, opts(ctx)))
      made = %{name: "Shop bot", job: "Answers how refunds work."}
      assert {:ok, %{id: second}} = MishkaAutomation.make_bot(made, opts(ctx))

      :ok = Safety.keep([small.id], ctx.site.id, {:failed, "A tool is held"})
      refused.(MishkaAutomation.make_bot(%{made | name: "Late bot"}, opts(ctx)))

      assert Bot |> Ash.read!(opts(ctx)) |> Enum.map(&{&1.id, &1.model_id}) |> Enum.sort() ==
               Enum.sort([{bot.id, nil}, {second, nil}])
    end
  end

  test "the numbers of a bot are its items' own, and an old item goes", ctx do
    bot = bot!(ctx)
    answers(ctx, "Here.", [])
    item = say!(bot, ctx.admin)
    drain()
    say!(bot, ctx.admin, %{wake: false})

    assert %{numbers: numbers, state: :asleep} = Ash.load!(bot, [:numbers, :state], opts(ctx))
    assert %{woke_today: 1, asked_today: 0, holds: 1, spent: %Decimal{}} = numbers

    old = DateTime.add(DateTime.utc_now(), -(BotItem.keep_days() + 1), :day)
    item |> now() |> Ash.Seed.update!(%{ended_at: old})
    AshOban.Test.schedule_and_run_triggers({BotItem, :sweep})
    assert {:error, _gone} = Ash.get(BotItem, item.id, authorize?: false, tenant: ctx.site.id)
  end

  test "an item goes with the account of the person who wrote it", ctx do
    person = person!(ctx, [@bots, @knowledge])
    item = ctx |> bot!() |> say!(person, %{wake: false})

    User
    |> Ash.get!(person.id, authorize?: false, tenant: ctx.site.id)
    |> Ash.destroy!(authorize?: false)

    assert {:error, _gone} = Ash.get(BotItem, item.id, authorize?: false, tenant: ctx.site.id)
  end

  defp bot_of(item), do: Ash.get!(Bot, item.bot_id, authorize?: false, tenant: item.site_id)
end
