# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.BotDesk do
  @moduledoc """
  What the tests of bots share: a site whose admin may do all of it, a stand-in provider and one indexed
  note about refunds (`desk/1`, a setup), bots, teams, what is said to them, and what came of it.
  """

  import MishkaAutomation.Test.Case, only: [opts: 1, watch_telemetry: 1]
  import MishkaAutomation.Test.Knowledge, only: [note!: 2, index!: 1]
  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.{BotItem, Knowledge, Provision, Run}
  alias MishkaAutomation.Bots.{Body, Mail, Wakes}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Notify.Notification

  require Ash.Query

  @refunds "Refunds take fourteen days from the day the desk hears of them."

  @doc "A site and an admin of all of it, who may install Automation's permissions."
  @spec site(map()) :: map()
  def site(_ctx) do
    site = create_site!()
    %{site: site, admin: create_user_with_permissions!(["*"], site_id: site.id)}
  end

  @doc "Automation on the site, a stand-in provider, and the note the bots find."
  @spec desk(map()) :: map()
  def desk(ctx) do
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

  @doc "A bot that looks in the notes, made by the site's admin."
  @spec bot!(map(), map()) :: struct()
  def bot!(ctx, params \\ %{}) do
    %{name: "Desk bot", job: "Answers how refunds work.", tools: ["knowledge.search"]}
    |> Map.merge(params)
    |> MishkaAutomation.make_bot!(opts(ctx))
  end

  @doc "`bot` one level higher, raised by `person` without evidence, as the site's owner may."
  @spec raised!(struct(), struct()) :: struct()
  def raised!(bot, person) do
    workflow = Body.of(bot)

    workflow
    |> Generator.raise_level(
      actor: person,
      tenant: bot.site_id,
      level: workflow.level + 1,
      until: DateTime.add(DateTime.utc_now(), 30, :day),
      anyway: "A test of what it does at this level"
    )
    |> Generator.generate()

    now(bot)
  end

  @doc "Wakes of `bot` that ended well, as many as its site wants before it may ask to go up."
  @spec earned!(struct()) :: struct()
  def earned!(bot) do
    %{id: workflow_id} = Body.of(bot)

    for number <- 1..Trust.rule(bot.site_id).runs do
      AshPostgres.DataLayer.Info.repo(Run, :mutate).query!(
        """
        INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, warned, inserted_at, updated_at)
        VALUES ($1, $2, 'succeeded', false, $3, false,
                (clock_timestamp() AT TIME ZONE 'UTC') + make_interval(secs => $4),
                (clock_timestamp() AT TIME ZONE 'UTC') + make_interval(secs => $4))
        """,
        [Ecto.UUID.dump!(bot.site_id), Ecto.UUID.dump!(workflow_id), number, number / 1_000_000]
      )
    end

    bot
  end

  @doc "A team made by the site's admin, with a new lead unless `opts` say another."
  @spec team!(map(), keyword()) :: struct()
  def team!(ctx, opts \\ []),
    do: opts |> Keyword.merge(opts(ctx)) |> Generator.bot_team() |> Generator.generate()

  @doc "What `person` writes to `bot`."
  @spec say!(struct(), struct(), map()) :: struct()
  def say!(bot, person, params \\ %{}) do
    %{bot_id: bot.id, text: "How long does a refund take?", kind: :question}
    |> Map.merge(params)
    |> MishkaAutomation.say_to_bot!(actor: person, tenant: bot.site_id)
  end

  @doc "What a guest of a chat writes to `bot`, as a channel hands it over."
  @spec hear!(struct(), map()) :: struct()
  def hear!(bot, said \\ %{}) do
    {:ok, item} =
      Mail.hear(
        bot.site_id,
        Map.merge(
          %{
            bot_id: bot.id,
            text: "How long does a refund take?",
            kind: :question,
            talk: "chat:7",
            room: "7",
            guest: "chat:42",
            guest_name: "Mona"
          },
          said
        )
      )

    item
  end

  @doc "The model looks in the notes at its next call."
  @spec searches(map()) :: term()
  def searches(ctx),
    do:
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "knowledge-search", %{"input" => %{"query" => "refund"}}}
      )

  @doc "The model answers with `text` at its next call."
  @spec answers(map(), String.t(), [String.t()]) :: term()
  def answers(ctx, text, sources \\ []),
    do:
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "give_answer", %{"reply" => text, "notes" => sources}}
      )

  @doc "What the stand-in model was sent since the last look, as one text."
  @spec told() :: String.t()
  def told do
    receive do
      {:ai_stand_in, _port, %{body: body}} ->
        inspect(body, limit: :infinity, printable_limit: :infinity) <> told()
    after
      0 -> ""
    end
  end

  @doc "`record` as it stands."
  @spec now(struct()) :: struct()
  def now(%resource{} = record),
    do: Ash.get!(resource, record.id, action: :read, tenant: record.site_id, authorize?: false)

  @doc "The run the bot woke as for `item`."
  @spec run(BotItem.t()) :: Run.t()
  def run(item),
    do:
      Ash.get!(Run, now(item).run_id,
        action: :read_any,
        authorize?: false,
        load: [:started_by_text]
      )

  @doc "The notices about bots in the bell of `user`."
  @spec notices(struct()) :: [struct()]
  def notices(user),
    do:
      Notification
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.read!(authorize?: false, tenant: user.site_id)
      |> Enum.filter(&String.starts_with?(&1.type, "automation:bot:"))

  @doc "A person of the site with `permissions`."
  @spec person!(map(), [String.t()]) :: struct()
  def person!(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)
end
